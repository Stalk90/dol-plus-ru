import Foundation
import SwiftUI
import ZIPFoundation

@MainActor
final class GameInstaller: ObservableObject {
    @Published var isBusy = false
    @Published var progress: Double = 0
    @Published var status = ""
    @Published var installedVersion: String?
    @Published var latestVersion: String?
    @Published var updateAvailable = false
    @Published var errorMessage: String?
    @Published var lastCheckedAt: Date?
    @Published var translation: GameManifest.Translation?

    private let owner = "Stalk90"
    private let repo = "dol-plus-ru"
    private let downloader = FileDownloader()
    private let checkInterval: TimeInterval = 10 * 60
    private let autoCheckInterval: TimeInterval = 15 * 60
    private let lastCheckKey = "lastGameUpdateCheck"
    private let translationKey = "lastTranslationInfo"

    private var autoCheckTimer: Timer?
    private var isChecking = false

    init() {
        installedVersion = GameUpdateLogic.loadState().tag
        if UserDefaults.standard.object(forKey: lastCheckKey) != nil {
            lastCheckedAt = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: lastCheckKey))
        }
        if let data = UserDefaults.standard.data(forKey: translationKey),
           let info = try? JSONDecoder().decode(GameManifest.Translation.self, from: data) {
            translation = info
        }
    }

    var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var gameFolder: URL {
        documents.appendingPathComponent("game", isDirectory: true)
    }

    var gameHTML: URL {
        gameFolder.appendingPathComponent("DoLPlus_RU.html")
    }

    var hasGame: Bool {
        FileManager.default.fileExists(atPath: gameHTML.path)
    }

    var installedDisplayVersion: String? {
        installedVersion.map(GameUpdateLogic.displayVersion(for:))
    }

    var latestDisplayVersion: String? {
        latestVersion.map(GameUpdateLogic.displayVersion(for:))
    }

    func refresh() {
        installedVersion = GameUpdateLogic.loadState().tag
    }

    // MARK: - Update checks

    /// Silently re-checks while the app stays open.
    func startAutoCheck() {
        guard autoCheckTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: autoCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkForUpdate(silent: true)
            }
        }
        timer.tolerance = 60
        autoCheckTimer = timer
    }

    func stopAutoCheck() {
        autoCheckTimer?.invalidate()
        autoCheckTimer = nil
    }

    func checkForUpdate(silent: Bool = false, force: Bool = false) async {
        guard !isBusy, !isChecking else { return }
        if !force, let last = lastCheckedAt, Date().timeIntervalSince(last) < checkInterval {
            return
        }

        isChecking = true
        defer { isChecking = false }

        do {
            let manifest = try await fetchManifest()
            latestVersion = manifest.game.tag
            storeTranslation(manifest.translation)

            var state = GameUpdateLogic.loadState()
            let localHash = try localHTMLHash(state: state)

            // Migration from the full-ZIP install: if the installed HTML is
            // exactly the published one, the images are from the same release.
            if state.htmlSHA == nil {
                state.htmlSHA = localHash
            }
            if state.imgSHA == nil, hasGame, localHash == manifest.html.sha256 {
                state.imgSHA = manifest.img.sha256
                state.tag = manifest.game.tag
                GameUpdateLogic.saveState(state)
            }

            let plan = GameUpdateLogic.plan(
                manifest: manifest,
                state: state,
                localHTMLSHA: localHash,
                htmlExists: hasGame
            )
            updateAvailable = GameUpdateLogic.needsUpdate(
                manifest: manifest,
                state: state,
                localHTMLSHA: localHash,
                htmlExists: hasGame
            )
            if !plan.isEmpty {
                updateAvailable = true
            }
            installedVersion = state.tag
            lastCheckedAt = Date()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)

            if !silent {
                status = updateAvailable
                    ? "Доступна версия \(GameUpdateLogic.displayVersion(for: manifest.game.tag))."
                    : "Установлена последняя версия."
            }
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Installation

    func installLatest() async {
        guard !isBusy else { return }
        isBusy = true
        progress = 0
        errorMessage = nil
        status = "Проверка последнего релиза…"
        defer { isBusy = false }

        do {
            let manifest = try await fetchManifest()
            latestVersion = manifest.game.tag
            storeTranslation(manifest.translation)

            var state = GameUpdateLogic.loadState()
            let localHash = try localHTMLHash(state: state)
            if state.htmlSHA == nil {
                state.htmlSHA = localHash
            }
            if state.imgSHA == nil, hasGame, localHash == manifest.html.sha256 {
                state.imgSHA = manifest.img.sha256
            }

            let plan = GameUpdateLogic.plan(
                manifest: manifest,
                state: state,
                localHTMLSHA: localHash,
                htmlExists: hasGame
            )
            if plan.isEmpty {
                state.tag = manifest.game.tag
                GameUpdateLogic.saveState(state)
                installedVersion = state.tag
                updateAvailable = false
                progress = 1
                status = "Установлена последняя версия."
                return
            }

            try ensureGameFolder()

            var localHTML: Data?
            var localIndex: LocalChunkIndex?
            var chunkList: ChunkList?
            var chunkPlan: ChunkPlan?
            var htmlWeight = Double(plan.html ? (manifest.html.packedSize ?? manifest.html.size) : 0)
            if plan.html, hasGame, let info = manifest.html.chunkList {
                localHTML = try? Data(contentsOf: gameHTML, options: .mappedIfSafe)
                if let local = localHTML, let list = try? await fetchChunkList(info),
                   let index = LocalChunkIndex(localHTML: local, parameters: list) {
                    let candidate = ChunkPlanner.plan(local: index, chunks: list.chunks)
                    if candidate.totalBytes < Int(htmlWeight) {
                        chunkList = list
                        localIndex = index
                        chunkPlan = candidate
                        htmlWeight = Double(candidate.totalBytes)
                    }
                }
            }

            let htmlBytes = htmlWeight
            let imgBytes = Double(plan.img ? manifest.img.size : 0)
            let totalBytes = max(htmlBytes + imgBytes, 1)
            var finished: Double = 0

            if plan.html {
                var updatedByChunks = false
                if let chunkPlan, chunkPlan.changed.isEmpty == false,
                   let local = localHTML, let localIndex, let chunkList {
                    status = "Обновление игры…"
                    do {
                        try await installHTMLChunks(
                            manifest: manifest,
                            chunkList: chunkList,
                            local: local,
                            localIndex: localIndex,
                            plan: chunkPlan
                        ) { [weak self] value in
                            Task { @MainActor in
                                self?.progress = (finished + value * htmlBytes) / totalBytes
                            }
                        }
                        updatedByChunks = true
                    } catch {
                        // Range requests can be refused by a proxy: fall back to
                        // the complete (deflated) HTML pack.
                        updatedByChunks = false
                    }
                }

                if !updatedByChunks {
                    status = "Скачивание игры…"
                    let zip = try await downloader.download(
                        from: assetURL(manifest.html.name),
                        resumeKey: "html"
                    ) { [weak self] value in
                        Task { @MainActor in
                            self?.progress = (finished + value * htmlBytes) / totalBytes
                        }
                    }
                    status = "Распаковка игры…"
                    try installHTMLPack(zip: zip, manifest: manifest)
                }
                finished += htmlBytes
                progress = finished / totalBytes
            }

            if plan.img {
                status = "Скачивание графики…"
                let zip = try await downloader.download(
                    from: assetURL(manifest.img.name),
                    resumeKey: "img"
                ) { [weak self] value in
                    Task { @MainActor in
                        self?.progress = (finished + value * imgBytes) / totalBytes
                    }
                }
                status = "Распаковка графики…"
                try installImgPack(zip: zip, manifest: manifest)
                finished += imgBytes
                progress = finished / totalBytes
            }

            guard hasGame else { throw InstallError.noHTML }
            state.tag = manifest.game.tag
            state.htmlSHA = manifest.html.sha256
            state.imgSHA = manifest.img.sha256
            GameUpdateLogic.saveState(state)

            installedVersion = state.tag
            updateAvailable = false
            lastCheckedAt = Date()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
            progress = 1
            status = "Готово: \(GameUpdateLogic.displayVersion(for: manifest.game.tag))"
        } catch {
            status = "Ошибка"
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Manifest and assets

    private func fetchManifest() async throws -> GameManifest {
        var request = URLRequest(
            url: assetURL("manifest.json"),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.setValue("DoLPlusLauncher", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw InstallError.manifestUnavailable }
        guard http.statusCode == 200 else { throw InstallError.manifestUnavailable }

        do {
            return try JSONDecoder().decode(GameManifest.self, from: data)
        } catch {
            throw InstallError.badManifest
        }
    }

    private func assetURL(_ name: String) -> URL {
        URL(string: "https://github.com/\(owner)/\(repo)/releases/latest/download/\(name)")!
    }

    /// The stored hash is trusted; it is recomputed only on migration.
    private func localHTMLHash(state: GameInstallState) throws -> String? {
        guard hasGame else { return nil }
        if let hash = state.htmlSHA {
            return hash
        }
        return try FileDigest.sha256(ofFile: gameHTML)
    }

    private func ensureGameFolder() throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: gameFolder.path) {
            try fileManager.createDirectory(at: gameFolder, withIntermediateDirectories: true)
        }
    }

    private func installHTMLChunks(
        manifest: GameManifest,
        chunkList: ChunkList,
        local: Data,
        localIndex: LocalChunkIndex,
        plan: ChunkPlan,
        progress: @escaping (Double) -> Void
    ) async throws {
        let chunks = chunkList.chunks
        let url = assetURL(manifest.html.rawName ?? manifest.html.path)
        let downloader = self.downloader
        var downloaded: [Int: Data] = [:]
        var received = 0
        let total = max(plan.totalBytes, 1)

        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            var iterator = plan.changed.makeIterator()
            for _ in 0..<min(4, plan.changed.count) {
                guard let position = iterator.next() else { break }
                let chunk = chunks[position]
                group.addTask {
                    (position, try await downloader.fetchChunk(url: url, chunk: chunk))
                }
            }
            while let (position, data) = try await group.next() {
                downloaded[position] = data
                received += data.count
                progress(min(Double(received) / Double(total), 1.0))
                if let next = iterator.next() {
                    let chunk = chunks[next]
                    group.addTask {
                        (next, try await downloader.fetchChunk(url: url, chunk: chunk))
                    }
                }
            }
        }

        guard let assembled = ChunkPlanner.assemble(
            localHTML: local,
            local: localIndex,
            chunks: chunks,
            downloaded: downloaded
        ),
            assembled.count == manifest.html.size,
            FileDigest.sha256(of: assembled) == manifest.html.sha256 else {
            throw InstallError.badHash
        }
        try replaceHTML(with: assembled)
    }

    private func fetchChunkList(_ info: GameManifest.ChunkListInfo) async throws -> ChunkList {
        guard let size = info.size, let sha256 = info.sha256 else {
            throw InstallError.badManifest
        }
        let data = try await downloader.fetchData(assetURL(info.name))
        guard data.count == size, FileDigest.sha256(of: data) == sha256 else {
            throw InstallError.badHash
        }
        guard let list = try? JSONDecoder().decode(ChunkList.self, from: data),
              list.chunks.count == list.count,
              list.chunks.allSatisfy({ $0.size > 0 && $0.offset >= 0 }) else {
            throw InstallError.badManifest
        }
        return list
    }

    private func storeTranslation(_ value: GameManifest.Translation?) {
        guard let value else { return }
        translation = value
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: translationKey)
        }
    }

    private func replaceHTML(with data: Data) throws {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("DoLHtmlNew-\(UUID().uuidString).html")
        try data.write(to: temp, options: .atomic)
        defer { try? fileManager.removeItem(at: temp) }

        let backup = temp.deletingLastPathComponent()
            .appendingPathComponent("DoLHtmlOld-\(UUID().uuidString).html")
        let target = gameHTML
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.moveItem(at: target, to: backup)
        }
        do {
            try fileManager.moveItem(at: temp, to: target)
        } catch {
            if fileManager.fileExists(atPath: backup.path) {
                try? fileManager.moveItem(at: backup, to: target)
            }
            throw error
        }
        try? fileManager.removeItem(at: backup)
    }

    private func installHTMLPack(zip: URL, manifest: GameManifest) throws {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("DoLHtml-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: temp)
            try? fileManager.removeItem(at: zip)
        }

        try fileManager.unzipItem(at: zip, to: temp)
        guard let packed = findFile(in: temp, named: manifest.html.path) else {
            throw InstallError.badPack
        }

        let size = (try? packed.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        guard size == manifest.html.size else { throw InstallError.badPackSize }
        guard try FileDigest.sha256(ofFile: packed) == manifest.html.sha256 else {
            throw InstallError.badHash
        }

        let backup = temp.appendingPathComponent("previous.html")
        let target = gameHTML
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.moveItem(at: target, to: backup)
        }
        do {
            try fileManager.moveItem(at: packed, to: target)
        } catch {
            if fileManager.fileExists(atPath: backup.path) {
                try? fileManager.moveItem(at: backup, to: target)
            }
            throw error
        }
    }

    private func installImgPack(zip: URL, manifest: GameManifest) throws {
        let fileManager = FileManager.default
        let packedSize = (try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        guard packedSize == manifest.img.size else {
            try? fileManager.removeItem(at: zip)
            throw InstallError.badPackSize
        }
        guard try FileDigest.sha256(ofFile: zip) == manifest.img.sha256 else {
            try? fileManager.removeItem(at: zip)
            throw InstallError.badHash
        }

        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("DoLImg-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: temp)
            try? fileManager.removeItem(at: zip)
        }

        try fileManager.unzipItem(at: zip, to: temp)
        let unpacked = findDirectory(in: temp, named: "img") ?? temp

        let target = gameFolder.appendingPathComponent("img", isDirectory: true)
        let old = gameFolder.appendingPathComponent("img_old", isDirectory: true)
        if fileManager.fileExists(atPath: old.path) {
            try? fileManager.removeItem(at: old)
        }
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.moveItem(at: target, to: old)
        }
        do {
            try fileManager.moveItem(at: unpacked, to: target)
        } catch {
            if fileManager.fileExists(atPath: old.path),
               !fileManager.fileExists(atPath: target.path) {
                try? fileManager.moveItem(at: old, to: target)
            }
            throw error
        }
        try? fileManager.removeItem(at: old)
    }

    private func findFile(in directory: URL, named name: String) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isFile { return url }
        }
        return nil
    }

    private func findDirectory(in directory: URL, named name: String) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory { return url }
        }
        return nil
    }
}

enum InstallError: LocalizedError {
    case manifestUnavailable
    case badManifest
    case badPack
    case badPackSize
    case badHash
    case noHTML

    var errorDescription: String? {
        switch self {
        case .manifestUnavailable:
            return "Не удалось получить манифест обновления. Проверь соединение и попробуй ещё раз."
        case .badManifest:
            return "Манифест обновления повреждён или устарел."
        case .badPack:
            return "В архиве игры нет DoLPlus_RU.html."
        case .badPackSize:
            return "Размер распакованной игры не совпадает с манифестом."
        case .badHash:
            return "Контрольная сумма файла не совпала. Архив повреждён, попробуй скачать ещё раз."
        case .noHTML:
            return "После установки DoLPlus_RU.html не найден."
        }
    }
}

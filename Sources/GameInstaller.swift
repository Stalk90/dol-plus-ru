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

    private let owner = "Stalk90"
    private let repo = "dol-plus-ru"
    private let assetName = "DoLPlus_iOS_RU.zip"
    private let versionKey = "installedGameVersion"
    private let downloader = FileDownloader()

    init() {
        installedVersion = UserDefaults.standard.string(forKey: versionKey)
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

    func refresh() {
        installedVersion = UserDefaults.standard.string(forKey: versionKey)
    }

    func checkForUpdate(silent: Bool = false) async {
        guard !isBusy else { return }
        do {
            let release = try await fetchLatestRelease()
            latestVersion = release.tag_name
            if let installedVersion {
                updateAvailable = installedVersion != release.tag_name
            } else {
                updateAvailable = false
            }
            if !silent {
                status = updateAvailable
                    ? "Доступна версия \(release.tag_name)."
                    : "Установлена последняя версия."
            }
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
    }

    func installLatest() async {
        guard !isBusy else { return }
        isBusy = true
        progress = 0
        errorMessage = nil
        status = "Проверка последнего релиза…"
        defer { isBusy = false }

        do {
            let release = try await fetchLatestRelease()
            latestVersion = release.tag_name

            guard let asset = release.assets.first(where: { $0.name == assetName }),
                  let url = URL(string: asset.browser_download_url) else {
                throw InstallError.noAsset
            }

            status = "Скачивание \(asset.name)…"
            let zipURL = try await downloader.download(from: url) { [weak self] value in
                Task { @MainActor in
                    self?.progress = value
                }
            }

            status = "Распаковка игры…"
            progress = 0
            try install(zip: zipURL, version: release.tag_name)

            installedVersion = release.tag_name
            UserDefaults.standard.set(release.tag_name, forKey: versionKey)
            updateAvailable = false
            progress = 1
            status = "Готово: \(release.tag_name)"
        } catch {
            status = "Ошибка"
            errorMessage = error.localizedDescription
        }
    }

    private func fetchLatestRelease() async throws -> Release {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else {
            throw InstallError.badURL
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DoLPlusLauncher", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InstallError.releaseNotFound
        }
        guard http.statusCode == 200 else {
            throw InstallError.releaseNotFound
        }

        return try JSONDecoder().decode(Release.self, from: data)
    }

    private func install(zip: URL, version: String) throws {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("DoLInstall-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)

        defer {
            try? fileManager.removeItem(at: temp)
            try? fileManager.removeItem(at: zip)
        }

        try fileManager.unzipItem(at: zip, to: temp)

        guard let root = findGameRoot(in: temp) else {
            throw InstallError.noHTML
        }

        let old = documents.appendingPathComponent("game_old", isDirectory: true)
        if fileManager.fileExists(atPath: old.path) {
            try? fileManager.removeItem(at: old)
        }

        if fileManager.fileExists(atPath: gameFolder.path) {
            try fileManager.moveItem(at: gameFolder, to: old)
        }

        do {
            try fileManager.moveItem(at: root, to: gameFolder)
        } catch {
            if fileManager.fileExists(atPath: old.path),
               !fileManager.fileExists(atPath: gameFolder.path) {
                try? fileManager.moveItem(at: old, to: gameFolder)
            }
            throw error
        }

        try? fileManager.removeItem(at: old)

        guard fileManager.fileExists(atPath: gameHTML.path) else {
            throw InstallError.noHTML
        }
    }

    private func findGameRoot(in directory: URL) -> URL? {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "DoLPlus_RU.html" {
                return url.deletingLastPathComponent()
            }
        }
        return nil
    }
}

private struct Release: Decodable {
    let tag_name: String
    let assets: [Asset]
}

private struct Asset: Decodable {
    let name: String
    let browser_download_url: String
}

private enum InstallError: LocalizedError {
    case badURL
    case releaseNotFound
    case noAsset
    case noHTML

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "Неверный адрес GitHub."
        case .releaseNotFound:
            return "Релиз не найден. Проверь, что репозиторий Stalk90/dol-plus-ru существует и в нём есть опубликованный Release."
        case .noAsset:
            return "В последнем релизе нет файла DoLPlus_iOS_RU.zip."
        case .noHTML:
            return "В архиве не найден DoLPlus_RU.html."
        }
    }
}

private final class FileDownloader: NSObject, URLSessionDownloadDelegate {
    private var continuation: CheckedContinuation<URL, Error>?
    private var progressHandler: ((Double) -> Void)?

    private lazy var session: URLSession = {
        URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }()

    func download(from url: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.progressHandler = progress
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let value = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        progressHandler?(value)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("DoLDownload-\(UUID().uuidString).zip")

        do {
            try FileManager.default.moveItem(at: location, to: destination)
            continuation?.resume(returning: destination)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error, let continuation {
            continuation.resume(throwing: error)
            self.continuation = nil
        }
    }
}

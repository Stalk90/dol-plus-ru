import SwiftUI

@main
struct DoLPlusLauncherApp: App {
    init() {
        UpdateNotifier.register()
        UpdateNotifier.schedule()
    }

    var body: some Scene {
        WindowGroup {
            LauncherView()
                .preferredColorScheme(.dark)
        }
    }
}

struct GameVersion: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let url: URL
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        return formatted(
            version: info?["CFBundleShortVersionString"] as? String,
            build: info?["CFBundleVersion"] as? String
        )
    }

    static func formatted(version: String?, build: String?) -> String {
        "\(version ?? "?") (\(build ?? "?"))"
    }
}

struct LauncherView: View {
    @State private var versions: [GameVersion] = []
    @State private var selected: GameVersion?
    @State private var showingHelp = false
    @State private var showingChangelog = false
    @StateObject private var installer = GameInstaller()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("backgroundUpdateChecks") private var backgroundChecks = true

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Версии игры")) {
                    if versions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Игра не найдена")
                                .font(.headline)
                            Text("Скопируй папку DoLPlus_iOS_RU в «Файлы» → «На моём iPhone» → DoL Plus. Внутри должны быть DoLPlus_RU.html и папка img.")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(versions) { version in
                            Button {
                                selected = version
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(version.title)
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        if let label = translationLabel(for: version) {
                                            Text("Перевод: \(label)")
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                        Text(version.url.lastPathComponent)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                }

                Section(header: Text("Загрузка с GitHub")) {
                    if installer.isBusy {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(installer.status)
                                .font(.footnote)
                            if installer.progress > 0 {
                                ProgressView(value: installer.progress)
                            } else {
                                ProgressView()
                            }
                        }
                    } else if installer.hasGame {
                        Button {
                            Task { await installer.installLatest() }
                        } label: {
                            Label(
                                installer.updateAvailable ? "Обновить игру" : "Переустановить игру",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                        }

                        Button {
                            Task { await installer.checkForUpdate(force: true) }
                        } label: {
                            Label("Проверить обновление", systemImage: "cloud")
                        }
                    } else {
                        Button {
                            Task { await installer.installLatest() }
                        } label: {
                            Label("Скачать игру", systemImage: "icloud.and.arrow.down")
                        }
                    }

                    if !installer.status.isEmpty, !installer.isBusy {
                        Text(installer.status)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    if let error = installer.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }

                    if installer.updateAvailable, let latest = installer.latestDisplayVersion {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Доступна версия \(latest).")
                                .font(.footnote)
                                .foregroundColor(.orange)
                            Button {
                                Task { await installer.installLatest() }
                            } label: {
                                Label("Скачать обновление", systemImage: "arrow.down.circle")
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    if let checked = installer.lastCheckedAt, !installer.isBusy {
                        Text("Проверено: \(Self.checkedFormatter.string(from: checked))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    Toggle(isOn: $backgroundChecks) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Уведомлять об обновлениях")
                            Text("Фоновая проверка в удобное для iOS время")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .onChange(of: backgroundChecks) { enabled in
                        UpdateNotifier.backgroundChecksEnabled = enabled
                        if enabled {
                            UpdateNotifier.requestAuthorizationIfNeeded()
                        }
                    }
                }

                Section {
                    Button {
                        scan()
                    } label: {
                        Label("Обновить список", systemImage: "arrow.clockwise")
                    }

                    Button {
                        showingHelp = true
                    } label: {
                        Label("Как добавить игру", systemImage: "questionmark.circle")
                    }
                }

                Section(header: Text("Сохранения")) {
                    Text("Сохранения хранятся внутри приложения. Периодически экспортируй их через меню игры: «Сохранения» → «Сохранить в буфер обмена» или «Сохранить в файл».")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("О приложении")) {
                    Text("Версия \(AppInfo.version)")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    if let tag = installedTranslationTag {
                        Text("Перевод: \(GameUpdateLogic.displayVersion(for: tag))")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Button {
                        showingChangelog = true
                    } label: {
                        Label("Что нового в переводе", systemImage: "sparkles")
                    }

                    Link(destination: Self.latestReleaseURL) {
                        Label("Последняя версия лаунчера", systemImage: "arrow.up.forward.app")
                    }

                    Link(destination: Self.ipaDownloadURL) {
                        Label("Скачать IPA напрямую", systemImage: "square.and.arrow.down")
                    }
                }
            }
            .navigationTitle("DoL+ RU")
        }
        .navigationViewStyle(.stack)
        .onAppear {
            installer.refresh()
            scan()
            installer.startAutoCheck()
            Task {
                if !installer.hasGame {
                    await installer.installLatest()
                } else {
                    await installer.checkForUpdate(silent: true)
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                installer.startAutoCheck()
                if installer.hasGame {
                    UpdateNotifier.requestAuthorizationIfNeeded()
                }
                Task { await installer.checkForUpdate(silent: true) }
            case .background:
                installer.stopAutoCheck()
                UpdateNotifier.schedule()
            default:
                installer.stopAutoCheck()
            }
        }
        .onChange(of: installer.installedVersion) { _ in
            scan()
        }
        .fullScreenCover(item: $selected) { version in
            GameScreen(version: version, installer: installer)
        }
        .sheet(isPresented: $showingHelp) {
            HelpView()
        }
        .sheet(isPresented: $showingChangelog) {
            ChangelogView(
                translation: installer.translation,
                installedTag: installer.installedVersion
            )
        }
    }

    private var installedTranslationTag: String? {
        installer.installedVersion ?? installer.translation?.tag
    }

    private func translationLabel(for version: GameVersion) -> String? {
        guard version.url.deletingLastPathComponent().lastPathComponent == "game" else {
            return nil
        }
        return installedTranslationTag.map(GameUpdateLogic.displayVersion(for:))
    }

    private static let checkedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// Release page: shows the published launcher version and assets.
    static let latestReleaseURL = URL(string: "https://github.com/Stalk90/dol-plus-ru/releases/latest")!

    /// Direct download of the newest signed IPA (permanent link).
    static let ipaDownloadURL = URL(
        string: "https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa"
    )!

    private func scan() {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }

        var found: [GameVersion] = []

        if let items = try? fm.contentsOfDirectory(
            at: docs,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for item in items {
                let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false

                if isDirectory {
                    if let children = try? fm.contentsOfDirectory(
                        at: item,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                    ) {
                        let htmls = children.filter { $0.pathExtension.lowercased() == "html" }
                        let preferred = htmls.first(where: { $0.lastPathComponent == "DoLPlus_RU.html" })
                            ?? htmls.first(where: { $0.lastPathComponent == "start.html" })
                            ?? htmls.first
                        if let preferred {
                            let installed = UserDefaults.standard.string(forKey: "installedGameVersion")
                            let title: String
                            if item.lastPathComponent == "game", installed != nil {
                                title = "Игра"
                            } else {
                                title = item.lastPathComponent
                            }
                            found.append(GameVersion(title: title, url: preferred))
                        }
                    }
                } else if item.pathExtension.lowercased() == "html" {
                    found.append(GameVersion(title: item.deletingPathExtension().lastPathComponent, url: item))
                }
            }
        }

        versions = found.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }
}

struct ChangelogView: View {
    let translation: GameManifest.Translation?
    let installedTag: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                if let installedTag {
                    Section(header: Text("Установлено")) {
                        Text(GameUpdateLogic.displayVersion(for: installedTag))
                            .font(.footnote)
                    }
                }

                if let translation {
                    Section(header: Text("Актуальный перевод")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(translation.tag.map(GameUpdateLogic.displayVersion(for:)) ?? "—")
                                .font(.headline)
                            if let date = translation.date {
                                Text(date)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            ForEach(translation.notes ?? [], id: \.self) { note in
                                Text("• \(note)")
                                    .font(.footnote)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    Text("Данных о переводе пока нет. Проверь обновление.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                if let history = translation?.history, !history.isEmpty {
                    Section(header: Text("Предыдущие сборки")) {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.tag.map(GameUpdateLogic.displayVersion(for:)) ?? "—")
                                    .font(.subheadline)
                                if let date = entry.date {
                                    Text(date)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                ForEach(entry.notes ?? [], id: \.self) { note in
                                    Text("• \(note)")
                                        .font(.caption)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("Что нового")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("1. Открой «Файлы» на iPhone.")
                    Text("2. Перейди в «На моём iPhone» → DoL Plus.")
                    Text("3. Скопируй туда папку DoLPlus_iOS_RU целиком.")
                    Text("4. Внутри должны лежать DoLPlus_RU.html и папка img.")
                    Text("5. Вернись в приложение и нажми «Обновить список».")
                    Text("6. Выбери версию и нажми Play.")
                    Divider()
                    Text("Если папки DoL Plus нет в «Файлах», запусти приложение один раз и проверь снова.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Как добавить игру")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

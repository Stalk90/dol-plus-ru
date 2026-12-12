import SwiftUI

@main
struct DoLPlusLauncherApp: App {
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
    @StateObject private var installer = GameInstaller()
    @Environment(\.scenePhase) private var scenePhase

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
                                        Text(version.url.lastPathComponent)
                                            .font(.caption)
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
                            Task { await installer.checkForUpdate() }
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
                Task { await installer.checkForUpdate(silent: true) }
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
    }

    private static let checkedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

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
                            if item.lastPathComponent == "game", let installed {
                                title = "Игра \(GameUpdateLogic.displayVersion(for: installed))"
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

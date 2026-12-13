import Foundation
import BackgroundTasks
import UserNotifications

/// Background update polling.
///
/// iOS wakes the app occasionally (`BGAppRefreshTask`), we fetch the tiny
/// `manifest.json`, compare the game build with the installed one and post a
/// local notification when a newer build is published. No server and no push
/// entitlement are involved, so this keeps working after SideStore re-signing;
/// iOS decides the exact wake-up time.
enum UpdateNotifier {
    static let taskIdentifier = "com.stalker.dolplusru.refresh"

    static let manifestURL = URL(
        string: "https://github.com/Stalk90/dol-plus-ru/releases/latest/download/manifest.json"
    )!

    private static let notifiedBuildKey = "notifiedGameBuild"
    private static let permissionAskedKey = "updateNotificationsAsked"
    private static let backgroundChecksKey = "backgroundUpdateChecks"

    /// How often we ask iOS to refresh. The system may delay this further.
    private static let refreshInterval: TimeInterval = 6 * 60 * 60

    // MARK: - Pure logic (unit tested)

    /// `game-0.5.12.11-r115` -> 115, anything unexpected -> 0.
    static func buildNumber(fromTag tag: String?) -> Int {
        guard let tag, let marker = tag.range(of: "-r", options: .backwards) else { return 0 }
        let digits = tag[marker.upperBound...].prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    static func shouldNotify(remoteBuild: Int, installedBuild: Int, lastNotifiedBuild: Int) -> Bool {
        remoteBuild > installedBuild && remoteBuild > lastNotifiedBuild
    }

    static var backgroundChecksEnabled: Bool {
        get {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: backgroundChecksKey) == nil { return true }
            return defaults.bool(forKey: backgroundChecksKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: backgroundChecksKey)
            if newValue {
                schedule()
            } else {
                cancel()
            }
        }
    }

    // MARK: - Registration

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
    }

    static func schedule() {
        guard backgroundChecksEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: refreshInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Missing entitlement, Simulator limitations or budget exhaustion:
            // the app still checks on every launch, so this is not fatal.
        }
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        let work = Task { () -> Bool in
            await checkAndNotify()
        }
        task.expirationHandler = { work.cancel() }
        Task {
            let completed = await work.value
            task.setTaskCompleted(success: completed)
        }
    }

    // MARK: - Checking

    /// Returns true when the request finished, whatever the outcome.
    @discardableResult
    static func checkAndNotify() async -> Bool {
        guard let manifest = await fetchManifest() else { return false }
        let remote = manifest.game.build
        let installed = buildNumber(fromTag: GameUpdateLogic.loadState().tag)
        let notified = UserDefaults.standard.integer(forKey: notifiedBuildKey)
        guard shouldNotify(remoteBuild: remote, installedBuild: installed, lastNotifiedBuild: notified) else {
            return true
        }
        UserDefaults.standard.set(remote, forKey: notifiedBuildKey)
        await post(
            build: remote,
            tag: manifest.game.tag,
            notes: manifest.translation?.notes ?? []
        )
        return true
    }

    private static func fetchManifest() async -> GameManifest? {
        var request = URLRequest(
            url: manifestURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 25
        )
        request.setValue("DoLPlusLauncher", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let manifest = try? JSONDecoder().decode(GameManifest.self, from: data) else {
            return nil
        }
        return manifest
    }

    // MARK: - Notifications

    /// Asked once, the first time the launcher sees an installed game.
    static func requestAuthorizationIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: permissionAskedKey) else { return }
        defaults.set(true, forKey: permissionAskedKey)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private static func post(build: Int, tag: String, notes: [String]) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Доступно обновление перевода"
        content.subtitle = GameUpdateLogic.displayVersion(for: tag)
        content.body = notes.first ?? "Открой DoL+ RU, чтобы загрузить новую сборку."
        content.sound = .default
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .active
        }
        content.userInfo = ["gameBuild": build, "gameTag": tag]

        let request = UNNotificationRequest(
            identifier: "game-update-\(build)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}

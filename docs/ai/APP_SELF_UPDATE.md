# In-app launcher update — design note

Status: **planned, not implemented**. Do not ship without a device test
(SideStore/AltStore URL schemes cannot be verified in CI).

## Goal

The launcher already updates the *game* (HTML/assets) from the manifest.
This note covers updating the *launcher itself* (the IPA): detect a newer
launcher version and offer a button that hands the install off to the
side-loading client. Fully automatic self-install is not possible on iOS.

## Why self-update is impossible

| Route | Button-triggered install | Conditions |
|---|---|---|
| App Store | No (only opens the store page) | published in App Store |
| TestFlight | No, TestFlight updates the app itself | Apple Developer Program |
| **SideStore / AltStore URL scheme** | **Yes** | SideStore/AltStore installed, IPA reachable over https |
| OTA `itms-services://` | Yes, signed IPA only | enterprise/ad-hoc certificate + plist, trusted |
| TrollStore | Yes | iOS 14–17.0, exploit-dependent |
| MDM | Yes | managed device |
| Jailbreak | Yes | not for regular users |

The bundle is read-only and iOS exposes no API to install an app from inside
itself. Only an external installer can replace the bundle, so the app can at
most *ask* the installer to do it.

## Chosen approach

1. **Version check** from the existing SideStore source file:
   `https://raw.githubusercontent.com/Stalk90/dol-plus-ru/QoL-apps/source.json`
   → `apps[0].version` (`1.9.6`) and `apps[0].versionDate`.
   Compare with `CFBundleShortVersionString` / `CFBundleVersion`
   (`AppInfo` already exposes both).
2. **Button "Обновить приложение"** builds
   `https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa`
   and opens the first scheme the device answers to:
   `sidestore://install?url=…`, `altstore://install?url=…`,
   `apple-magnifier://install?url=…` (TrollStore).
3. **Fallback** — open the release page in Safari with the manual
   instructions (already in README/QA).
4. **Copy** must say the installer opens, not that the app updates itself.

`source.json` is the right version source: it is already published, already
bumped by `scripts/release.py`, and is what SideStore itself reads. No new
release asset is needed.

## Changes

### `Support/Info.plist`

```xml
<key>LSApplicationQueriesSchemes</key>
<array>
    <string>sidestore</string>
    <string>altstore</string>
    <string>apple-magnifier</string>
</array>
```

Without this whitelist `canOpenURL` always returns `false`.

### New `Sources/AppUpdate.swift`

Pure logic in `AppUpdateLogic` (unit-testable), UI glue in a small view model:

```swift
struct AppRelease: Decodable {
    let version: String
}

enum AppUpdateLogic {
    static let sourceURL = URL(string:
        "https://raw.githubusercontent.com/Stalk90/dol-plus-ru/QoL-apps/source.json")!

    /// Returns the published version when it is newer than `current`, else nil.
    static func newerVersion(published: String, current: String) -> String? {
        published.compare(current, options: .numeric) == .orderedDescending
            ? published : nil
    }

    static func installURL(ipa: String, scheme: String) -> URL? {
        let encoded = ipa.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ipa
        return URL(string: scheme + encoded)
    }
}
```

```swift
@MainActor
final class AppUpdateModel: ObservableObject {
    @Published var latest: String?
    @Published var isChecking = false

    private let ipa = "https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa"
    private let schemes = ["sidestore://install?url=", "altstore://install?url=", "apple-magnifier://install?url="]

    func check() async { /* GET source.json, decode apps[0].version, compare */ }

    func install() {
        for scheme in schemes {
            if let url = AppUpdateLogic.installURL(ipa: ipa, scheme: scheme),
               UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        UIApplication.shared.open(URL(string:
            "https://github.com/Stalk90/dol-plus-ru/releases/latest")!)
    }
}
```

### UI

- Section in `HelpView` or a new "Обновления" block: current version,
  published version, state text, button.
- Hide the block when versions match.
- Add to README/QA: "обновление лаунчера ставится через SideStore".

## Edge cases and constraints

- **Marketing version matters.** SideStore compares
  `CFBundleShortVersionString`; a build-only bump is not offered as an
  update. Any launcher release that must reach users needs a patch bump.
- **7-day signing** on a free Apple ID: the button is not a substitute for
  the SideStore refresh; the copy must not promise otherwise.
- **Restart**: installing over the same bundle id (`com.stalker.dolplusru`)
  keeps `Documents/game` and saves intact; the app is restarted by iOS.
- **`canOpenURL` must run on the main actor**, after the whitelist is in
  place; verify each scheme on a real device with that installer installed.
- **Do not block game updates**: this flow is independent of the manifest,
  chunks and `GameInstaller`; a failed check must never disable the existing
  "обновить игру" button.
- **Cache**: fetch `source.json` with
  `cachePolicy: .reloadIgnoringLocalCacheData`, like `fetchManifest()`.
- **Offline**: check silently, keep the previous "no update" state.

## Acceptance criteria

1. Fresh install, published version equal → block hidden, no network errors.
2. Published version newer → button visible, tap opens SideStore with the
   IPA URL (or Safari fallback when no installer is present).
3. Installing over the old build keeps `Documents/game` and the installed
   game tag; the game update check still works after the restart.
4. `python -m pytest`, `ruff check scripts Tests`, `scripts/verify_release.py`
   stay green; `AppUpdateLogic` has unit tests for version comparison and
   URL building.

## Out of scope

App Store / TestFlight distribution, `itms-services://` OTA (needs a
certificate), MDM, jailbreak-only paths, silent background installs.

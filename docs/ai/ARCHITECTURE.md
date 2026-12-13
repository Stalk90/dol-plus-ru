# Architecture — DoL+ RU Launcher

## Targets and constraints

- SwiftUI app, iOS 15+, iPhone only (portrait + landscape).
- No Mac required for development: the IPA is built by GitHub Actions.
- The game is not bundled; it is downloaded from GitHub Releases.
- Saves must survive launcher and game updates, so the game path is fixed.

## Files

| Path | Responsibility |
|---|---|
| `Sources/DoLPlusLauncherApp.swift` | `@main`, `LauncherView`, `GameVersion`, `AppInfo`, `HelpView` |
| `Sources/GameInstaller.swift` | manifest download, part installation, update checks and the auto-check timer |
| `Sources/GameManifest.swift` | manifest/state models, install planning, SHA-256 helpers |
| `Sources/FileDownloader.swift` | resumable asset downloader |
| `Sources/GameWebView.swift` | `WebViewStore`, `GameContainerView`, `GameWebView`, `GameScreen`, saves UI, document picker |
| `Sources/GameSave.swift` | `SaveReader` (chunked `Save.serialize()` transfer) and `SaveReadFailure` messages |
| `Support/Info.plist` | bundle ID, version/build, launch screen, file sharing, fullscreen |
| `source.json` | SideStore source with app metadata, links and IPA size |
| `version.json` | single source of truth for app and game versions |
| `scripts/*.py` | version check, release automation, release verification |
| `.github/workflows/*` | build, metadata validation, daily healthcheck |

## Launcher flow

1. `LauncherView.onAppear` calls `installer.refresh()`, scans `Documents` for
   folders containing an HTML file and starts the auto-check timer.
2. Every check downloads `manifest.json` from `releases/latest` and compares
   `game.tag`, `html.sha256` and `img.sha256` with the installed state.
3. If no game is installed, `installer.installLatest()` downloads the HTML pack
   and the image pack, verifies their SHA-256, unpacks them into
   `Documents/game` and stores the installed hashes.
4. Later updates compare per-chunk hashes from `manifest.html.chunks` with the
   installed HTML: only changed 256 KiB chunks are fetched with HTTP Range
   requests against `DoLPlus_RU.html`, then the file is reassembled and its
   full SHA-256 is verified. The image pack is skipped unless `img.sha256`
   changed. If a proxy refuses Range requests, the launcher falls back to the
   deflated HTML pack.
5. Checks run on launch, when the app becomes active and every 15 minutes
   while it stays open; the launcher throttles them to once per 10 minutes.
6. Selecting a version presents `GameScreen` in a `fullScreenCover`; its menu
   also offers a manual update check.

### Background update alerts

`UpdateNotifier` registers a `BGAppRefreshTask`
(`com.stalker.dolplusru.refresh`, declared in `Support/Info.plist` together with
`UIBackgroundModes → fetch`). It is scheduled on launch and whenever the app
goes to the background, with `earliestBeginDate` six hours ahead; iOS decides
the real wake-up time.

On wake it fetches the same `manifest.json`, compares `game.build` with the
build parsed from the installed tag (`game-…-r115` → 115) and posts a local
notification when the remote build is higher. Nothing is sent more than once
per build (`notifiedGameBuild`), and the checks can be disabled with the
«Уведомлять об обновлениях» toggle (`backgroundUpdateChecks`, default on).

No server or APNs entitlement is involved: local notifications survive
SideStore re-signing, while true push would need a backend plus a push-enabled
profile. The notification carries `gameBuild`/`gameTag` in `userInfo` for
future deep linking; today the app simply checks again on activation.

`GameInstaller` stores `GameInstallState` (tag + HTML/image hashes) in
`UserDefaults["installedGameState"]`. Legacy installs are migrated by hashing
the installed HTML once; when it matches the published manifest, the image hash
is adopted without a re-download.

Assets in the `v1` release:

| Asset | Purpose |
|---|---|
| `manifest.json` | versions, sizes, SHA-256, chunk-list reference and translation notes |
| `html-chunks.json` | content-defined HTML chunks (offsets + SHA-256) |
| `DoLPlus_RU.html` | raw HTML (~67 MB) used for Range chunk reads |
| `DoLPlus_RU_html.zip` | deflated single-file HTML archive (~11 MB) |
| `DoLPlus_img.zip` | stored `img/` tree (~130 MB, only when art changes) |
| `DoLPlus_iOS_RU.zip` | legacy full package kept for launcher ≤ 1.9.1 |

## Game screen

`GameScreen` owns a `WebViewStore` (one `WKWebView` per screen) and overlays a
`Menu` button in the bottom-right corner with:

- app version (disabled item, from `AppInfo.version`);
- zoom submenu (50–110% and reset);
- quick save / quick load;
- export / import;
- close.

Quick save and export cannot call `Save.serialize()` from the launcher: `Save`
is not a page global in DoL (SugarCube keeps it inside its own closure, and the
story JavaScript exposes only `window.SerializeGame`), so such a call throws
`ReferenceError: Save is not defined`. `SaveReader` (`Sources/GameSave.swift`)
resolves `window.SerializeGame` (with a `window.Save.serialize` fallback), runs
a small probe that reports why saving is impossible (`notReady`, `disallowed`,
`ironman`, `empty`, a game exception), parks the text on
`window.__dolLauncherSave` and reads it back in 128 KiB slices, because a save
is megabytes long and WKWebView may drop a single huge return value.

The WebView is wrapped by `GameWebView` (a `UIViewRepresentable`) which returns
a `GameContainerView`.

## Zoom implementation

Why not the obvious APIs:

- `WKWebView.pageZoom` changes layout unevenly on iOS (images shrink while text
  and blocks stay large) and broke the saves dialog.
- `scrollView.setZoomScale` shrinks the rendered page as a bitmap, leaving black
  bars and cropping in landscape.

The working approach is a virtual-size container:

```swift
let layoutSize = CGSize(width: bounds.width / zoom, height: bounds.height / zoom)

webView.transform = .identity
webView.layer.anchorPoint = CGPoint(x: 0, y: 0)
webView.layer.position = .zero
webView.bounds = CGRect(origin: .zero, size: layoutSize)
webView.transform = CGAffineTransform(scaleX: zoom, y: zoom)
```

The page lays out at the larger virtual width, so text reflows and the content
fills the screen after scaling. There are no black bars and rotation simply
changes `bounds`, which triggers `layoutSubviews` and recomputes the layout.

Zoom range: `0.3 ... 1.0`. Menu labels are relative to 0.6:

| Menu | Scale |
|---|---|
| 50% | 0.30 |
| 60% | 0.36 |
| 70% | 0.42 |
| 80% | 0.48 |
| 90% | 0.54 |
| 100% | 0.60 |
| 110% | 0.66 |

The selected value is saved in `UserDefaults["gameZoomScale"]` and restored on
load. Pinch updates the same value through `UIPinchGestureRecognizer` on the
container.

## Saves

- Game state lives in WebView `localStorage` under the fixed file URL in
  `Documents/game`.
- Quick save: `Save.serialize()` → `Documents/QuickSave.save`.
- Quick load: read the file and call `DoLSave.import` or `DeserializeGame`.
- Export: write a timestamped `.save` and show `UIActivityViewController`.
- Import: `UIDocumentPickerViewController` (copy mode) then the same JS import.

## Versioning and release metadata

`version.json` is authoritative:

```json
{
  "app": { "version": "1.9.1", "build": 11 },
  "game": { "version": "0.5.12.11", "build": 74 },
  "releasedAt": "2026-12-11T22:53:11Z"
}
```

`scripts/release.py` writes these values into `Support/Info.plist` and
`source.json`, so the three files cannot drift. `scripts/check_versions.py`
fails CI if they do.

`source.json` must keep:

- `apps[0].version` equal to `version.json` app version;
- `apps[0].size` equal to the published IPA size;
- Markdown links in the top-level `description` (SideStore "About") and in the
  app/version descriptions;
- permanent `downloadURL` ending with `/DoLPlusLauncher.ipa`.

## Launcher self-update (planned)

The launcher updates the game from the manifest, but cannot install a new
build of itself: the bundle is read-only and iOS has no self-install API.
The plan is a version check against `source.json` plus a button that hands
the IPA to SideStore/AltStore by URL scheme. Full design, constraints and
acceptance criteria: `docs/ai/APP_SELF_UPDATE.md`.

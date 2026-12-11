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
| `Sources/GameInstaller.swift` | GitHub API, download/unpack, install/update, installed version |
| `Sources/GameWebView.swift` | `WebViewStore`, `GameContainerView`, `GameWebView`, `GameScreen`, saves UI, document picker |
| `Support/Info.plist` | bundle ID, version/build, launch screen, file sharing, fullscreen |
| `source.json` | SideStore source with app metadata, links and IPA size |
| `version.json` | single source of truth for app and game versions |
| `scripts/*.py` | version check, release automation, release verification |
| `.github/workflows/*` | build, metadata validation, daily healthcheck |

## Launcher flow

1. `LauncherView.onAppear` calls `installer.refresh()` and scans
   `Documents` for folders containing an HTML file.
2. If no game is installed, `installer.installLatest()` downloads
   `DoLPlus_iOS_RU.zip` from `releases/latest`, unzips it, finds the folder
   containing `DoLPlus_RU.html`, and moves it to `Documents/game`.
3. If a game exists, `installer.checkForUpdate(silent: true)` compares the
   installed version with the latest release tag/asset.
4. Selecting a version presents `GameScreen` in a `fullScreenCover`.

`GameInstaller` uses the GitHub REST API and stores the installed game version
in `UserDefaults["installedGameVersion"]`.

## Game screen

`GameScreen` owns a `WebViewStore` (one `WKWebView` per screen) and overlays a
`Menu` button in the top-right corner with:

- app version (disabled item, from `AppInfo.version`);
- zoom submenu (50–110% and reset);
- quick save / quick load;
- export / import;
- close.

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

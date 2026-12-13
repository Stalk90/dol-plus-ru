# DoL+ RU Launcher for iPhone

A small SwiftUI wrapper that downloads and runs the Russian build of
*Degrees of Lewdity Plus* on iPhone. The game itself is not bundled: the app
downloads a ZIP from GitHub Releases and keeps it inside its own Documents
folder.

- Current app version: **1.9.8 (build 19)**
- Current game package: **0.5.12.11 (RU build 74)**
- Minimum iOS: **15.0**
- Bundle ID: `com.stalker.dolplusru`

## Download

Permanent links (always the latest release):

```
https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa
https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlus_iOS_RU.zip
```

SideStore source:

```
https://raw.githubusercontent.com/Stalk90/dol-plus-ru/QoL-apps/source.json
```

## Features

- automatic download of the game on first launch;
- update check against GitHub Releases;
- fixed game path (`Documents/game/DoLPlus_RU.html`), so saves survive
  launcher/game updates;
- quick save / quick load, export and import of saves;
- pinch-to-zoom and a zoom menu (50–110%, 100% = the old 60% view);
- fullscreen WebView without safe-area frames;
- visible app version in the launcher and in the in-game menu.

## Repository layout

```
Sources/
  DoLPlusLauncherApp.swift   launcher UI, version display, Help screen
  GameInstaller.swift        manifest download, part installation, update checks
  GameManifest.swift         manifest models, install planning, SHA-256 helpers
  FileDownloader.swift       resumable asset downloads
  GameWebView.swift          WKWebView, zoom container, saves menu
  GameSave.swift             chunked save transfer and save error reasons
Support/
  Info.plist                 bundle settings, file sharing
scripts/
  check_versions.py          local version consistency check
  check_docs.py              documentation layout check
  verify_release.py          release freshness/authenticity check
  release.py                 one-command release (with --simulate)
tests/                       Python tests for versioning/release parsing
version.json                 single source of truth for app/game versions
source.json                  SideStore source
QA.md                        Russian troubleshooting (user-facing)
docs/ai/                     English canonical documentation for the agent
```

Where to look:

| Need | File |
|---|---|
| Game update logic, auto checks | `Sources/GameInstaller.swift` |
| Manifest/chunk models, SHA-256, CDC | `Sources/GameManifest.swift` |
| Resumable downloads, Range requests | `Sources/FileDownloader.swift` |
| Launcher UI, changelog sheet | `Sources/DoLPlusLauncherApp.swift` |
| In-game menu, zoom, saves | `Sources/GameWebView.swift` |
| Release automation | `scripts/release.py` |
| Release verification | `scripts/verify_release.py` |
| Architecture and assets | `docs/ai/ARCHITECTURE.md` |
| Fixed problems | `docs/ai/TROUBLESHOOTING.md` |

## Build locally

The IPA is built by GitHub Actions (`.github/workflows/build-ios.yml`) on a
`macos-15` runner with XcodeGen and a SwiftPM cache. Unit tests run in
`.github/workflows/test-ios.yml`. Manual build:

```bash
xcodegen generate
xcodebuild -project DoLPlusLauncher.xcodeproj -scheme DoLPlusLauncher \
  -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO build
```

## Install

1. Download `DoLPlusLauncher.ipa` to the iPhone.
2. Open SideStore → My Apps → `+` and choose the IPA, or import it in iLoader.
3. Trust the certificate if iOS asks.
4. Launch the app once; it downloads the game (~11 MB HTML pack and the
   ~130 MB image pack on the first run).
5. Later updates download only the parts that changed: a translation-only
   release fetches just the changed 256 KiB HTML chunks (tens of KB), and the
   ~130 MB image pack is downloaded only when the art changes.

The launcher checks for game updates on launch, when the app becomes active
and every 15 minutes while it stays open. The in-game menu also has a manual
"Проверить обновление" item.

Installing a new IPA over the old one keeps the app container, so game saves
remain.

## Saves

The in-game **⋯** menu (bottom-right corner) provides:

- quick save to `Documents/QuickSave.save`;
- quick load from the same file;
- export to a share sheet;
- import from Files.

A save is several megabytes, so it is read from the web view in slices. The
launcher also cannot call `Save.serialize()` — `Save` is not a page global in
DoL, only `window.SerializeGame` is — so it goes through that entry point, asks
the game why saving is impossible and shows the real reason (page still loading,
the scene forbids saving, ironman mode, a game error) instead of a generic
failure.

Regular in-game save slots also work and stay inside the app container.

## Release process

```bash
python scripts/release.py
```

The script bumps `version.json`, updates `Info.plist` and `source.json`,
triggers the build, uploads the IPA and `checksums.txt`, writes the real IPA
size into `source.json`, and runs `verify_release.py`.

Daily authenticity/freshness checks run in
`.github/workflows/healthcheck.yml`. See [RELEASE.md](RELEASE.md) for details.

## Documentation policy

- English files are canonical and are the only ones used while working:
  `README.md`, `AGENTS.md`, `CHANGELOG.md`, `RELEASE.md`, `docs/ai/*`.
- Russian files are user-facing copies: `README.ru.md`, `QA.md`. Update them
  only when their content actually changes or a user needs the new information.
- The agent instructions live in [AGENTS.md](AGENTS.md).

## Upstream

Game: *Degrees of Lewdity Plus* by Vrelnir / DoL+ contributors.
This is a non-commercial Russian localization and launcher.

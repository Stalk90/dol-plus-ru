# AGENTS.md — instructions for AI agents

This repository builds the DoL+ RU launcher for iPhone. Read this file before
changing code. English documentation is canonical; Russian files are
user-facing copies.

## Canonical documentation (work from these)

1. `README.md` — overview, permanent links, build/install basics.
2. `RELEASE.md` — versioning and release procedure.
3. `docs/ai/ARCHITECTURE.md` — components and data flow.
4. `docs/ai/TROUBLESHOOTING.md` — verified fixes for known problems.
5. `version.json` — the single source of truth for app/game versions.
6. Cold start for a new agent: `E:\AI_projects\dol+\docs\ai\COLD_START.md`.

Russian copies (`README.ru.md`, `QA.md`) are updated only when the content
changes or the user needs them. Do not treat them as the source of truth.

## Invariants (do not break)

- Release asset names: `DoLPlusLauncher.ipa`, `DoLPlus_iOS_RU.zip`
  (legacy full package), `manifest.json`, `DoLPlus_RU.html` (raw, for Range
  reads), `DoLPlus_RU_html.zip`, `DoLPlus_img.zip`, `checksums.txt`.
- Permanent URLs: `releases/latest/download/<asset>`.
- SideStore source raw URL:
  `https://raw.githubusercontent.com/Stalk90/dol-plus-ru/QoL-apps/source.json`.
- Bundle ID: `com.stalker.dolplusru`.
- Game path inside the app: `Documents/game/DoLPlus_RU.html` with `img/`
  next to it. Changing it loses saves.
- `source.json` size must equal the published IPA size.
- App version in `version.json`, `Support/Info.plist` and `source.json` must
  match; `scripts/check_versions.py` enforces this.

## Versioning

- `app.version` — SemVer-ish `MAJOR.MINOR.PATCH`; `app.build` always grows.
- `game.version` / `game.build` — upstream DoL+ version and RU build number.
- Every published IPA increments `app.build`.
- Use `scripts/release.py`; never hand-edit only one version location.

## Build and release

```bash
python scripts/check_versions.py          # local consistency
python -m pytest                          # Python tests
ruff check scripts tests                  # lint
python scripts/release.py --simulate      # version/source update dry run
python scripts/release.py                 # full release (patch by default)
python scripts/verify_release.py          # freshness + authenticity
```

CI:

- `.github/workflows/build-ios.yml` — IPA build on `macos-15`
  (artifact `DoLPlusLauncher-ipa`).
- `.github/workflows/test-ios.yml` — Swift unit tests on `macos-15`.
- `.github/workflows/validate.yml` — metadata, lint and Python tests.
- `.github/workflows/healthcheck.yml` — daily verification of the published
  release, digests, versions and permanent links.

## Architecture in one paragraph

`DoLPlusLauncherApp.swift` hosts the launcher UI and `GameInstaller`, which
talks to the GitHub API, downloads `DoLPlus_iOS_RU.zip`, unpacks it and moves
the folder with `DoLPlus_RU.html` into `Documents/game`. `GameWebView.swift`
contains `WebViewStore`, `GameContainerView`, `GameWebView` and `GameScreen`:
the container lays the `WKWebView` out at `bounds / zoom` and scales it with a
`CGAffineTransform` anchored at the top-left, so the page reflows and fills the
screen at any zoom. Pinch and the zoom menu change the same `zoom` value,
persisted in `UserDefaults["gameZoomScale"]`.

## Rules for changes

- Keep Swift style consistent with the existing files (4 spaces, small types,
  no force unwraps except documented cases).
- Do not reintroduce `pageZoom` or `scrollView.setZoomScale` for the zoom menu:
  both produced uneven scaling or black bars (see `docs/ai/TROUBLESHOOTING.md`).
- Do not add safe-area insets around the game; it must stay fullscreen.
- Keep saves compatible: do not change the game path or the bundle ID.
- Prefer small commits with messages `area: change` (`app:`, `source:`,
  `docs:`, `ci:`), and update `CHANGELOG.md` for user-visible changes.
- Record every new problem and its verified fix in
  `docs/ai/TROUBLESHOOTING.md` (English) and, when user-facing, in `QA.md`.

## Verification before finishing

1. `python scripts/check_versions.py` passes.
2. `python -m pytest` passes; `ruff check scripts tests` is clean.
3. If UI/zoom changed, describe the manual device check (portrait,
   landscape, pinch, menu 50–110%, save dialog).
4. If a release was made, `python scripts/verify_release.py` passes.
5. `python scripts/release.py --simulate` updates all version files in a
   temp copy without touching the repository.

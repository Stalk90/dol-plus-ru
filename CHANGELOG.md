# Changelog

All user-visible changes to the DoL+ RU launcher. Dates are UTC.
Version format: app version (build) — game version/build.

## 1.9.9 (20) — 2026-12-13
- Quick save works again. The launcher called `Save.serialize()`, but `Save` is
  not a page global in DoL — SugarCube keeps it in its own closure and only the
  story JavaScript exposes `window.SerializeGame`. The call threw
  `ReferenceError: Save is not defined`, which 1.9.8 reported as «Игра ещё
  загружается». The reader now uses `window.SerializeGame` (with a
  `window.Save.serialize` fallback), so saving and export work.
- The save probe now checks `window.V` and `window.Config`, so ironman mode and
  the "scene forbids saving" case are reported correctly.

## 1.9.8 (19) — 2026-12-13
- The in-game **⋯** menu moved from the top-right to the bottom-right corner,
  so it no longer covers the translation version line at the top.
- Quick save got a real error report instead of «Не удалось получить
  сохранение. Проверь, что игра загрузилась.»: the page is still loading, the
  scene forbids saving (`nosave` tag or the scene viewer), ironman mode allows
  the autosave only, or the game itself threw.
- The save is parked in the page and read in 128 KiB slices with a length
  check (`Sources/GameSave.swift`), so a multi-megabyte save cannot be lost by
  a single large JavaScript return value.
- Export to a file uses the same reader, so it reports the same reasons.

## 1.9.7 (18) — 2026-12-13
- Background update alerts: iOS wakes the launcher periodically
  (`BGAppRefreshTask`), it fetches `manifest.json` and posts a local
  notification when a newer translation build is published. No server and
  no push entitlement, so it keeps working after SideStore re-signing; the
  wake-up time is chosen by iOS.
- The alert is shown once per build and only when the installed game is
  older; notification permission is asked once, on the first launch with
  the game installed.
- New toggle «Уведомлять об обновлениях» turns the background checks off.
- «О приложении» now links to the latest release page and to the direct IPA
  download, so the published version can be checked without leaving the app.

## 1.9.4 (15) — 2026-12-12
- The game package is split into `DoLPlus_RU_html.zip` (~11 MB) and
  `DoLPlus_img.zip` (~130 MB) with `manifest.json`; the launcher downloads only
  the parts whose SHA-256 changed. The legacy full ZIP stays for older apps.
- HTML updates are chunked (content-defined, 16–128 KiB): only changed chunks
  are fetched with HTTP Range requests, so a translation-only game release is
  tens of kilobytes (measured: 3 of 640 chunks, ~71 KB gzipped).
- The launcher shows the installed translation version and a short changelog
  from the manifest `translation` block (cached for offline display); the game
  menu has the same info and a manual update check.
- Updates resume after a dropped connection instead of restarting.
- Automatic update check: on launch, on return to foreground and every
  15 minutes while the app is open (throttled to once per 10 minutes).
- Installed hashes are stored in `UserDefaults["installedGameState"]`;
  legacy installs migrate without re-downloading.

## Unreleased — tooling
- Python tests (pytest) and lint (ruff) in CI.
- Swift unit tests for version formatting and zoom/layout math.
- `release.py --simulate` for a safe dry run of version updates.
- Cold-start guide and bootstrap/check-all commands in the workspace.
- CI moved to `macos-15`, actions pinned, SwiftPM cache enabled.
- Data split: active `.txt` in `data/`, historical dumps in `docs/reference/`,
  with reference checks; local browser preview for the packaged game.
- `CURRENT.md` / `HISTORY.md` split; English docs remain canonical.

## 1.9.1 (12) — 2026-12-11
- Tooling-only rebuild: standardized docs, single version source, release
  automation and daily authenticity/freshness checks. No gameplay changes.

## 1.9.1 (11) — 2026-12-11
- Fixed zoom for real: the WebView is laid out at `bounds / zoom` and scaled
  with `CGAffineTransform`, so the page reflows and fills the screen.
- No black bars in portrait or landscape; rotation recalculates the layout.
- Pinch and the zoom menu (50–110%) change the same persisted scale.
- Added release tooling: `version.json`, `check_versions.py`, `release.py`,
  `verify_release.py`, daily healthcheck workflow.

## 1.9 (10) — 2026-12-11
- App version is now visible in the launcher ("О приложении") and in the
  in-game ⋯ menu.
- Pinch-to-zoom enabled; zoom menu restored after 1.8.
- Known issue: scroll-view zoom produced black bars — fixed in 1.9.1.

## 1.8 (9) — 2026-12-11
- Zoom fixed at the proven 60% view (`pageZoom = 0.6`); zoom menu removed.
- SideStore source "About" gained direct ZIP/IPA Markdown links.
- Known issue: no zoom choice, view too large for some users.

## 1.7 (8) — 2026-12-11
- Attempted native scroll-view zoom with delayed re-application.
- Known issue: portrait changes had no effect; landscape cropped.

## 1.6 (7) — 2026-12-11
- Switched from `pageZoom` to scroll-view zoom.
- Known issue: no visible difference on device.

## 1.5 (6) — 2026-12-11
- Zoom remapped so the old 60% view became the new 100%.
- Menu 60–110%, default 100%.
- Known issue: `pageZoom` scaled images and text unevenly.

## 1.4 (5) — 2026-12-11
- Added 60% and 70% zoom options.
- Source metadata updated for SideStore.

## 1.3 (4) — 2026-12-11
- Reverted safe-area frames: fullscreen game again.
- Fixed zoom persistence after navigation; options 60–110%.
- Added app icon.
- Permanent links switched to `releases/latest/download/...`.

## 1.2 (3) — 2026-12-11
- SideStore source (`source.json`), raw GitHub URL.
- Autodownload and save import/export stabilized.

## 1.1 and earlier
- Initial launcher: local game scan, fullscreen WebView, quick saves.

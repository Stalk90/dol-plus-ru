# Troubleshooting — verified fixes

English canonical version. The Russian user-facing copy is `QA.md`; update it
from this file when needed. Append new problems in the same format:
**problem / cause / fix / files**.

## Zoom

### `pageZoom` scales images but not text/blocks

**Problem:** with `WKWebView.pageZoom < 1` images with `max-width: 100%`
shrink, while text and layout blocks stay large; at 60% the saves dialog was
unusable.

**Cause:** iOS `pageZoom` changes the layout viewport and reflows content
instead of applying a uniform visual scale.

**Fix:** do not use `pageZoom` for the zoom menu.

### `scrollView.setZoomScale` leaves black bars

**Problem:** the page shrinks to 60% and occupies only part of the screen;
portrait changes may do nothing and landscape may crop.

**Cause:** scroll-view zoom scales the rendered content as a bitmap; it does
not reflow the page.

**Fix:** do not use `scrollView` zoom for the menu.

### Working zoom: virtual-size container

**Fix:** `GameContainerView` lays the WebView out at `bounds / zoom` and applies
a matching `CGAffineTransform` anchored at `(0, 0)`. The page reflows at the
virtual width and fills the screen after scaling.

```swift
let layoutSize = CGSize(width: bounds.width / zoom, height: bounds.height / zoom)
webView.layer.anchorPoint = CGPoint(x: 0, y: 0)
webView.layer.position = .zero
webView.bounds = CGRect(origin: .zero, size: layoutSize)
webView.transform = CGAffineTransform(scaleX: zoom, y: zoom)
```

Range `0.3...1.0`, default `0.6` (menu 100%). Pinch and menu change the same
value, persisted in `UserDefaults["gameZoomScale"]`. Verified in 1.9.1
(build 11) in portrait, landscape, pinch and menu.

### Black bars only in landscape

**Cause:** a fixed zoom scale without recalculating the layout size after
rotation.

**Fix:** recompute in `layoutSubviews` every time `bounds` changes; do not cache
the virtual size across rotations.

## SideStore source

### "About" text does not change

**Cause:** SideStore shows the **top-level** `description` of the source, not
the app's `localizedDescription`.

**Fix:** put links in all three places:

- `description`;
- `apps[0].localizedDescription`;
- `apps[0].versions[0].localizedDescription`.

SideStore renders Markdown (`CollapsingMarkdownView` enables `.link` and opens
URLs with `UIApplication.shared.open`).

### New source text/links appear late

**Cause:** `raw.githubusercontent.com` caches for 5 minutes
(`Cache-Control: max-age=300`); SideStore also caches the source.

**Fix:** wait ~5 minutes, then refresh the source in SideStore
(Sources → pull to refresh); if needed, remove and re-add it.

Check the committed file without CDN cache:

```powershell
gh api -H "Accept: application/vnd.github.raw" `
  "repos/Stalk90/dol-plus-ru/contents/source.json?ref=QoL-apps"
```

### SideStore does not offer an update

**Cause:** automatic updates work for apps installed from a source; an IPA
installed manually is not linked to the source.

**Fix:** reinstall from the source, or update manually with the permanent IPA
link. Installing over the old version keeps the app container and saves.

## Build and release

### Build stuck in the queue

Use the Intel runner `macos-15-intel`; `macos-15` may wait much longer.
Cancel a stuck run:

```powershell
gh run cancel <RUN_ID> --repo Stalk90/dol-plus-ru
```

### Version/size mismatch

**Cause:** version or `size` edited in only one of `Info.plist`,
`source.json`, `version.json`.

**Fix:** run `python scripts/check_versions.py`; for a full release use
`python scripts/release.py`, which updates all three files and writes the real
IPA size after upload.

### Release looks updated but SideStore sees the old version

Check `scripts/verify_release.py` output. It compares the latest release
assets, `checksums.txt`, the IPA embedded plist, `source.json`, the raw source
and the permanent links.

### `docs check` warns that README.ru.md is older than README.md

**Cause:** `release.py` rewrites the English README (version line) and the check
compares the last commit timestamps.

**Fix:** `release.py` now updates the version line in `README.ru.md` too and
commits both files. If the warning appears for other content, update the Russian
copy in the same commit.

### `Translation must conform to Encodable`

**Cause:** the manifest model was `Decodable` only, but the launcher caches the
translation block in `UserDefaults` and needs `Codable`.

**Fix:** keep `GameManifest.Translation` (and its `Entry`) `Codable`.

## Incremental game updates

### A text-only update still downloads the whole HTML

Chunk boundaries must follow content, not fixed offsets: insertions shift every
later byte, so fixed 256 KiB chunks reported 256 of 258 chunks changed (99.2%).
The fix is content-defined chunking (gear hash, 16–128 KiB,
`ContentChunker`/`build_game_packs.py`). Verify with the chunk delta tooling:
a text-only rebuild should change only a few chunks.

Chunks are published separately in `html-chunks.json` so the periodic
`manifest.json` check stays ~1.5 KB instead of ~70 KB. The launcher downloads
the chunk table only when it is about to update.

### Old launcher versions after a manifest schema change

Keep new manifest fields optional and never remove fields that older clients
read. Schema 3 dropped `html.chunks`; launcher 1.9.2/1.9.3 treat the missing
table as "no chunks" and fall back to the deflated HTML pack, which is correct.

### Chunk download fails behind a proxy

`FileDownloader.fetchChunk` requires `206 Partial Content` and verifies each
chunk hash. Any failure makes `installHTMLChunks` throw and the installer falls
back to `DoLPlus_RU_html.zip`. Do not remove that fallback.

### Update check download size

`manifest.json` is fetched on launch, on foreground and every 15 minutes
(throttled to 10 minutes). Keep it small: chunk tables and other bulk data belong
in separate assets referenced by name and SHA-256.

## Saves

### Saves disappeared after update

**Cause:** the game HTML moved to a different path or the bundle ID changed.

**Fix:** keep `Documents/game/DoLPlus_RU.html` and
`com.stalker.dolplusru`. The app replaces files in `Documents/game`; it does not
delete the container.

### Import fails

**Fix:** use the in-game **⋯ → Импорт из файла…** (copy mode). The JS falls back
from `DoLSave.import` to `DeserializeGame`.

### Quick save says «Не удалось получить сохранение. Проверь, что игра загрузилась.»

**Problem:** pressing quick save (or export) ended with that alert, even with the
game fully loaded. After the first fix the app said «Игра ещё загружается…»
forever, in every location.

**Cause:** `Save` is **not** a page global in DoL. SugarCube's engine keeps the
`Save` object inside its own closure; the story JavaScript is evaluated inside
that closure, which is why `window.SerializeGame = Save.serialize` works there.
A script evaluated from `WKWebView.evaluateJavaScript` lives in the page world,
where `typeof Save` is `"undefined"` and `Save.serialize()` throws
`ReferenceError: Save is not defined`. Verified against the real HTML in a
browser: `typeof Save → undefined`, `typeof window.SerializeGame → function`,
`typeof window.DoLSave → object`.

Secondary issues: a save is megabytes long (WKWebView may return nothing for a
single huge string), and `Save.serialize()` legitimately returns `null` when the
game forbids saving (`Config.saves.isAllowed()`: a `nosave` tagged passage or the
scene viewer).

**Fix:** `SaveReader` (`Sources/GameSave.swift`).

1. Use `window.SerializeGame` (fallback `window.Save.serialize`), never the bare
   `Save` identifier.
2. A small probe returns `{ ok: false, reason: … }` for `notReady`,
   `disallowed` (`window.Config.saves.isAllowed()`), `ironman`
   (`window.V.ironmanmode`), `empty`, or a game exception with its message;
   Swift maps each reason to its own text.
3. When saving is allowed, the text is stored on `window.__dolLauncherSave`,
   its length is checked, and it is read back with `substring` in 128 KiB
   slices; every slice length is verified, then the page entry is cleared.

**Files:** `Sources/GameSave.swift`, `Sources/GameWebView.swift`,
`Tests/AppLogicTests.swift`.

**Verified:** on device, launcher 1.9.9 (20), Orphanage main hall — quick save
writes `Documents/QuickSave.save` and quick load restores it.

## Game runtime

### Wardrobe crash: `<<listsleepoutfits>>` / `State.local.outfit.type`

**Problem:** entering the orphanage bedroom after creating a custom outfit failed
with `<<listsleepoutfits>>: errors within widget code (<<if>>: bad conditional
expression in <<if>> clause: TypeError: undefined is not an object (evaluating
'State.local.outfit.type'))`.

**Cause:** `wardrobeNewOutfit` in `src/story.twee` had `<<print
window.clothingNameRu($worn.<slot>.name)>>` injected inside a multi-line
`<<set _newOutfit to { ... }>>` object literal. The `<<set>>` expression failed
with `SyntaxError`, `_newOutfit` stayed `undefined`, and `<<set
$outfit.push(_newOutfit)>>` stored an `undefined` element in the save's
`$outfit` array. Every outfit loop then crashed on `$_outfit.type`. The same
bug also saved Russian display names instead of English logic names.

**Fix:** restore plain English logic names in `_newOutfit` (`clone($worn.slot.name)`);
add `outfitCleanup` to compact sparse arrays (`Array.from`), drop
`undefined`/non-object entries, normalize missing `type`, and reindex
`$outfit` — called on save load (`backComp`), at the top of `modupdate` (before
the `modRingsEarrings` migration) and at outfit UI entry points; also define `_equip` before the color branch in `wardrobeNewOutfit`
so the default unchecked-colors path no longer hits `<<for range undefined>>`;
make `polish_clothing_names.py` skip multi-line expression
macros; teach `tools/check_macros.py` to reject raw nested `<<print>>`/`<<=>>`
inside expression macros. Shipped in game build r311.


**Follow-up (r312):** old saves could also contain sparse holes in `$outfit`
(e.g. after compression); `Array.from` now compacts them before the
`<<doVersionCheck>>` / `<<modRingsEarrings>>` migration in Temple Quarters,
and `outfitCleanup` also runs at the start of `modupdate`.

**Verified:** on rebuilt HTML in Chromium — a save with `undefined` in `$outfit`
heals on `<<listsleepoutfits>>` and renders the wardrobe; outfit creation parses
and stores English names; `tools/check_macros.py` and workflow tests pass.

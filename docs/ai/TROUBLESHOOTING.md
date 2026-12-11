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

## Saves

### Saves disappeared after update

**Cause:** the game HTML moved to a different path or the bundle ID changed.

**Fix:** keep `Documents/game/DoLPlus_RU.html` and
`com.stalker.dolplusru`. The app replaces files in `Documents/game`; it does not
delete the container.

### Import fails

**Fix:** use the in-game **⋯ → Импорт из файла…** (copy mode). The JS falls back
from `DoLSave.import` to `DeserializeGame`.

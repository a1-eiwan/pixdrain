# PixDrain

PixDrain is a Safari **Action Extension** for iOS that lists every image on
the web page you are currently viewing and lets you save the ones you pick
straight to your Photos library — a modern, maintained take on the classic
ImageDrain workflow.

## How it works

1. In Safari, open a page and tap the **Share** button.
2. Tap **PixDrain** in the share sheet (enable it once via
   *Edit Actions...* at the bottom of the sheet).
3. Before the extension UI appears, Safari runs
   `PixDrainAction/PixDrainPreprocess.js` in the page. It walks the DOM and
   collects image URLs from:
   - `<img>` elements (largest `srcset` candidate, `currentSrc`, `src`,
     and lazy-loading attributes such as `data-src` / `data-original`)
   - `<picture>` / `<source srcset>`
   - `<input type="image">`
   - CSS `background-image` URLs (from computed styles)
   - `<a>` links that point directly at image files
     (jpg / jpeg / png / gif / webp / avif / svg / bmp / ico)
   - `og:image` / `twitter:image` meta tags

   URLs are resolved against the page URL and deduplicated.
4. The native side (`ActionViewController`) shows the results as a thumbnail
   grid with per-image pixel sizes, a minimum-size filter
   (All / ≥100px / ≥300px / ≥500px), Select All / Clear, and multi-select.
5. **Save** downloads each selected file and stores the *raw bytes* in the
   Photos library via `PHAssetCreationRequest`, so animated GIFs and modern
   formats (WebP, AVIF) keep their original encoding. Failures are reported
   per file.

Notes and limits:

- `data:` and `blob:` URLs are skipped — they cannot be re-fetched by the
  extension.
- Images rendered only on `<canvas>`/WebGL, or behind a login session the
  extension cannot share, may not be retrievable.
- SVG files are listed, but the Photos library may refuse to store them;
  such failures show up in the per-file summary.

## Project layout

| Path | Contents |
| --- | --- |
| `PixDrain/` | Host app (SwiftUI) — explains how to enable the extension. Bundle ID `io.github.a1eiwan.pixdrain`. |
| `PixDrainAction/` | Action extension (UIKit view controller + preprocessing JS). Bundle ID `io.github.a1eiwan.pixdrain.action`. |
| `PixDrain.xcodeproj` | Hand-maintained Xcode project, two targets, iOS 17.0, Swift 5, no dependencies. |
| `.github/workflows/build.yml` | CI build (see below). |

## Building

The GitHub Actions workflow mirrors the pipeline used for the Irodori iOS
sample: on every push to `main` (and on `v*` tags) it runs on a macOS
runner and builds the app **unsigned**:

```sh
xcodebuild build \
  -project PixDrain.xcodeproj \
  -scheme PixDrain \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
```

The resulting `PixDrain.app` is zipped into
`artifacts/PixDrain-unsigned.ipa` and uploaded as a workflow artifact.
Tag builds additionally publish the IPA as a GitHub Release asset.

## Installing (SideStore)

1. Download `PixDrain-unsigned.ipa` from the workflow artifacts or the
   GitHub Release.
2. In **SideStore**, tap **+** and choose the IPA.
3. If SideStore asks about app extensions, choose
   **“Keep App Extensions (Use Main Profile)”** — PixDrain's share-sheet
   extension must be kept, or the app will not appear in Safari.
4. Open Safari, tap Share → **Edit Actions...**, and turn **PixDrain** on.
5. The first time you save, iOS asks for Photos *add* permission
   (“PixDrain” would like to add to your Photos). The extension only ever
   adds; it never reads your library.

> The extension needs a standalone install: iOS does not register share-sheet
> extensions for apps that live inside LiveContainer, so PixDrain cannot be
> used as a LiveContainer guest app.

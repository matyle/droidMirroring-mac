# Promo video and README images

The 40-second tour (`website/public/video/promo-*.mp4`), its GIF loop and the README / website
images (`website/public/screenshots/`) are drawn here in HTML and rendered with headless Chrome.
Nothing is recorded from a real phone: the windows follow the app's SwiftUI layout, and the
phone's apps, photos and text are made up.

```bash
cd promo
pnpm install
node render.mjs serve                 # preview film.html / stills.html in a browser
node render.mjs film en               # out/promo-en.mp4 (also: zh)
node render.mjs gif en 9.2 6.2        # out/loop-en.gif from 9.2 s, 6.2 s long
node render.mjs stills en             # out/stills/*-en.webp
node render.mjs frames en 12.5,19     # single frames for spot checks
node render.mjs xhs                   # out/xhs/xhs-1…7.png, Xiaohongshu carousel (Chinese, 3:4)
```

Rendering needs Google Chrome, `ffmpeg` and `cwebp` (`brew install ffmpeg webp`), and a network
connection for the Google Fonts. Copy the results from `out/` into `website/public/` by hand:

| Output | Destination |
|---|---|
| `promo-<lang>.mp4` | `video/promo-<lang>.mp4` |
| `loop-<lang>.gif` | `screenshots/tour.gif` (zh: `screenshots/zh/tour.gif`) |
| `stills/hero, typing, desktop, files, settings, connect` | `screenshots/hero, mirror, desktop, files, settings, waiting.webp` |

- `core.js`: timing helpers, pointer, captions, title cards.
- `ui.js`: the app's windows and the generic Android screens.
- `scenes.js`: scenes 2–6 as one timeline; `film.js` adds the title and end cards.
- `stills.js`: the README compositions.
- `xhs.js`: the Xiaohongshu carousel (not stored in the repo; post the PNGs from `out/xhs/`).

When the app's UI changes, update `ui.js` to match before re-rendering.

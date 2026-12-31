# Presenter guide pictures

Offline renders for the set-up guide of `server/short-link/site/present/` (`img/<name>-light.webp` and `<name>-dark.webp`).
The site ships only the WebP files, never three.js.

- `render.html` is the three.js scene (units: millimetres): a MacBook Pro 14 without a logo (lid open about 110 degrees), a 27-inch
  display, an HDMI plug and cable. The screens are canvas textures drawn in the page, with the tokens' colours. One shot per load:
  `render.html?shot=<name>&save=<file>&bg=FAFAF7` (`bg` is the page colour; `0F1115` also switches to the dark finish).
- `render.mjs` serves this folder, runs system Chrome headless with SwiftShader for each shot, and converts with `cwebp`
  (near-lossless, so the flat page colour stays exact; each file under 118 KB).
- `vendor/` has three.js, `RoomEnvironment` and `RoundedBoxGeometry`.

```
cd scripts/render/presenter-guide
node render.mjs                     # all shots, light and dark (a few minutes)
node render.mjs allow-b lost        # some shots
node render.mjs --no-webp --param=ss=1 browser   # raw PNG in $TMPDIR/greenroom-guide-render, quick look
```

Shots: browser, extend-out, extend-in, allow-a, allow-b, share-a, share-b, go-a, go-b, confirm, lost, live, fix-1..3, fix-win, allow-zoom, keys-mac, keys-win. `render.mjs` prints the
HDMI port position of `lost` (fraction of the frame); if it changes, update `PORT` in `pictures.js`.
Edit colours or text in `render.html`; the light and dark page colours are `--bg` in `present.css`.
Needs Google Chrome and `cwebp` (`brew install webp`).

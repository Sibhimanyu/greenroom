# greenroom.onslate.in (short address: audience questions and the presenter page)

A Catalyst Slate app named `greenroom` in the "greenroom" project (Development). Slate gave it
`https://greenroom.onslate.in`. Static files only (Slate cannot set response headers).

| Path | What |
|---|---|
| `/` (`site/index.html`) | Chooser with the Greenroom logo: "Ask a question" (type the audience code, goes to the AppSail audience page `/<CODE>`) and "I'm presenting" (`/present/`). `/?c=CODE` and `/#CODE` still go straight to the audience page. |
| `/present/` (`site/present/index.html`) | The presenter page (docs/specs/stage-webrtc.md): type the code from Greenroom (the same one the audience uses) and an optional name, wait while the host Allows or Declines (the page polls `/knock` every 2 s; Try again after a decline or 2 minutes of silence; a reload rejoins with the allowed token kept in `sessionStorage`), then PDF upload, live links, HTML decks, the overlay cards. |
| `/present/present.js`, `rules.js`, `unzip.js` | The page; its pure decisions (keys, taps, swipes, link rules, help cards); a tiny unzip (`DecompressionStream('deflate-raw')`, no libraries) for `.zip` decks. Pure parts are tested in `server/questions/test/present.test.js`. |
| `/present/deck/sw.js` | Service Worker scoped to `/present/deck/`: answers an unpacked zip deck from Cache Storage (`gr-deck`). Without service workers the page says "upload a single .html or a PDF". |
| other paths | Slate's own 404 (`site/404.html` is kept as the forwarder but Slate does not serve it; type the code on `/`). |

The page talks to the AppSail app (`https://greenroom-50047860247.development.catalystappsail.in/api/stage`, see
`server/questions/README.md`) only to meet the Mac; slides, uploads, cards and video then go straight to the Mac
over the local Wi-Fi by WebRTC (STUN only, no TURN).

Security notes: a single `.html` deck plays in a sandboxed frame with no `allow-same-origin` (its own opaque origin, no access to the page's
token). A `.zip` deck needs `allow-same-origin` so the service worker can serve its sub-files, so it shares the page's origin: only open decks you trust.
Mirrored sites are on the AppSail origin (a different origin from this page).

Deploy: `catalyst init --project 53069000044891291 --org 60083782173 -ni`, then
`catalyst deploy --only slate:greenroom -ni` from this folder (`source` is `site`). Slate builds for about a minute after the CLI says it
was initiated. Nested paths (`/present/`) are served from `present/index.html`.

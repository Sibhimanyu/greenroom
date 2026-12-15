# greenroom.onslate.in (short address: audience questions and the presenter page)

A Catalyst Slate app named `greenroom` in the "greenroom" project (Development). Slate gave it
`https://greenroom.onslate.in`. Static files only (Slate cannot set response headers).

| Path | What |
|---|---|
| `/` (`site/index.html`) | Chooser with the Greenroom logo: "Ask a question" (type the audience code, goes to `/ask/#<CODE>`) and "I'm presenting" (`/present/`). `/?c=CODE` and `/#CODE` still go straight to the audience page. |
| `/ask/` (`site/ask/`) | The audience page (S15): code boxes with name, QR scanner, waiting screen, ask box, vote. `ask/index.html` is a stable bootstrap that never changes (Slate caches files for a year): it fetches `shell.html` with `no-store` and loads `ask.css`, `qrparse.js`, `page.js` with `?t=<now>`. The address is `/ask/#CODE` (also `?c=CODE`; Slate cannot serve `/ask/CODE`). API calls go to the AppSail origin (the `API` constant in `page.js`) as simple cross-origin requests (text/plain JSON). The scanner accepts `greenroom.onslate.in/ask/#CODE`, `?c=`, and the old AppSail `/<CODE>` links. `404.html` sends a bare `/<CODE>` to `/ask/#CODE`. |
| `/present/` (`site/present/index.html`) | A tiny STABLE bootstrap that must never change (see "Caching" below). It fetches `shell.html` (the markup) and loads `present.css`, `rules.js`, `unzip.js`, `present.js`, each with `?t=<Date.now()>`. The presenter page (docs/specs/stage-webrtc.md): type the code from Greenroom (the same one the audience uses) and an optional name, wait while the host Allows or Declines (the page polls `/knock` every 2 s; Try again after a decline or 2 minutes of silence; a reload rejoins with the allowed token kept in `sessionStorage`), then PDF upload, live links, HTML decks, the overlay cards. |
| `/present/shell.html`, `present.css` | The markup and styles of the presenter page (S13): header with the connection chip, the four steps (Code, Host, Connect, Present), the screens, and the dark stage. Edit these, never `index.html`. |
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

## Caching (why `/present/index.html` is a bootstrap)

Slate serves every file, `index.html` included, with `Cache-Control: public, max-age=31536000` and has no setting to change it, so a
browser keeps a page for a year. An old cached page once ran against a newer knock server and kept re-joining, replacing the presenter
the host had allowed. So `site/present/index.html` is a minimal page that never needs editing: an empty `<div id="app">`, a neutral
background, and an inline script that fetches `shell.html?t=<now>` with `cache: 'no-store'`, injects it, then awaits `present.css`,
`rules.js`, `unzip.js`, `present.js` in that order, each with `?t=<now>`. If a fetch fails it shows "Couldn't load the page. Check
your connection and reload." Put every change in `shell.html`, `present.css` and the scripts. The chooser `site/index.html` only links
to `/present/` and the audience page and uses `site.css`, which the presenter page no longer loads; it was left as it is. The code input keeps the id `pcode`
(the harness waits for it).

## Presenter page states (S13)

Enter code, Asking the host (waiting bar, Cancel, Try again after a decline or 2 minutes), Connecting to the Mac (checklist; one failed
try shows Try again), Connected (steady, then moves on after 0.9 s), Choose what to present, Presenting (stage, or "Presenting from your
tab"), Stopped (the Choose screen with a strip: Start from slide N / Present it again). Stop sends `{"type":"stop"}` on `control`, ends
every capture track, leaves full screen and keeps the WebRTC link (no bye, no new offer); a PDF stays loaded so Start sends `hello` then
`goto` at the same slide. A private deck (the probe says it needs a sign-in, or "Present it from its own tab" is pressed) opens in a
normal new tab and "Share that tab" shares it with `displaySurface: 'browser'`, `selfBrowserSurface: 'exclude'`,
`surfaceSwitching: 'include'`, then streams like a link.

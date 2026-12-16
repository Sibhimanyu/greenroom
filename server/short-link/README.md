# greenroom.onslate.in (short address: audience questions and the presenter page)

A Catalyst Slate app named `greenroom` in the "greenroom" project (Development). Slate gave it
`https://greenroom.onslate.in`. Static files only (Slate cannot set response headers).

| Path | What |
|---|---|
| `/` (`site/index.html`) | A tiny STABLE bootstrap (same pattern as `/present/`, see "Caching"): it fetches `home/shell.html` and loads `home/home.css` with `?t=<now>`. The chooser is one code box (`home/home.js`, which loads `home/rules.js` itself with `?t=` because the bootstrap never changes). Continue asks the server what the code is for (`GET /api/questions/code/:code`): the audience's code goes straight to `/ask/#CODE`; the team's code shows Present and Co-host, and the pick opens `/present/#CODE` or `/cohost/#CODE`. The page it opens takes the code from its own address. A link or QR straight to `/present/#CODE`, `/cohost/#CODE` or `/ask/#CODE` does the same, so there is one path: Present and Co-host check the code with `GET /api/questions/code/:code` (`Rules.codeProblem`, kind must be `team`), then Present knocks at once (name optional) and Co-host asks only for the name; a wrong-kind or ended code shows a short error with "Use a different code" (back to `/`). Ask joins as before and shows its own error with its code boxes. Typing `/present/` with no code still shows the boxes. `/?team=CODE` is the console's team QR. `/?c=CODE` and `/#CODE` are read by `home.js` like a typed code and then taken out of the address, so a saved address never jumps to Ask; a code that is over stays here and says so. Browsers that kept the very first home page (a redirect to the AppSail `/`) come back through `/?home=1`. Edit `home/`, never `index.html`. |
| `/home/` (`site/home/`) | `shell.html` and `home.css` of the chooser, same look as the presenter page. |
| `/ask/` (`site/ask/`) | The audience page (S15): code boxes with name, QR scanner, waiting screen, ask box, vote. `ask/index.html` is a stable bootstrap that never changes (Slate caches files for a year): it fetches `shell.html` with `no-store` and loads `ask.css`, `qrparse.js`, `page.js` with `?t=<now>`. The address is `/ask/#CODE` (also `?c=CODE`; Slate cannot serve `/ask/CODE`). API calls go to the AppSail origin (the `API` constant in `page.js`) as simple cross-origin requests (text/plain JSON). The scanner accepts `greenroom.onslate.in/ask/#CODE`, `?c=`, and the old AppSail `/<CODE>` links. `404.html` sends a bare `/<6 digits>` to `/ask/#<code>`. Live updates: the page opens the SSE stream and re-reads `/public` only when an event carries a view version `v` it does not already hold; with the stream up it polls every 120 s as a safety net (4 s without the stream, 15 s while the room is closed). The server serves `/public` from memory (`server/questions/README.md`, "One instance and the view cache"). Every code is digits only (owner, 2026-12-15): the boxes use `inputmode="numeric"`, `pattern="[0-9 ]*"`, `autocomplete="one-time-code"` and show "483 920". |
| `/present/` (`site/present/index.html`) | A tiny STABLE bootstrap that must never change (see "Caching" below). It fetches `shell.html` (the markup) and loads `present.css`, `rules.js`, `unzip.js`, `present.js`, each with `?t=<Date.now()>`. The presenter page (docs/specs/stage-webrtc.md): type the six-digit code from Greenroom into six numeric boxes (grouped 3 + 3) (the same one the audience uses; a hidden `#pcode` holds the joined value) and an optional name, wait while the host Allows or Declines (the page polls `/knock` every 2 s; Try again after a decline or 2 minutes of silence; a reload rejoins with the allowed token kept in `sessionStorage`), then PDF upload, live links, HTML decks, the overlay cards. |
| `/present/shell.html`, `present.css` | The markup and styles of the presenter page (S13, calm redesign S13.6): every screen is one centered column (max 420 px) like the audience page: the Greenroom mark, a short heading, one quiet line, one lime button. Join (six code boxes, optional name, "Ask to present"), Waiting for the host (pulsing mark, Cancel or Try again), Connecting (mark in a ring, then a lime check), Choose what to present (Upload slides / Present a link cards; the link field opens in place), the own-tab screens, and the neutral black stage. Header is the logo only, plus a small dot once connected. No step timeline, eyebrows or explanations. Edit these, never `index.html`. |
| `/present/present.js`, `rules.js`, `unzip.js` | The page; its pure decisions (keys, taps, swipes, link rules, help cards); a tiny unzip (`DecompressionStream('deflate-raw')`, no libraries) for `.zip` decks. Pure parts are tested in `server/questions/test/present.test.js`. |
| `/present/deck/sw.js` | Service Worker scoped to `/present/deck/`: answers an unpacked zip deck from Cache Storage (`gr-deck`). Without service workers the page says "upload a single .html or a PDF". |
| `/cohost/` (`site/cohost/`) | The co-host page (docs/specs/stage-cohost.md C5): `index.html` is a never-edited bootstrap exactly like `/present/` (fetches `shell.html`, `cohost.css`, `rules.js`, `cohost.js` with `?t=<now>`). First screen: the session code (the same six digits as the audience and presenters; one numeric field, shown "483 920") and a name, then knock, then the console over the `/api/cohost` wire protocol (SSE, polling fallback). Two separate layouts: desktop (>= 900 px: sidebar, program still, layouts and slides, questions, notes, bottom Record bar) and phone (< 900 px: tabs Live / Questions / Sources / Notes, pinned Record bar). Pure rules in `rules.js`, tested in `server/questions/test/cohost-page.test.js`. The program still is re-fetched on every preview nudge (the Mac sends a frame every 0.3 s, the server passes at most one per 250 ms), with at most one preview request in flight; a nudge that arrives meanwhile triggers exactly one more fetch when it finishes. Edit `shell.html`, `cohost.css` and the scripts, never `index.html`. |
| other paths | Slate's own 404 (`site/404.html` is kept as the forwarder but Slate does not serve it; type the code on `/`). |

The page talks to the AppSail app (`https://greenroom.catalystappsail.in/api/stage` (production; development has the same name plus `.development`), see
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
your connection and reload." Put every change in `shell.html`, `present.css` and the scripts. The chooser `site/index.html` used to hold its own markup and a code box; it is now the same kind of bootstrap (fetches `home/shell.html`), so it can change. Browsers that cached the OLD chooser keep it for up to a year: its code box strips 0 and 1 and letters, so a digit code with 0 or 1 is mangled there; it still works through the links, and `/ask/` takes the code itself. `site.css` is no longer loaded by any page. The code input keeps the id `pcode`
(the harness waits for it).

## Presenter page states (S13)

Enter code, Asking the host (waiting bar, Cancel, Try again after a decline or 2 minutes), Connecting to the Mac (checklist; one failed
try shows Try again), Connected (steady, then moves on after 0.9 s), Choose what to present, Presenting (stage, or "Presenting from your
tab"), Stopped (the Choose screen with a strip: Start from slide N / Present it again). Stop sends `{"type":"stop"}` on `control`, ends
every capture track, leaves full screen and keeps the WebRTC link (no bye, no new offer); a PDF stays loaded so Start sends `hello` then
`goto` at the same slide. A private deck (the probe says it needs a sign-in, or "Present it from its own tab" is pressed) opens in a
normal new tab and "Share that tab" shares it with `displaySurface: 'browser'`, `selfBrowserSurface: 'exclude'`,
`surfaceSwitching: 'include'`, then streams like a link.

## Production and development (shared/api.js)

One site serves both servers. `site/shared/api.js` (loaded by each page's own JS with a fresh `?t=`; the bootstraps are untouched) looks a code up on the PRODUCTION AppSail app first (`GET /api/questions/code/:code`); a 404, a server error or no answer goes on to DEVELOPMENT. The server that answers 200 is used for everything else in that page and remembered for the tab (sessionStorage `gr.api.<code>`), so the next page does not look again. An "ended" 404 or a 429 from production stays on production. Tests: `server/questions/test/api-rules.test.js`. The release Mac app uses production, Debug builds development (`QuestionsRules.serviceOrigin`).

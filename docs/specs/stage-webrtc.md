# Stage presenter over the AppSail address + WebRTC (S11)

Update 2026-12-18: the pages are served by the AppSail app itself (production `https://greenroom.catalystappsail.in`, development `https://greenroom-50047860247.development.catalystappsail.in`). `greenroom.onslate.in` is retired: it only redirects to production, keeping path, query and hash. Older text below that names onslate describes how it was first built.

Owner decision 2026-12-15 (option B: build now, alongside the Stage console).
Replaces the Mac-served presenter page (S3/S8) as the main path. The local page stays as a
fallback until this is proven live, then goes.

## What changes for people

- **S11.1** The presenter opens `greenroom.catalystappsail.in`, picks "I'm presenting", and types the
  **presenter code** shown in Greenroom (Stage → Presentation). The audience keeps using the
  audience code there ("Ask a question"). The two codes are different; the audience code can
  never make someone the presenter.
- **S11.2** No certificate warning: the page is on the AppSail address's real certificate. Catalyst
  (AppSail app `greenroom`) only introduces the page and the Mac. Video, slide changes,
  uploads and cards then go **straight over the local Wi-Fi** by WebRTC (encrypted). Same
  network needed, as before. No relay this round.
- **S11.3** Everything the presenter could do stays: PDF upload (drawn sharp by the Mac),
  live links in our frame (Google/Zoho/PowerPoint embeds, other sites), HTML decks, the
  overlay cards, the private-Google help strip, two clicks for share + full screen.
  - HTML decks play from the presenter's own laptop (unpacked in the browser), not the Mac.
  - Sites that refuse to be framed are mirrored by the AppSail app (same S8.4 rules: public
    hosts only, one origin per presenter session, no cookies, size caps), not the Mac.

> **Update, owner 2026-12-17 (S13 guided set-up; whole laptop screen share).** After "Connected" the page walks one step at a time,
> each one big line and a flat picture, moving on by itself (`rules.js` `setupStep` decides): (1) browser check: no `getScreenDetails`
> (Safari, Firefox, or a phone or tablet) shows "Open this in Ulaa or Chrome" and Copy link, which copies `<origin>/present/#CODE`; this check runs BEFORE the knock (code, browser check, knock, allowed, then the steps), so the host never sees a knock from a browser that cannot present; each knock carries `browser` ("Chrome 131 on macOS", 40 chars) and `canPresent: true` (Ulaa, Chrome and Edge work; Brave may change screen values through Shields);
> (2) plug in and extend, one step (the page cannot tell mirrored from unplugged), with the Displays settings hint on macOS or Win+P on
> Windows, done when `screen.isExtended` is true (`screen.onchange` plus a 1 s poll); (3) Allow screens, one button calling
> `getScreenDetails()`, skipped when the `window-management` permission is granted; (4) Share screen: `getDisplayMedia` with `displaySurface: "monitor"`, `selfBrowserSurface`/`surfaceSwitching: "exclude"`; the track's
> `displaySurface` must be `monitor` and the capture must be the laptop's own screen (not the size of the external one), else it says
> "Pick your laptop screen" with Share again; the capture goes to the Mac as before (`hello` stream, `share` `roomScreen`); (5) Go: `requestFullscreen({screen})` on the non-current, external screen; live when the tab is full screen
> and `currentScreen.isInternal` is false. Two screens of one size cannot be told apart, so it asks once "Is the slide on the audience screen?"
> (No tries the other screen). The laptop never shows a preview of the share (it would be an endless mirror), only controls. If the tab
> hides or leaves full screen while live the page sends `{"type":"room","state":"lost"}` on `control` (`ok` when back) and shows the Go step again
> ("Put Greenroom on the audience screen", with the neutral line "Greenroom left the audience screen."; we cannot know why it left, so nothing is said about slides or Esc); the Mac's Stage console says "The audience screen lost the slides"
> (`PresenterCardRules.roomStatus`). The hall-of-mirrors probe is gone. Localhost only: `/present/#demo-setup` walks the real steps with
> no network and nothing sent (`?step=<name>` shows one screen).
>
> **Linux (2026-12-18, not yet confirmed on a real Ubuntu machine).** Chrome only knows built-in panels on Mac, Windows and ChromeOS, so on Linux
> every screen says `isInternal` false. `isInternal` counts only when some screen says true (`Rules.internalKnown`); otherwise the screen the tab sat on
> before Go is taken as the laptop (`Rules.resolveInternal`), and with no such screen it stays unknown (never "the audience screen"). A capture the size of
> all screens together is refused ("That is both screens", `Rules.capturedWholeDesktop`). On Linux the page shows no arrows at Chrome's picker (Wayland
> uses the system picker) and the extend hint says Join Displays (or Extend).

> **Update, owner 2026-12-16: the room screen is the only way to present.** The presenter page no longer offers a choice. After
> "Connected" it shows one "Ready to present" screen with one button, "Present on the audience screen" (the laptop screen is captured with
> `getDisplayMedia` from that click, played full bleed on the room display and streamed to the Mac; after Stop the same screen says
> "Present it again"; a phone or tablet is told presenting needs a laptop browser). Gone from the page: PDF/HTML/zip upload, live links in
> a frame (with the `/link` look and mirror), "Present it from its own tab", "Share your screen" and the start gate. S11.3 above and the
> sections below that describe them (the choose screen, links, decks, the private-Google strip) are history, not current behaviour. The
> connection check (S17), steady video (S15), stills (S16), stats, the cards and the host's slide are unchanged. The page now sends only
> `share` kinds `roomScreen` and `none`. See `server/short-link/README.md` ("Presenter page states").

## Contract (both sides build to this)

### Codes and sessions (AppSail, `/api/stage`)
- `POST /api/stage/session` with `X-Host-Key` of a questions session and body
  `{"code": "<audience code>"}` → `{"presenterCode": "483920"}`. Calling it again rotates the
  presenter code (old one dies, a live presenter is told `bye`). Same code as the audience and co-hosts: six digits, no letters (owner, 2026-12-15).
  Expires with the questions session.
- `POST /api/stage/join` `{"presenterCode"}` → `{"presenterToken"}` (random, 32 bytes).
  One presenter at a time: a new join ends the old one (`bye` to the old presenter, `joined`
  to the host).
- Signals: `POST /api/stage/<presenterCode>/signal` body `{"to":"host"|"presenter","type":
  "offer"|"answer"|"ice"|"bye"|"joined","data":{...}}`. Auth: host sends `X-Host-Key`
  (questions host key), presenter sends `X-Presenter-Token`.
- Delivery: `GET /api/stage/<presenterCode>/stream?role=host|presenter` (SSE, same auth
  headers; for the browser use `?t=<presenterToken>` since EventSource can't set headers),
  event `signal` with the JSON above; plus `GET .../signals?role=...&after=<seq>` polling
  fallback. In memory only (signals are short-lived), capped per session.
- Rate limits like the questions API (per IP: joins ≤ 10/min, signals ≤ 600/min).

### WebRTC
- The **presenter page offers**; the Mac answers. Trickle ICE both ways through signals.
- ICE servers: `stun:stun.l.google.com:19302` (and `stun:stun1.l.google.com:19302`). No TURN.
- Video (link/HTML-deck path only): one video track from `getDisplayMedia`,
  `contentHint = "text"` (see S11.25), max 1080p30, `maxBitrate` 6 Mbps. PDF path sends no video.
- **S11.25** (owner 2026-12-15: sharp text) The presenter's picture keeps its resolution. The page asks
  `getDisplayMedia` for 1920x1080 as the ideal (max 1920x1080), sets `contentHint = "text"` on every capture
  path (this tab, own tab, whole screen) and `degradationPreference = "maintain-resolution"` (a thin link
  drops frames, not pixels); `maxBitrate` stays 6 Mbps; it scales down only above 1080p. The Mac never scales the
  decoded frame. Diagnostics: the page sends `{"type":"stats","w","h","fps","limit","limits","target","kbps",
  "encoder","scale"}` on `control` every 5 s from outbound-rtp (unknown types are ignored); the Mac logs one
  `Presenter video:` line every 5 s (size, fps, kbps, loss, jitter, codec, decoder, ICE path and network type, rtt,
  available bitrate, what the page sent and why it was limited) and the size reaching the feed once per size. The
  Stage console's Presenter card shows "1920x1080 · 30 fps · 4.2 Mbps" while streaming, refreshed every 1.5 s
  while the console is visible, with an amber line when limited by their internet or computer, or fps < 10 or
  height < 720 ("Picture may look soft").
- Data channel `control` (ordered, reliable), JSON text messages, same vocabulary as the old
  WebSocket: presenter→Mac `{"type":"hello","mode":"pdf"|"stream"}`, `{"type":"goto","slide":n}`;
  Mac→presenter `{"type":"deck","count":N}`, `{"type":"overlay",...}` (same as today's
  overlay messages), `{"type":"error","message":"..."}`.
- Data channel `upload` (ordered, reliable, binary): presenter sends a JSON text header
  `{"type":"file","name","size","mime"}`, then binary chunks ≤ 16 KB, then text `{"type":"end"}`.
  Mac answers on `control` `{"type":"loaded","count":N}` or `error`. 200 MB cap, one at a time.
- Data channel `slides` (ordered, reliable): presenter sends text `{"type":"slide","n":k,"w":px}`;
  Mac answers text `{"type":"png","n":k,"size":bytes}` then binary chunks ≤ 16 KB.

## Not in this round
TURN/relay for different networks; presenter sound; removing the local page (after a live test).

## Built: Mac side (2026-12-15, branch sibhimanyu/stage-rtc-mac)

- Package `stasel/WebRTC` 159.0.0 (libwebrtc M159, macOS arm64 + x86_64); about +28 MB in the app. Embedded and signed by Xcode;
  `XCODE_EMBEDS` in `project.yml` lists it. No new entitlement was needed (the app is not sandboxed; the local network
  prompt already exists for the phone camera).
- `PresenterRTC` (signalling, code, SSE with polling fallback), `PresenterPeer` (peer connection and the three data channels),
  `PresenterVideoRenderer` (track to `PresentationFeed.offerFrame`), `StageRTCRules` (pure, `StageRTCRulesTests`). Panel:
  presenter code first, the local QR and link under "Same-Wi-Fi fallback link". See codemap/stage.md.
- Deviations and choices the contract left open:
  - The polling answer's shape was not in the contract; `StageSignalRules.decodePoll` accepts an array or an object holding
    `signals`/`events`/`items`/`messages`, each item a signal or `{seq, signal}`. A signal without `to` is taken as for the host.
  - A presenter code is only believed when it is exactly 6 digits (owner, 2026-12-15; it used to be 4 to 12 letters or digits). The page accepts it typed with or without spaces or dashes and shows it "483 920".
  - The Mac does not send `bye` or anything unasked to the presenter; on ICE failure it closes its side and waits for the page
    to join again. `joined` always starts a fresh connection; an `offer` on a live connection is a renegotiation (the page
    adds its video track when the presenter switches to a link).
  - `upload` takes PDFs only on this path (HTML decks play in the presenter's browser). Slide requests are answered in order
    on `slides`; an unknown slide gets an `error` on `control`.
  - No codec preference is set: H.264 arrives as a hardware-decoded pixel buffer, VP8/VP9 as I420 converted with vImage.
- Not verified: nothing was run against the live service (it was not deployed when this was built), no real browser,
  no Local Network permission behaviour, and whether the Zoom SDK's own copy of libwebrtc symbols clashes at launch.
## Built: Catalyst side (2026-12-15, branch sibhimanyu/stage-rtc-web)

Deployed to the Development environment: AppSail `greenroom` (`/api/stage`, `/m/`) and Slate `greenroom` (`https://greenroom.onslate.in/` chooser,
`/present/` presenter page). Endpoint table and limits: `server/questions/README.md`. Page: `server/short-link/README.md`.
Verified: unit tests, curl smoke tests, and a headless-Chrome run on the live deployment with a second Chrome page playing the Mac (join, offer/answer,
ICE, all three data channels, 50 KB upload in 16 KB chunks, slide pictures, overlay card, arrow keys, automatic rejoin after the Mac's peer closed, Stop presenting).
Not verified: a real Mac, `getDisplayMedia` video (needs a visible tab share), HTML decks in a browser, Safari/Firefox, the mirror on Safari.

### What the Mac side must know (payloads the contract left open)
- **Signals the page sends** (all `to: "host"`): `offer` data `{type:"offer", sdp}`; `ice` data is an `RTCIceCandidateInit` (`{candidate, sdpMid, sdpMLineIndex, usernameFragment}`),
  no end-of-candidates marker; `bye` `{}`. Expects: `answer` data `{type:"answer", sdp}`; `ice` with the same candidate shape; `bye` (no reason = the Mac ended it).
- **Server signals**: `joined` `{}` to the host on every join; `bye` `{reason: "replaced"|"rotated"|"removed"}` to a presenter whose token or code was replaced, or whom the host removed (`removed`: page says "The host removed you from presenting.", no auto-rejoin). Stream events carry `id: <seq>`.
- **Order of data channels**: the page creates `control`, `upload`, `slides` before the offer. The offer also has one send-only video m-line with no track (H.264 preferred); the
  track is attached with `replaceTrack` only at "Start presenting", so the Mac sees a video track in every session but frames only in stream mode.
- **Messages the page sends on `control`**: `{"type":"hello","mode":"pdf"}` before an upload and again after every reconnect in pdf mode; `{"type":"hello","mode":"stream"}` at "Start presenting"
  (and again after a reconnect while presenting); `{"type":"goto","slide":n}`; `{"type":"share","kind":"greenroomTab"|"otherTab"|"screen"|"pdf"|"none"}` right after every `hello` and `stop` (so again after a reconnect), saying how the page shares (stage-mode.md S9.9 uses it to decide who draws the cards; the Mac treats a missing or unknown kind as `unknown`, drawing cards itself and never asking the page to). **Mac to page**: `deck {count}`, `loaded {count}` (the answer to an upload), `overlay`, `error {message}`.
  The page treats `loaded` and `deck` alike (shows slide 0 first time, keeps the current slide otherwise).
- **After a reconnect** (pdf mode) the page sends `hello` + `goto <current>`, waits 4 s for a `deck`, then asks for a slide at a width one pixel below the usual; if the Mac cannot draw it the page
  re-sends the PDF it still holds. A Mac that keeps the deck across reconnects therefore sees no second upload.
- **Presenter state, one answer (`PresenterStateRules.state(link:feed:everShown:)`).** `joined` never reads as "disconnected": the Mac holds the video and keeps the state (a stop stays "stopped"; a lost picture or old card becomes the "Waiting for the presenter" card). Connected, not sharing: console card "Presenter connected · choosing what to present" (live, Remove shown), chip "Connected", room card "Waiting for the presenter" with "It comes back when they start again." Connected after Stop: "Presenter stopped" / "The presentation has stopped". A brief connected to connecting drop: "Reconnecting…". "Disconnected" only when the link is gone (bye, failed connection, Remove) after something was shown. The console card, chip, panel line and room card all read this one function.
- **Stop presenting** sends `bye` to the host and rejoins (fresh token, `joined`, new offer), so both sides start clean. Closing the tab sends `bye` too.
- Slide pictures: the page keeps one `slide` request in flight; the Mac answers `{"type":"png","n","size"}` then binary chunks summing to `size`; `{"type":"error","message"}` fails that request.
- Quality caps (stream mode): `contentHint = "detail"`, `maxBitrate 6 Mbps`, `maxFramerate 30`, `scaleResolutionDownBy = max(1, w/1920, h/1080)` re-applied every 2 s.

A session that ends takes its presenter with it (owner, 2026-12-16: Home said "Disconnected" over the last session's picture): the picture, the still, the PDF and the status card are dropped and the state is "nobody yet" (`PresentationFeed.presenterCleared`), also when a new pair of codes begins. "Disconnected", with its card, is only for a presenter lost DURING a session: they left, were removed, the connection failed, or the service lost the code. The chip and the picture can then never disagree.

### Deviations from the contract (and why)
- **Presenter codes live in memory**, not in the Data Store (no new table): a restart of the AppSail app drops them. The Mac must call `POST /api/stage/session` again when a stream/signal answers 404.
- **Browsers send the presenter token as `?t=`** on `signal`, `signals` and `link` too (header `X-Presenter-Token` still works): AppSail's gateway answers `OPTIONS` itself without CORS headers, so any custom header
  from the Slate page fails the preflight. The page's POSTs are `text/plain` for the same reason.
- **Mirror entry is `/m/__enter`**, not `/m/enter` (a mirrored site may have an `/enter` page). `POST /api/stage/link` answers with `src` as a path (`/m/__enter?k=..&to=..`) on the AppSail origin; the page prefixes the AppSail address.
- **The mirror key is random per mirrored origin** (one per presenter session, replaced by the next mirror, dropped on a new join, rotation or expiry), not derived from the token.
- **AppSail adds `X-Frame-Options: DENY` to every answer**; mirror answers carry `Content-Security-Policy: frame-ancestors https://greenroom.onslate.in`, which browsers prefer. Checked in Chrome. The mirror cookie is third-party (Slate page framing an AppSail origin), so
  browsers that block third-party cookies (Safari) cannot use the mirror.
- **Link probe port-range**: any port is allowed on public hosts (as on the Mac); IPv6-mapped, 6to4 and NAT64 addresses are checked for the IPv4 inside.
- **Signals the host may send** `to` only `presenter`, the presenter only `host`; all five `type`s are accepted from either side. Limits added beyond the contract: `session` calls 20/min per IP, link checks 20/min, polls count as signals, SSE caps (see README).
- A single `.html` deck plays in a frame without `allow-same-origin` (opaque origin); a `.zip` deck needs it (service worker) and shares the page's origin.
- The old Mac page is untouched and still the fallback.


## Joined up and proven (2026-12-15, branch sibhimanyu/stage-rtc-join)
- The Mac now matches the Catalyst payloads: polling answer `{signals:[{seq,to,type,data}], last}` only (no guesses), ICE as
  `RTCIceCandidateInit` with `usernameFragment` and no end marker, slide errors on `slides`, the page's send-only video line
  answered receive-only and attached from the first offer, the uploaded PDF kept across reconnects, and a 404 on signal sends
  asks `POST /api/stage/session` again.
- `scripts/rtc-harness` (see its README) drives the real page in headless Chrome against the real service: 26 checks pass.
  Still unverified: real `getDisplayMedia` (a fake canvas stream was used), Safari/Firefox, a real Wi-Fi.

## S12 One code per Mac, presenters knock (owner, 2026-12-15, choice A)

The presenter code and the questions code become **one code**, and it **stays the same for this Mac** across
Stage visits. Because that code is public (it is on the join card), joining as presenter no longer lets anyone
in: the presenter **knocks** and the Mac answers **Allow** or **Decline**.

### People
- S12.1 Greenroom shows one code in both Stage pop-outs (Presenter and Questions), the join card and the console.
  It is the same every time Stage is entered on this Mac. "New code" (with a confirm: "The old code stops working
  for the presenter and the audience") makes a fresh one; it lives in the Presenter pop-out.
- S12.2 Audience: unchanged address and code. While the Mac is not in Stage the room is closed: the page says
  "Not taking questions right now. This page opens again when the session starts." and keeps checking (every 15 s,
  no stream) so it opens by itself. Each Stage visit starts with an **empty list**: questions from earlier visits are
  never shown, voted on or counted.
- S12.3 Presenter: greenroom.catalystappsail.in → I'm presenting → the same code, plus an optional "Your name" field. The
  page shows "Waiting for the host to let you in…" until the Mac answers. Allow → the existing flow. Decline →
  "The host didn't let you in." with Try again. No answer within 2 minutes → "No answer from the host. Try again."
- S12.4 Mac: a knock shows "<name or browser> wants to present" with **Allow** and **Decline** in the Presenter
  pop-out and in the Stage console's top bar; the Presenter dock button shows "Knocking" lit amber
  (`Brand.net` glyph, `Brand.netText` small text) while one waits. Allowing a second presenter replaces the first
  (it hears `bye` `replaced`). Up to 5 knocks wait at once; the oldest shows first.
- S12.5 An allowed presenter stays allowed for the visit: reloading the page (token kept in `sessionStorage`)
  rejoins without knocking while the token is valid. Leaving Stage, New code, or the server restarting ends that.

### Contract: questions (`/api/questions`)
- S12.6 The code and its `hostKey` are now the Mac's **room**: kept by the Mac (Keychain, `SecretStore`), reused
  every visit. `POST /session` is unchanged (makes a new room). Room TTL: `expires_at = now + 90 days`, extended on
  every open.
- S12.7 New `POST /session/:code/open` (X-Host-Key) → `{open: true, openedAt}`: sets `is_open = true`,
  `opened_ms = now`, extends `expires_at`. Idempotent within a visit only by calling it again (a second open starts a
  new empty visit). 403 bad key, 404 unknown or expired code (the Mac then makes a new room and stores it).
- S12.8 Visit filter: every question read, count and vote uses only questions with `created_ms >= opened_ms`
  (`listQuestions`, `listFeatured`, `countSessionQuestions`, the public list; a vote on an older question → 404).
  New Data Store column `QSession.opened_ms` (bigint, default 0). Rows without it behave as opened at 0.
- S12.9 `POST /session/:code/close` is unchanged; the Mac calls it when it leaves Stage or quits (not delete).

### Contract: stage (`/api/stage`)
- S12.10 `POST /api/stage/session` (X-Host-Key) `{code}` → `{presenterCode: code}`: the presenter code IS the
  questions code. Calling it again resets the stage state for that code (drops the presenter with `bye` `rotated`,
  clears knocks) as before.
- S12.11 `POST /api/stage/join` `{presenterCode, name, browser?, canPresent?}` → `{knockId, presenterToken}` with the token **pending**.
  It never drops an allowed presenter. Pushes `{to: host, type: "knock", data: {id, label, browser, canPresent}}`, where `label` is the
  cleaned name (≤ 40 chars).
- S12.11a The presenter's name is **required** (owner, 2026-12-20). A `join` of kind presenter (the default) whose name is empty after cleaning
  (missing, blank, control characters only) is `400 {error: "name_required"}` and makes no knock. A resume with the allowed token and a
  `kind: "hop"` join need none; an invited presenter (S12 invite path, `admitInvited`) uses the account's name. The page never sends an empty
  name: on Ask to present (code form) and Start (start screen) an empty name stays on the page, focuses the field and says "Enter your name
  so the host knows who is knocking." under it (`aria-invalid`, `aria-describedby`); the same words show if the server answers `name_required`.
  The field says "Your name", never "optional". `Rules.nameProblem` is the one check.
  At most 5 pending per code (the 6th: 429 "The host already has people waiting. Try again in a minute.").
  Pending knocks expire after 2 minutes (the host gets `{type: "knock-gone", data: {id}}`).
- S12.12 `GET /api/stage/<code>/knock?t=<token>` → `{state: "pending"|"allowed"|"declined"|"expired"}`. The pending
  page polls it every 2 s (rate-limited as `signal`). Nothing else accepts a pending token: its signals, streams and
  `link` calls → 403.
- S12.13 `POST /api/stage/<code>/admit` (X-Host-Key) `{id, allow: true|false}` → `{ok: true}`. Allow: the knock's
  token becomes THE presenter token (an existing presenter hears `bye` `replaced`), the mailbox is cleared, the host
  gets `joined` as before, every other pending knock stays pending. Decline: the knock's state becomes `declined`.
  Unknown or expired id → 404. The Mac's `knock` / `knock-gone` arrive on the host stream and the polling answer
  like any signal; `SIGNAL_TYPES` gains `knock` and `knock-gone` (server-made only; a client may not send them).
- S12.15 `POST /api/stage/<code>/kick` (X-Host-Key) → `{ok: true, removed: bool}`. A connected presenter hears `bye` `removed`, its token is cleared
  (its allowed knock reads `expired`, its signals/streams 403, a `join` with it knocks again), the mailbox is cleared. No presenter: `removed: false`.
- S12.14 A rejoin with a still-valid allowed token: `POST /api/stage/join` `{presenterCode, presenterToken}` →
  `{presenterToken}` (same token, no knock, host gets `joined`), so a reload resumes.

### Built: Catalyst side (S12)
- Followed the contract as written (paths, fields, signal types, status codes). Choices inside it:
  - `GET .../knock` with an unknown token is 403; a stage room that no longer exists is 404 (the page reads both as "No answer").
  - An allowed knock reads `expired` once a later presenter replaced it. Answered and expired knocks stay readable for 10 minutes.
  - Expired knocks are marked on any call for that code and by a 15 s sweep, so `knock-gone` can arrive up to 15 s late when nobody calls.
  - Declining sends no `knock-gone` (the Mac made the choice). Allow keeps still-pending `knock` signals in the host mailbox and clears the rest.
  - Added: `POST /api/questions/session/:code/close` now also ends the stage room for that code (the presenter hears `bye` `closed`, all knocks and tokens die), so "leaving Stage ends the allowed presenter" holds even if the Mac does not call `/api/stage/session` first. The Mac still calls `/api/stage/session` on entering Stage.
  - `GET /public` on a closed room returns `{open: false, questions: []}` (the audience page then shows the closed notice and checks every 15 s). The host list still returns this visit's questions after close.
  - Presenter page: a reload checks `GET /knock` with the stored token first, so an invalid token never makes a surprise knock; on a mid-session reconnect that would need a knock, the page ends with "The host needs to let you in again."

### Built: Mac side (S12)
- `QuestionsService`: the room (code + host key) is in the Keychain via `SecretStore` (`stageRoomCode`, `stageRoomHostKey`). Entering Stage opens it with `POST /session/:code/open`; 403/404 (or no stored room) makes one with `POST /session`, stores it, then opens it. Leaving Stage or quitting only closes it. "New code" (`newCode()`) makes and stores a new room, closes the old, opens the new. "Start fresh" calls `open` again and empties the list at once on success. A room that answers 403/404 while running is replaced the same way.
- `PresenterRTC`: reads `presenterCode` as before (it equals the questions code); a changed questions code restarts the run, so New code re-creates the stage session. Host signals `knock {id,label}` and `knock-gone {id}` fill `knocks` (oldest first, max 5, no repeats); `allow(id)` / `decline(id)` POST `/api/stage/<code>/admit` `{id, allow}` with `X-Host-Key`; the knock leaves the list on 2xx or 404. Knocks are cleared on stop, New code, and a re-created stage session.
- UI: Presenter pop-out (one code, knock rows, "New code…" confirmed by an NSAlert from `CoordinatorController.confirmRenewStageCode`), dock button "Knocking" with the amber dot, Questions pop-out ("Start fresh"), Stage console top bar (oldest knock, Allow / Decline). Words and decisions are in `StageKnockRules` and `QuestionsRules`; tests in `StageRTCRulesTests`, `QuestionsRulesTests`, `PresentationRulesTests`, `StageConsoleRulesTests`.
- `scripts/rtc-harness` auto-allows each knock (`HARNESS_KNOCK=decline` refuses); not run, the server is not deployed.
- Contract questions: (1) does `GET /session/:code/questions` on a closed room answer 404? The Mac only reads after a successful open, and treats a later 403/404 as "room lost" and makes a new room, so a 404 on a merely closed room would cost the code. (2) Does a 404 from `admit` mean the knock is gone (the Mac removes it from the list)? (3) A host that re-creates the stage session (`POST /api/stage/session`) must see pending knocks dropped; the Mac clears its own list at once either way.
- Answers (Neel, after the merge): (1) no, a closed room still answers 200 on the host list (only an expired or unknown code is 404), so the Mac keeps its code; (2) yes, a 404 from `admit` means the knock is gone; (3) yes, re-creating the stage session drops pending knocks on the server too.
- Known gap (harness, 2026-12-15): if ANOTHER client re-creates the stage room under the same code while the Mac stays
  running (two Greenroom copies on one Mac sharing the Keychain room), the knock and allow go through but the WebRTC
  link does not come back ("Couldn't connect to the presenter's browser"). The server now carries signal numbers on
  across a re-made room (`lastSeqByCode`). A relaunch, New code, or a server restart all recover. 25/26 harness checks.

## S15 Steady video over the data link (owner, 2026-12-15)

Owner: "steady-quality video". The media track adapts (it drops resolution when the link wobbles), so text goes soft. The
presenter's picture now travels the way the phone camera's does: encoded on the page as fixed-bitrate H.264 with WebCodecs,
sent in order on a data channel, decoded on the Mac with VideoToolbox. The media track stays as the fallback. One road at a time.

### Contract
- A fourth data channel `video` (ordered, reliable) is created by the page with the other three. When the Mac adopts `control` it
  says `{"type":"caps","videoData":true}`; a page that never hears it (an older Mac) uses the track.
- The page uses the data path when `VideoEncoder` and `VideoFrame` exist AND frames can be had: `MediaStreamTrackProcessor`
  (Chrome, Edge), else a hidden `<video>` drawn through `new VideoFrame(video)` on `requestVideoFrameCallback` (Safari, Firefox).
  Otherwise, or when the encoder config is refused, no picture arrives within 4 s, an encode or send throws, or the Mac says
  `{"type":"unusable"}` on `video`, this page load uses the track (`dataVideoOK` stays false until it reloads).
- The page tells the Mac which road with `control` `{"type":"video","path":"data"|"track"}` (`data` also carries codec and size).
- `video` text, page to Mac: `{"type":"config","codec","width","height","description":<base64 avcC>}` (same shape as the phone's),
  sent before every key frame (the Mac keeps its decoder when it is unchanged). Mac to page: `{"type":"keyframe"}`, `{"type":"unusable"}`.
- `video` binary: every message is a 20-byte header then payload, at most 16 KB in all. Header, big-endian: seq u32, flags u8
  (bit 0 key), reserved u8, chunk index u16, timestamp u64 (microseconds), total frame length u32. Each chunk of a frame repeats the
  header with its own index. `rules.js` `videoPack/videoUnpack/videoChunks`, Swift `PresenterVideoWire`.

### Encoding choices
- H.264 High (`avc1.640028`, then Baseline `42E028`; 720p and under level 3.1), `latencyMode: "realtime"`, `avc.format: "avc"`,
  hardware first. Size: the capture size inside 1920x1080, never up, even numbers (the capture is already asked for at most
  1080p30). 30 fps at most.
- Bitrate 5 Mbps at 1920x1080 (screen content is easy; the link, not the codec, is the limit), in proportion to the pixels
  below that, never under 1.5 Mbps for a "full" step and 1 Mbps on any step. Key frame every 2 s and whenever the Mac asks.
- Backpressure: a delta frame is skipped BEFORE encoding while `bufferedAmount` is over 256 KB (about 0.4 s at 5 Mbps); key
  frames never are. Backed up for 2 s means one step down the ladder, 15 s calm means one step up
  (`Rules.stepDecision`). Ladder: 30 fps, 20, 15 (bitrate full) then bitrate 70%, 50%, 35% at 15 fps, and only then size
  0.75 and 0.5. Frames drop before bitrate, bitrate before pixels.

### Mac
- `PresenterPeer` adopts `video`; `PresenterVideoAssembler` (pure, `PresenterVideoRules.swift`) rebuilds frames. A missing,
  out-of-order or early-ended frame, or a skipped number, drops the frame and everything after it until a key frame, and asks
  the page for one (at most once a second). Decoder: `WifiCamDecoder(label: "Presenter video", steady: true)`, the same
  VideoToolbox decoder the phone camera uses (`steady` skips the phone's lateness and backlog gate, a late picture is still the
  right picture on an ordered link; three decode failures in a row call `onUnusable`). Pictures go to
  `PresentationFeed.offerFrame` like the track's, so `videoHeld` and the status card behave the same.
- Console and log: the Presenter line reads "1920x1080 · 30 fps · 5.0 Mbps · steady" (data) or "... · adaptive" (track), from
  the frames the decoder handed over (`PresenterDataStats`) or inbound-rtp. The session log's "Presenter video:" line ends with
  "data link (steady)" or "media track (adaptive)", and a "path is ..." line is written when the road changes.

### Tests and what is not proven
- `npm test` in `server/questions` (`present.test.js`: header, chunking, size, bitrate, ladder, step decisions, browsers);
  `Tests/PresenterVideoRulesTests.swift` (header both ways, reassembly, lost and out-of-order chunks, gaps, stats, words).
- Not run against a real browser or a real link: the encoder, the Safari/Firefox `<video>` source and the decoder end to end.

## S16 Sharp when still (owner, 2026-12-15)

Owner: video is steady but never as crisp as a slide. When the shared picture stops moving, the Mac gets one full-resolution
still of it and shows that until motion resumes. Works on both roads (data link and media track).

### Contract
- A fifth data channel `still` (ordered, reliable), created by the page with the others. New `caps` keys, said once when
  `control` opens: `"still":true` (the Mac takes stills) and `"check":true` (S17). A page that never hears `still` sends none.
- Page to Mac on `still`: text `{"type":"still","seq","w","h","bytes","mime"}`, then binary chunks of at most 16 KB adding up to
  `bytes`. A new header drops a half-received picture. Page to Mac, same channel: text `{"type":"motion"}` (see S19). The old Mac
to page `stillDropped` is gone; a page that still hears it ignores it.
- Format: PNG (lossless) at the capture size inside 1920x1080, never up. Over 3 MB it goes as JPEG at q 0.95. WebP lossless was
  not used: browsers do not promise lossless from `toBlob`, and a PNG of screen content is small.
- Change detection (page): every 100 ms a 256x144 canvas copy of the frame is reduced to a 64x36 grey signature (4x4 block
  averages). Changed = mean absolute difference per cell >= 1.5 (of 255), or more than 3 cells differing by more than 24 (a mouse
  cursor is under one cell, a typed line is more than three). After 500 ms unchanged, ONE still is captured. Never the same
  picture twice, never two stills within 3 s, a still being sent when the picture changes again is abandoned. The data path
  samples the frames it already has (`dvFrame`); the track path watches the track through a hidden `<video>`. The video keeps
  running while a still is sent. `rules.js` `STILL`, `stillSignature`, `sigChanged`, `stillStep`, `stillFormat`, `stillSize`.
- On the Mac (`PresentationFeed.offerStill`): the still is decoded and shown at once over the latest video frame (not while a card
  or a Mac slide is up). The Mac does NOT compare video with the still (owner, 2026-12-15, S19: that comparison saw H.264 noise as
  motion and looped). While it shows, video frames are only kept underneath. It goes on `{"type":"motion"}` from the page
  (`PresentationFeed.stillMotion`), a new still, a new video path or picture size, Stop, a lost presenter, a new `hello`, a new
  slide or a reset. Cards (`CardOwnerRules`), the status cards and the host's own slide sit on top exactly as for video: the still
  is the presenter-video picture, `pictureKind` does not change.
- Console: the Presenter line adds " · sharp still" while one shows (`StageConsoleRules.presenterSubtitle`); the log has
  "Presenter video: sharp still 1920x1080 PNG 212 KB".

## S19 Stream fixes after a live test (owner, 2026-12-15)

Owner: "the stream is not working, the latency of the connection init seems high, and quality as well." Evidence: the session log.

- **One judge of change, the page.** The log showed a 662 KB still every 3 s for a static screen: the Mac compared decoded video
  with the lossless still, saw compression noise as motion, dropped the still and told the page, which re-sent after its 3 s gap.
  Now only the page decides: `Rules.stillStep` returns `capture`, `none` or `motion`. It sends `{"type":"motion"}` when the raw
  picture changes while a still is up (or on its way); `Rules.stillSent` records the last still that was fully sent
  (`sentSig`); a quiet picture identical to it is never sent again (after motion and back, the video stays until it differs).
  The Mac keeps the still until `motion`. The Mac-side signature (`StillSignature`) is removed.
- **Capture size.** The second session captured 640x413: the browser handed over a small window (the still, taken from the same
  frame, was 640x413; the encoder rounds to 412). No ladder step carries over (`d.step` is per capture, starts at
  `startStep`). One real cause fixed: `fpsChanged` called `applyConstraints({frameRate})`, which replaces the whole constraint
  set and drops the 1920x1080 asks; it now re-asks with `Rules.captureVideo`. `stats` carries `capture` (track settings width,
  height, frameRate, displaySurface, the frame size seen, the encoder's configured size, latency and bitrate mode) and `small`
  (`Rules.captureSmall`: under 1280x720 of pixels). The Mac logs it ("capture 640x413@30 window, encoder set to 640x412
  quality/variable, small window"). A small capture shows `Rules.SMALL_CAPTURE_LINE` ("Your shared window is small, so the room
  sees it small. Make it bigger, or share the tab or whole screen.") on the page (`#liveSmall`) and as the amber line on the
  console Presenter card (`StageConsoleRules.smallCaptureLine`, same words).
- **Text quality.** `Rules.encoderConfigs`: `latencyMode: "quality"` with `bitrateMode: "variable"` at the ladder's target
  (5 Mbps at 1080p30, 8 at 60), hardware first, then software, `"realtime"` as the last resort. Why: a realtime encoder spends
  almost nothing on a still picture (0.4-0.8 Mbps of 5), so text between key frames is soft; "quality" lets it spend the target on
  sharpness, "variable" lets a scroll take more and a still less. A slide deck can afford tens of ms more. Per-frame
  quantizer mode is not used: browsers offer it for software H.264 only (1080p text on the presenter's CPU). Key frames every
  2 s stay. Static pages are covered by stills; scrolling relies on this.
- **First start.** The page records ms since the code was entered for: knock sent, allowed, ICE connected (and the pair type),
  channels open, share picked, hello, first frame, encoder ready, first encoded; once per share it sends
  `{"type":"timing","ms":{...},"pair":"host/host","path":"data"}` and the Mac logs it as one line ("Presenter timing (page, from
  the code): ..."); the Mac also logs "Presenter timing (Mac): join to first picture X s, hello to first picture Y s"
  (`FirstPictureClock`). Waits removed: (1) the frame that triggers the encoder set-up is kept and encoded as a key frame at once
  (it was thrown away, and a still window sends no frame for seconds: the log showed the first picture 3 s after the config);
  (2) the newest frame is kept (a clone) and the 250 ms housekeeping encodes it as a key frame whenever a key is asked for or
  due and no frame came for 250 ms, so a key frame request on a still screen is answered at once; (3) the 4 s "no picture"
  fallback only fires before the first config, as before, and does not gate frames. The connection check already stops when a share
  starts. Signalling: the Mac's host stream is closed by the other end about once a minute (log: "stream closed" every ~63 s, then a
  15 s polling spell, "listening" again ~17 s later). A stream open at least 5 s and then closed is reopened after 0.2 s with
  `after=<seq>` and no polling (`StageSignalRules.isHealthyClose`); a stream that dies at once still polls. The service's SSE
  keep-alive comment (`: keep-alive` every 20 s, `sseHeartbeatMs`) was already in `stage.js`; a test now pins it.
- **Stats.** The first data-path interval never reports a rate from under a second of frames, and the rate is capped at 60
  (`PresenterDataStats.take`): the log said "got 640x412@135".
- Tests: `npm test` (still step, no loop over a minute, encoder configs, small capture, timing message, heartbeat);
  `StillRulesTests`, `PresenterVideoRulesTests` (fps, timing line, first-picture clock, capture words, small note),
  `StageRTCRulesTests` (healthy close). Not proven live: that "quality" latency does not slow a first picture on the
  presenter's Chrome, that the re-asked constraints keep a small window from shrinking again, the reopened stream on the real service.

## S17 The connection check (owner, 2026-12-15)

Before sharing, on "Choose what to present" and once connected, the page checks the link for about 5 s. It never blocks
sharing: the check stops when the presenter picks anything, and runs once per connection with "Check again" offered.

### Contract
- Round trip: 8 `{"type":"ping","id"}` on `control`, the Mac answers `{"type":"pong","id"}` at once; the page takes the median
  (120 ms apart, 1.5 s timeout each; two silent pings in a row mean an older Mac and the check is quietly given up).
- Throughput: a sixth data channel `probe` (ordered, reliable). The page sends text `{"type":"probe","id"}`, then 16 KB binary
  filler for 3.5 s with at most 1 MB queued (waits on `bufferedamountlow`), then `{"type":"probeEnd","id"}`. The Mac counts the
  bytes from the first chunk to the last and answers on `control` `{"type":"probeResult","id","bytes","ms"}`; the page takes
  Mbps = bytes * 8 / ms / 1000 (if the answer never comes: what left the page minus what was still queued).
- Path: the selected ICE candidate pair from `getStats()`. host/host (or a private address) is `same-network` ("same Wi-Fi"); any
  srflx or relay is `internet` ("over the internet").
- Verdict (`Rules.checkVerdict`, Swift `ConnectionCheckRules.verdict`; weak is judged first): weak when < 2 Mbps or rtt > 300 ms;
  great when >= 6 Mbps and rtt < 80 ms; otherwise ok. Words: "Great connection — everything will look sharp", "OK — slides sharp,
  video may be soft", "Weak connection — upload a PDF for the sharpest slides", with a quiet line "18 Mbps up · 12 ms · same Wi-Fi".
- The page sends `{"type":"check","verdict","mbps","rtt","path"}` on `control`. The Mac recomputes the verdict from the numbers,
  logs "Connection check: great, 18 Mbps up, round trip 12 ms, same Wi-Fi" and the Presenter card shows "Connection: great ·
  18 Mbps · same Wi-Fi" (cleared when the link closes).
- Page look: one calm line with a status dot above the three choices (present.css `.check`: green great, amber ok and busy, red weak).

### Tests and what is not proven
- `npm test` in `server/questions` (`present.test.js`: signature, change decisions, still step and gaps, size, format, header,
  verdicts, path kinds, numbers); `Tests/StillRulesTests.swift` (signature, thresholds equal the page's, which picture wins, the
  still channel's header and reassembly, verdicts, lines, messages, probe counting).
- Not run against a real browser or Mac: canvas reads from a `VideoFrame`, the hidden `<video>` sampler, PNG decode on the Mac,
  the signature of the Mac's Lanczos scale against the page's canvas scale (the two sides compare only their own signatures, never
  each other's), the probe on a real thin link, the ICE pair types in Safari and Firefox.

## S18 60 fps for the Projector only (owner, 2026-12-15)

The Projector window shows the screen at up to 60 fps. The recording, the console preview, the editor and the co-host preview stay at
30. Nobody pays for 60 unless the Projector is open.

### Contract
- The Mac says what it wants in `caps`: `{"type":"caps",...,"fps":60}` while the Projector is open and the connection is great (or
  not yet checked), else `"fps":30` (`ProjectorPacing.targetFPS`). It says `caps` again when the Projector opens or closes or the
  connection check's verdict arrives (`PresenterPeer.sendCaps`); the page switches live (`fpsChanged`). A page that never hears `fps`
  stays at 30. The verdict caps it: "ok" and "weak" stay at 30 (`Rules.targetFps`, same rule on the page).
- Page: `getDisplayMedia` asks for `frameRate` ideal 60, max 60 (the capture is then narrowed to the target with `applyConstraints`).
  Ladder (`Rules.LADDER`): 60 fps at 1.6x the bitrate (8 Mbps at 1080p), then 30 (5 Mbps), 20, 15, and only then bitrate and size.
  The target decides the best step (`Rules.startStep`: 60 starts at step 0, 30 at step 1); a live change moves the step
  (`Rules.stepAfterTarget`: a sender that had stepped down for the link stays where it is). H.264 level 4.2 first (1080p60).
  Track fallback: `maxFramerate` 60 and 9 Mbps at a 60 target, 30 and 6 Mbps otherwise (`Rules.trackTune`).
- Mac, drawing (R54.8): the Projector draws on arrival of a new screen picture, at most 60 a second (`ProjectorPacing.decide`), plus a
  2/s fallback; a still picture draws nothing in between. Arrivals: `PresentationFeed` (every change of its sequence number),
  the owner's capture frame (`StageCompositor.setScreenArrival`), a shared frame (`ProgramCompositor.offer`). The newest picture
  is read straight from the Stage (`StageScreenFeed.currentScreen`), not from the 30 fps tick.
- Mac, capture: while the Projector renders, the owner's own screen is captured at up to 60 (`StageScreenSource.setFramesPerSecond`,
  `SCStream.updateConfiguration`); closed, back to 30. The program and the recording read it on the Stage's tick, at 30.
- Console line shows the real incoming fps (`StageConsoleRules.videoQuality`, so "60 fps" when it is 60). The Projector's health
  log (`Projector: N frames in, M shown in 5 s (x fps shown, y fps drawn)`) reports the achieved rate.

### Tests and what is not proven
- `npm test` in `server/questions` (target, start step, step after a change, ladder, bitrates, track tune, capture constraints);
  `Tests/ProjectorPacingTests.swift` (target, capture, draw decisions, the 60 cap, caps words, the console line).
- Not run live: a 60 Hz display with a real 60 fps presenter, Chrome's capture at 60 on a tab, H.264 level 4.2 on every encoder,
  `updateConfiguration` on a running window/app capture, the Mac's decoder keeping up at 60.

## S20 Present on the room screen (owner, 2026-12-15)

A fourth choice on "Choose what to present": **Present on the room screen**, "Plug into the room's screen. We show your laptop there,
with questions on top." The presenter's laptop is plugged into the room display (extended). The room watches the presenter's PAGE.

### Contract
- One capture, two consumers. The pick is `getDisplayMedia` for a whole screen (`Rules.screenOptions`: monitor, 1080p/60 asks, content
  hint text), the presenter picks their LAPTOP screen. The same stream plays in a full-bleed muted `<video id="roomVideo">`
  (`srcObject`, no controls, `object-fit: contain` on black: zero network, full resolution) and goes to the Mac exactly like Share
  your screen (steady data path or track, sharp stills, stats, check, fps from `caps`). `share` kind: `roomScreen`
  (`Rules.shareKindFor`, `CardOwnerRules.ShareKind.roomScreen`).
- Full screen on the room display. Chrome and Edge: the Window Management API (`getScreenDetails()` with its permission prompt, the
  screen that is not the one the tab is on, external first, then not primary: `Rules.pickRoomScreen`; `#stage.requestFullscreen({screen})`).
  If the prompt uses up the click, the card says "Press the button once more." Safari and Firefox have no such API: the card says
  "Drag this tab to the audience screen, then double-click the picture to go full screen." and a double-click on the picture goes full screen.
  A refused permission falls back to that. Esc leaves. In full screen the strip (Stop, Leave full screen) shows on mouse move and hides
  after 2.5 s.
- Guards. Hall of mirrors: before moving, the capture's shape and size are matched to the screen list (`Rules.capturedScreenIndex`);
  if it is the room screen: "You picked the audience screen. Stop and pick your laptop screen instead." Only when that match is unsure (two displays of one
  shape, or no screen list in Safari/Firefox): on the way into full screen, while the picture is still black (the video is
  hidden), a 24 px pattern (4 x 4 cells: a checker of two near-black greys and one mid-grey cell) is drawn in the top-left corner for
  about 200 ms, and the captured frame's same corner is sampled four times (`Rules.probePattern`, `patternCells`, `probeMatch`,
  `probeVerdict`). If the pattern is in the capture, it holds this page: same message. The room sees a black screen, never a flash.
  Mirrored displays: fewer than two screens, or `screen.isExtended ===
  false`: "Set the audience screen to extended in your display settings."
- Cards. The room watches the page, so the page draws the question and join cards over the local picture (the existing overlay),
  and the Mac draws them into the recording: `CardOwnerRules`, picture `presenterVideo(.roomScreen)` is macDraws true, pageDraws true
  (the page's cards are on the other display, so never captured; the invariant forbids a double only for `.greenroomTab`). The
  console Presenter card says "Audience screen: on the presenter's laptop"; the Projector button stays usable.

### Tests and what is not proven
- `npm test` in `server/questions` (kind, option, per-browser way, screen pick, captured-screen match, guard words, probe verdict);
  `Tests/CardOwnerRulesTests.swift`.
- Not run live: Chrome's prompt-then-fullscreen click, a real extended display, the probe against a real hall of mirrors (capture lag vs the 200 ms window), Safari or
  Firefox dragging, the capture of a display whose size differs from the screen list.

## S21 The host's slide on the presenter's full screen (owner, 2026-12-16)

While one of the host's own slides is on air (stage-mode.md S15.10) the page shows it too. Same local data channel, never the server.

### Contract
- The page says once per connection, on `control`, `{"type":"features","hostSlide":true}`. The Mac sends nothing about slides to a page that
  has not (an older page), and an older Mac never asks for or sends any (unknown messages are ignored both ways).
- Mac to page on `control`: `{"type":"hostslide","id":X}` (show X; `"id":null` takes it off), and, once the page asked for X with
  `{"type":"hostslideNeed","id":X}`, `{"type":"hostslideData","id":X,"mime":"image/jpeg","size":N}` followed by binary chunks of 16 KB
  (N bytes in all; the page sets `binaryType = "arraybuffer"` on `control`). The picture is the slide scaled to at most 1920 px on the long side,
  never up, as JPEG (0.9), encoded once per slide (`HostSlideMirror`, two kept). The page keeps four by id (LRU), so a slide it has seen is
  shown with no transfer.
- Order and backpressure: the unit goes through the same `Outbox` as everything on `control` (waits while the channel's buffer is over
  1 MB). Rapid clicks: every change cancels the pictures still waiting in the outbox (`dropQueued(tag:)`) and the page drops a half-received
  picture when told to show another; a finished picture is shown only if it is still the one wanted. A new connection (reconnect, reload) is
  a new `HostSlideRules.Link`: when the page says `features`, the Mac says the current slide again. Taking it off air, ending the session,
  the Mac going away or the page losing the link clears it.
- Page: `#hsStage` (full bleed, `z-index` 2: above slide, frame and room video, below the cards and the strip) on the stage screens
  (`room`; before 2026-12-16 also `deck`, `web`); `#hsInline` inside the page on `ready` (before: `start`, `tab`, `live`); nothing before the page is connected
  (`Rules.hostSlidePlace`). A new picture cross-fades in over the old one in 220 ms; reduced motion swaps at once (`Rules.hostSlideFade`).
  Full screen is never requested for it.
- Feedback loop: with the room screen or the page's own tab shared, the capture may hold the host's slide. The Mac keeps drawing its own copy
  (the recording and the Projector never use the capture while the slide is on air) and drops the capture's frames and stills while it is on
  air and 0.6 s after, so switching back shows the picture from before the slide, then live frames. Cards: stage-mode.md S15.10.

### Tests and what is not proven
- `npm test` in `server/questions` (message parsing, ask/cache, chunk assembly, placement, fade); `Tests/HostSlideRulesTests.swift`,
  `Tests/CardOwnerRulesTests.swift`. The page was rendered headless with a slide up on the stage and inside the page.
- Not run live: a real Mac and page together (the channel, backpressure, a real switch back after room-screen capture), Safari/Firefox, a phone.

## S22 Network change (owner, 2026-12-16)

The presenter path rides through a Wi-Fi change (stage-mode.md S18). When the Mac’s network returns or changes, the signalling loop drops
its stream or backoff and reopens the stream at once from its last `seq` (the service replays what was missed); the failure count starts over.
There is no ICE restart: the page notices the dead link and rejoins with a fresh peer (`joined`), as it does for any drop. While ICE is
`disconnected` the screen slot shows the reconnecting card rather than the last frame. After 5 s of the service not answering, the Presenter
pop-out shows "Can’t reach the presenter service. Trying again."; with no network at all, the no-network line.


## S23 The slide fills the big screen (owner, 2026-12-17)

The page shares the whole laptop screen. A slideshow playing full screen on a 16:10 laptop is letterboxed (black bars) inside the capture, so
the big screen showed black on all sides. Now the page finds the picture inside the capture and shows only that, filling the screen.

### Contract
- `rules.js` `contentRect(rgba, 160, 100)`: trims uniform borders from each edge (a line is border when 98% of it is near-black, luma < 16, or
  within 8 of the edge's own colour); trims under 1% are noise, at most 40% a side, one extra sample line is taken (the blend line), a tiny or
  all-dark result is the full frame. A solid non-black border counts only with a matching one on the opposite edge. A visible menu bar or dock is
  not uniform, so the full frame comes back.
- Stability (`cropStep`): sampled once a second from the live video; a new rect replaces the current one only when seen twice in a row and it
  differs by more than 1.5%; a black frame (a slide transition) never changes it.
- Show it: `#roomVideo` is moved and scaled (`cropTransform`, 300 ms, reduced motion instant) inside `#roomFrame`, which clips it. The question
  card moves and scales `#roomFrame` (overlay.js `slideNodes`), so the two compose.
- Wire: `{"type":"crop","x":..,"y":..,"w":..,"h":..}` on `control` (fractions of the frame, origin top left) when it changes, resent after each
  `hello` (the Mac forgets it on `hello`), and the full frame on Stop. The Mac (`StageCropRules`, `StageControlMessage.crop`,
  `PresentationFeed.setPresenterCrop`) crops every presenter frame and still to it before it is fitted, so the recording and the Projector match.
  A bad or tiny rect is the full frame.
- Localhost preview: `/present/?step=live&fake=letterbox#demo-setup` (`&phase=0|1|2` holds one picture).

### Tests and what is not proven
- `present.test.js` (crop tests), `Tests/StageCropRulesTests.swift`. Headless screenshots of the three phases in `.context/crop/`.
- Not run live: a real laptop slideshow capture and a real Mac drawing the cropped picture (Projector and recording); the still (S16) is
  cropped with the rect current when it arrives.

### S23.1 The big screen disconnects while live (owner, 2026-12-17)
HDMI unplugged or AirPlay dropped: macOS moves the full-screen tab onto the laptop, which would show the page's own capture (a hall of mirrors).
- One rule, `rules.js` `roomVerdict`: the room picture (`#roomFrame`) paints only when the tab is visible, full screen, the screen list is known,
  the current screen is not internal and `screen.isExtended` is true. Anything else or unknown hides it. `present.js` `enforceRoom` applies it first
  thing in `render`, and every signal ends there: `screen` `change`, `screenschange`, `currentscreenchange`, `resize`, `fullscreenchange`,
  `visibilitychange`, and a 500 ms poll while live.
- Not extended while live: step `lost` ("The audience screen disconnected", "Plug it back in, or turn AirPlay back on. Greenroom will be ready to go back
  on.", the extend picture). The page leaves full screen, keeps the share and the link, and sends `{"type":"room","state":"lost"}` (`roomState`).
- Extended again: the Go step ("Put Greenroom on the audience screen", one tap), then live and `{"type":"room","state":"ok"}`.
- Demo: `?step=live&fake=letterbox#demo-setup` has a button (key D) "Pretend the audience screen disconnected / reconnected".
- Not run live: a real unplug or AirPlay drop (whether Chrome reports `isExtended` false at once, or only after `screenschange`).

### S13.8 The laptop controls window (owner, 2026-12-18)
Before, stopping meant moving the cursor onto the big screen. Now ONE tap on Go does two things: this tab goes full screen on the big screen exactly as before
(the capture stays in this tab and plays in its own `<video>`; no re-encoding, no routing of the stream; the WebRTC send is unchanged), and a small
Greenroom controls window opens on the laptop screen.
- Open: in the Go click handler `present.js` `goBig` calls `requestFullscreen({screen})` first, then `ctlOpen()`:
  `window.open('/present/controls.html#<id>', 'greenroom-controls', 'popup,width=380,height=520,left=..,top=..')`. Placement is `rules.js`
  `controlsPlacement` (the internal screen, else one that is not the big screen; top right of its `availLeft/availTop/availWidth/availHeight`,
  16 px in, clamped inside it). The window name is reused, so a second Go focuses the open window.
- Blocked: `window.open` returned null. The Go step says "Your browser blocked the controls window..." and shows "Open controls on this laptop"
  (also shown whenever the capture is running, the step is go, lost or confirm and the window is closed; a closed window is seen by polling `win.closed`
  from `render`). The tab on the big screen has no Stop of its own: Esc leaves full screen, the Go step shows, the button opens the controls from a
  click on the laptop. The window is never needed to keep presenting; closing it changes nothing else.
- Wire (BroadcastChannel `greenroom-present-<id>`, `<id>` random per page load, so two presenters in one browser never meet and a reload reads as
  closed): tab to window `{t:'state', live, roomState:'ok'|'left'|'lost', conn:'ok'|'connecting'|'lost', step}` on every change, `{t:'beat'}` every
  2 s, `{t:'bye'}` on pagehide; window to tab `{t:'hello'}` on open (the tab answers with state), `{t:'stop'}`, `{t:'back'}`. Shapes: `rules.js`
  `controlsState`, `controlsMessage`.
- Stop in the window is the existing Stop path (`stopPresenting("")`: tell the Mac `stop`, end the capture, leave full screen, back to the guide). The
  window then shows "Presentation stopped" and closes itself after 3 s (a Close button too, in case the browser refuses `window.close()`).
- Back: a window cannot grant full screen. "Put it back on the audience screen" focuses the tab (`opener.focus()`, and the tab `window.focus()`es on `back`)
  where the Go step is waiting; the window says to press Go. Shown when the tab is not on the big screen (`roomState` `left` or `lost`).
- Closed: no beat for 6 s (`controlsClosed`) or a `bye`: "Greenroom closed" with a Close button.
- No video, ever: the window shows words, the connection dot and buttons (`controlsView` decides them). `controls.html` is a never-edited
  bootstrap like `index.html` (Slate caches a year); `controls.css`, `controls.js` and `rules.js` load with `?t=`.
- Demo: `/present/#demo-setup` (auto) uses the real browser APIs with no network; Go opens the controls with the connection shown as ok.
  `controls.html?demo=live|off|lost|stopped|closed|starting` (`&conn=`) on localhost shows one state; screenshots in `.context/controls/`.
- Tests: `present.test.js` (placement, messages, heartbeat verdict, views); a headless run checked the channel (state, stopped, bye).
- Not run live (needs a real two-screen Chrome): that Chrome grants a popup on another screen plus full screen from the same click in this order
  (fullscreen first, then open); the popup landing top right of the laptop; Stop from the window leaving full screen on the big screen; the
  window staying in front while the tab is full screen elsewhere; the heartbeat while the tab is full screen on an AirPlay screen.

### S13.9 Greenroom runs in its own window first (owner, 2026-12-18)
Problem: `requestFullscreen({screen})` moves the WHOLE browser window, with every tab in it, to the big screen. A page cannot detach its own tab.
So the presenter page runs in a popup of its own before it ever goes to the big screen.
- First click (code page "Ask to present", or for a `/present/#CODE` link the same button; the link no longer knocks by itself in a tab): after the
  browser check, before any knock, `window.open(url, 'greenroom-present', 'popup,width=1100,height=760,left=..,top=..')` in that click. `url` is this
  page with `#CODE` (`rules.js` `ownWindowUrl`; a `#demo-setup` preview keeps its hash and query). Placement `ownWindowPlacement`: centred on the
  internal screen (getScreenDetails when already granted), else the current screen's available area. The popup knocks, connects, shares and goes;
  the tab never knocks or connects (a saved token is dropped first, and `resume()` runs only in an own window or a tab that chose to stay).
- Own window: `ownWindowVerdict({name, toolbarVisible, opener})` is "own" when `window.name === 'greenroom-present'` (the popup also sets the name
  and a `gr.own` sessionStorage flag) or `toolbar.visible === false`. An unsupported browser gets "Open this in Ulaa or Chrome" in the tab and nothing opens.
- The original tab shows "Greenroom is in its own window" / "So only that window moves to the audience screen. Your other tabs stay here." with
  "Show the Greenroom window" (focuses the stored reference, or `window.open` with the same name, which focuses it or reopens it) and a quiet
  "Present from this tab instead" (continues in the tab, `gr.intab` flag, with a one-line note that Go moves the whole window).
- Pop-up blocked: the tab carries on, and the Go step shows `Rules.GO_TAB_WARNING` above the button (`goWarning`, only while not in an own window).
- Demo: localhost `#demo-setup` (auto) does the same on the first step button. `?step=ownwindow#demo-setup` previews the tab screen
  (screenshots in `.context/ownwindow/`). The controls window (S13.8) is unchanged.
- Tests: `present.test.js` (verdict, url, placement, warning, words). Not run live (needs a real Chrome): the popup placement on the laptop screen,
  the pop-up blocker prompt, and Go moving only the popup (the tabs staying), including the controls window opening from the popup.

### S13.10 A way out from the big screen (owner, 2026-12-18)
Problem: if the controls window (S13.8) is closed by accident, or the presenter just moves the mouse onto the big screen, the page there had only Esc.
- Bar: while live (`presenting`, mode room) and full screen, a real mouse move (at least 4 px, and not within 600 ms of entering full screen, so the
  window opening cannot trigger it), a key or a touch on the big screen shows a glass pill bottom centre of `#stage` for 2.5 s: "Stop presenting"
  (`stopPresenting("")`, the same path), "Exit full screen" (`exitFullscreen`; the page then shows the Go step with "Greenroom left the audience screen.")
  and "Open controls" (`ctlOpen()`, only while the controls window is not open). Resting the pointer on the bar keeps it. The cursor hides with it.
  Before any movement nothing shows, so the audience sees nothing. S stops while the bar shows (not with Cmd/Ctrl/Alt); Esc is the browser's. Fade
  0.18 s; reduced motion: plain show/hide. Decisions: `rules.js` `exitBarView`, `exitBarButtons`, `exitBarKey`, `exitBarMoved`.
- Controls window closed while live: `win.closed` is polled every 200 ms; on open to closed nothing shows on the big screen (owner, 2026-12-18: the audience would see it); the next time the presenter moves the mouse there the bar shows with Open.
  Nothing is sent to the Mac.
- Never in the capture: the capture is the laptop screen (`getDisplayMedia`, whole monitor; a capture of the big screen is refused by `shareVerdict`);
  the big-screen tab only plays it in a local `<video>`, and the stream goes straight to the track sender with no canvas of the page. The bar sends
  nothing itself; only Stop sends the existing `stop`.
- Original tab (S13.9): the own window also posts its state, beat and bye on a channel named for the code (`Rules.ownChannel(code)`; the controls
  channel's id is random, so the tab cannot know it) and answers `hello`; the tab opens that channel when it opens the window, and while the window is
  live shows "You're live" / "Your slides are on the audience screen." with "Stop presenting" (posts `stop`) and "Show the Greenroom window"
  (`ownTabView`), but ONLY while the controls window is not open (closed, or blocked): the state carries `controlsOpen`, and while it is true the tab stays calm ("Greenroom is in its own window", "You're live. Stop from the Greenroom controls window.", one quiet "Show controls" that posts `controls`; the own window then focuses or reopens it, a reopen may need a click), so two panels never read as two instances. No beat for 6 s, or not live, gives the plain S13.9 screen back.
- Preview (localhost): `?step=live&bar=1#demo-setup` (add `&ctl=0` to show Open controls, or `bar=alert` for the lit one); `?step=ownwindow&live=1#demo-setup`.
  Screenshots in `.context/exitbar/`.
- Tests: `present.test.js` (bar verdict, alert, buttons, S key, stray moves, own channel and view). Not run live (needs two screens): the bar over a
  real full-screen window, the pointer events on an AirPlay screen, a popup opened from the bar's click while full screen, the own window's channel
  reaching the original tab.

#### S13.10b One controller (owner, 2026-12-18)
Two panels on the laptop read as two instances, so there is exactly one.
- Own-window flow: on Go the own window does NOT open the controls window while the original tab is listening (`Rules.controllerFor({ownWindow, tabAlive, controlsOpen})`:
  "tab", else "controls"; an already open controls window stays the one). The tab is alive when any message came from it in the last 5 s
  (`Rules.tabAlive`): it beats every second and answers the own window's `hello` (sent every 2 s) with a beat.
- The tab then shows what `controls.html` shows (`ownTabView`): "You're live", the line, the connection line, a big Stop presenting (posts `stop`), and
  "Put it back on the audience screen" (focuses the own window and posts `back`) when it left full screen. After Stop: "Presentation stopped" for 3 s, then
  the plain "Greenroom is in its own window" with "Show the Greenroom window". If a controls window is open as well, the tab stays calm (S13.10).
- No original tab (presented from the tab itself, or it was closed or went silent): Go, or the bar's Open controls, opens the controls window as before.
  The blocked pop-up fallback button shows only in that case.
- The bar's Open controls with the tab alive: `opener.focus()` inside the click plus a `focus` message; the tab calls `window.focus()` and answers
  `focused` or `unfocused`; unfocused, or no answer in 0.8 s, opens the controls window. The bar's alert (controller gone) counts the tab as a controller.
- Previews: `?step=ownwindow&live=1[&room=left|&stopped=1|&ctl=1]#demo-setup`. Not run live: real two-window focus behaviour.

#### S13.10c Never the code form twice (owner, 2026-12-18)
Report: on the dev site the code page came back with the code already filled in and "Ask to present" focused ("asked the code a second time").
- Pure choice, `rules.js` `startScreen({inOwnWindow, hasValidCode, typedByUser, lastError})`: no valid code, or the presenter asked for the form (typed one, "Use a different code") gives `code`; an own window (or a tab carrying on itself) gives `knock`, or `trouble` after an error; a normal tab with a valid code gives `start`. `startCode(hash, remembered)` picks the address first, then the tab's remembered code.
- Tab with a valid code (`/present/#CODE`, a remembered code): `#start`, "Present on the audience screen", "Code 397 773", the optional name, one big "Start" (the click opens the own window, same as Ask to present) and a quiet "Use a different code" (the code form, emptied). Typing a code on the form is unchanged.
- Own window: knocks at once from the address or the remembered code. Every error (`firstJoin` failing, `endSession` from a dead code, the host asking again, the code check failing, no network) shows `#trouble`: "That didn't work", the message, "Try again" (checks and knocks again) and a quiet "Use a different code". Before, each of those paths ended on the code form with the code filled; so did a declined or expired knock's "Use a different code" (now an explicit choice only), and a window opened without `#CODE` but with a remembered code never knocked.
- Previews (localhost): `?step=start#demo-setup`, `?step=trouble[&msg=..]#demo-setup`; screenshots in `.context/codeagain/`. Tests: `present.test.js` (`startScreen`, `startCode`, `startLine`, `troubleLine`, `ownHashAction` on the trouble screen).

## S26 Server restart (owner, 2026-12-18)

The AppSail app keeps the presenter room, the co-host room, the streams and the knocks in memory (one instance), so a deploy or a platform
restart drops them. The Data Store keeps the session, so the code is still good. Before this section the Mac kept its code, presenters got
"That code is not valid, or the host is not in Stage right now", and on the dev server the panel could stay on "Can't reach the presenter
service" with no code.

- **S26.1 The Mac makes the room again under the same code.** A reply of 403, 404 or 410 to the presenter stream, poll or signal, or to a
  co-host call, means the room is gone. The Mac does not ask for a new code and does not clear the one it shows: it calls
  `POST /api/stage/session {code, resume:true}` (co-host: `POST /api/cohost/<code>/open`), authenticated by the host key, at once, then
  again after 1 s, 2 s, 5 s and every 15 s (`StageRecoveryRules.delay`). Each step and the service's answer go to the session log
  (`WifiCamLog` / the co-host log). Status: built; not run live.
- **S26.2 The service answers safely and the same twice.** `resume:true` on a room that exists leaves it as it is (nobody dropped, no knock
  lost) and answers `existed:true`; without it a repeat call is still the reset it was. `open` answers `created`. Status: built, tested
  (`stage.test.js`, `cohost.test.js`).
- **S26.3 Signal numbers never repeat.** A room made after a start begins its numbers at the process start time (as the view cache's
  version does), so a Mac or a page that remembers "after = 57" never sees an old number again. A room the service did not have makes the
  Mac forget its last number; a room it still had keeps it (`StageRecoveryRules.presenterResend` / `cohostResend`). Before this the co-host
  Mac kept its old `lastSeq` and ignored the new room's first events (knocks) until they passed it. Status: built, tested.
- **S26.4 What is sent again.** Presenter room: nothing from the service (the presenter's cards and overlay travel on the direct
  connection when it comes back); knocks are cleared. Co-host room: the console snapshot and the list of people go up again. Tokens are
  gone with the old room, so everyone knocks again and the host allows them again. Status: built; not run live.
- **S26.5 The pages knock again.** The presenter page, on a 404 while it is in the room, drops its token and asks to join with the same code
  every 3 s for up to 90 s ("Reconnecting"), then says the code no longer works. The co-host page does the same on a 404 from its poll
  (it used to say "The session ended" at once). Status: built; page rules tested, the flow itself not run in a browser.
- Not proven: a real redeploy of the dev AppSail with a Debug Mac in Stage (code stays on screen, the room is back, a presenter and a co-host
  knock again, a card shows after the presenter returns). If the dev panel still says "Can't reach the presenter service", the log now names
  the service's status for each try.

## S27 Presenting while the Projector is on: share only (owner, 2026-12-18)

If the Projector is open on the host Mac, the Mac draws the presenter's screen on the room display itself. The presenter is then
taken through Share and nothing else: no big-screen set-up, no Allow screens, no Go, no full screen. When it is not, the room flow of
S13 is unchanged.

### Contract
- `caps` carries `projector: true|false` (the Projector window is open and showing the presenter), apart from `fps`, and
  `reason: "noDisplay"` (or `"off"`, with `projector` true only) says why a Room screen that is chosen is not showing: since 2026-12-18 This Mac or a hop device always says `projector:true` (stage-hop H12, `RoomScreenChoice.capsFacts`), the presenter's laptop choice says false. Originally: `reason: "noDisplay"` only while it is false because its display is gone (`ProjectorStateRules.capsFacts`, `StageControlWords.capsAsking`).
  Sent on connect and whenever either changes (`PresenterPeer.sendCaps`). A Mac that never says `projector` is the room flow.
- Page, `Rules.setupStep` with `projector`: `pshare` (one big line "Share your screen", one quiet line "Greenroom shows it on the room
  screen.", one button; `getDisplayMedia` asks for a whole screen but a window or tab is accepted, no verdict, no `isExtended`, no
  window-management permission, no own pop-up needed) then `plive` ("You're on the audience screen", Stop sharing). The room flow's
  `extend`, `allow`, `go`, `confirm`, `lost` never show there. `Rules.flowFor` decides: `soLive` (live in the share flow) stays share;
  `projector` and not `roomLive` is share; else room. `roomLive` = live in room mode, still full screen and still extended
  (`Rules.roomLiveNow`).
- Browser gate: any desktop browser with `getDisplayMedia` may knock (`Rules.canKnockHere`: Safari and Firefox too). `canPresentHere`
  (needs `getScreenDetails`) now only decides the room flow: with no Projector (or an old Mac) such a browser gets "Open this in Ulaa
  or Chrome". The knock sends `canPresent` as that room-flow answer. The "Connected" screen waits (up to 4 s) for the first `caps`, so a
  presenter never sees a room step flash first.
- Debounce: the page acts on `caps` only after the same value held 2 s (`Rules.debounceCaps`; the first `caps` at once).
- Principle: the presenter's share is never stopped or restarted by Greenroom because of a display or Projector change. Only the
  presenter, or the host's Stop / Remove, ends it. The recording keeps getting the screen throughout.
- Share-only asks with `surfaceSwitching: "include"` (the browser's "share this tab / window instead" works); room mode keeps "exclude".
- The page tells the Mac when its capture goes quiet (`{"type":"quiet","on":true|false}` from the track's `mute` / `unmute`). The Mac then
  holds the last frame on the Projector for 3 s and shows the calm "Waiting for the presenter" card, and says "No new picture from the
  presenter for 10 s" to the console and crew after 10 s (`ProjectorStateRules.freshness`, `quietNote`). A still screen is NOT quiet: only
  the track saying so counts.
- Projector display (`RoomScreen`, `ProjectorStateRules.onDisplaysChanged`): when its display goes the window closes (never onto the main
  screen) and the Projector waits; when a display returns it goes back to the same one if identifiable, else the first that is not the
  main screen (`returnTarget`), and `caps` says projector true again.

### Edge cases
| # | Case | Presenter sees | Room screen shows | Crew / console shows | Recording gets |
|---|------|----------------|-------------------|----------------------|----------------|
| E1 | Projector turned off mid-share (share-only live) | Stays live. "The audience screen is off on the Mac. Keep sharing: the recording still gets your screen." No room steps. | Window closed | "Audience screen off · presenter still sharing" (`projectorLine`) | The screen |
| E2 | Projector's display unplugged / AirPlay drops | Stays live. "The audience screen isn't showing right now. Keep sharing." (`reason: noDisplay`). Display back: "Back on the audience screen" for 3 s | Nothing (no display); the window never jumps to the main screen. On return the Projector reopens on that display | "Audience screen waiting for its display · presenter still sharing" | The screen |
| E3 | Projector turned on while live in room mode | Keeps going. "Greenroom's projector is on. You can unplug the audience screen from this laptop and leave full screen." Leaving full screen or unplugging moves to `plive` (no "lost"), share kept | Mac's picture on the Projector | Presenter streaming | The screen |
| E4 | Projector on mid set-up, before Go | At once `pshare`; a whole-screen share already made goes straight to `plive` | The Projector | as normal | The screen |
| E5 | Projector toggled quickly | Nothing flashes, nothing restarts (2 s debounce) | Follows the Mac's own window | n/a | The screen |
| E6 | Old Mac, no `projector` flag | The room flow, unchanged | The laptop's big screen | as before | The screen |
| E7 | Host Mac sleeps, Greenroom quits, network drops | Keeps the capture, "Reconnecting to the Mac…", resumes sending on reconnect (existing S22/S26 logic) | The reconnecting card, then the waiting card until frames arrive | Presenter reconnecting | The Mac's own recording, if it runs |
| E8 | Presenter presses the browser's "Stop sharing" | Back at Share with a "Share again" button | The stopped card | "Presenter stopped" (stopped card; the line `Presenter stopped sharing`) | The stopped card |
| E9 | Shared window closed: as E8. Window minimised / hidden (track `mute`) | Closed: as E8. Hidden: "Nothing new is coming from the window you share. Bring it back to show it on the audience screen." | Last frame 3 s, then "Waiting for the presenter" | After 10 s: "No new picture from the presenter for 10 s" | Unchanged (the last picture) |
| E10 | Switch to another tab or window in the browser's picker | Allowed in share-only | The new picture, scaled | as normal | The new picture |
| E11 | Presenter unplugs their own monitor | If it was the shared surface the track ends (E8), else nothing | as E8 / unchanged | as E8 / unchanged | as E8 / unchanged |
| E12 | Presenter unplugs the big screen in room mode | Projector on: share-only live, no "lost". Projector off: the existing "lost" screen | Projector on: the Projector's picture | as normal | The screen |
| E13 | Presenter closes the tab or the lid | (gone) | Disconnected card ("Waiting for the presenter") | "Presenter left" / disconnected | The disconnected card |
| E14 | Resolution or scale changes mid-share | Nothing | Scales, no restart (existing size logic) | New size in the stats | New size |
| E15 | A new presenter replaces a live one | The new one goes through Share | Switches to the new picture, no black flash | New presenter | New picture |
| E16 | Projector on, nobody presenting | n/a | What it shows today (the program) | The presenter slot in layouts shows the waiting card, not black | The waiting card |
| E17 | Safari / Firefox: the data-video encoder fails | Nothing; the track path carries it. Both fail: "Your browser could not send the picture. Try Chrome." | Same picture | Presenter streaming | The screen |

### Tests and what is not proven
- `npm test` in `server/questions` (`setupStep` with projector, `flowFor`, `roomLiveNow`, `debounceCaps`, `stepView` words and notes,
  `shareOnlyOptions`, the two browser gates); `Tests/ProjectorStateRulesTests.swift` (caps facts and words, display gone / back and
  `returnTarget`, freshness, console lines, the `quiet` message).
- Demo (localhost): `/present/?step=pshare|plive|live&platform=mac|windows|linux&projector=1|0&reason=noDisplay&back=1&quiet=1&stopped=1#demo-setup`.
- Not run live: a real display unplug with the Projector open, AirPlay dropping, Chrome firing `mute` for a minimised window (the 3 s / 10 s
  rules hang on it; a window Chrome keeps painting never goes quiet), Safari and Firefox sharing end to end, the new `caps` reaching a page
  already open. E2's reopen puts the window back full screen on that display; a layout that owns the Projector places it again on its own pass.
- Pictures: the share-only steps reuse the existing share and live renders (a Mac laptop); the pointers round the picker use the Mac,
  Windows and Linux words (`pickerStepsShareOnly`). No new renders were made.
- E7 to E9, E13, E15 and E16 on the Mac side rest on existing cards; the console line strings are exposed as
  `PresentationFeed.projectorLine` and `quietNote`. The console shows both as amber small text (`Brand.netText`) under the Presenter card's state (`PresenterStatusLines` in `StageConsoleView.swift`, re-read every second; `StageConsoleRules.presenterStatusLines`, tested). Built 2026-12-18; not looked at in a live session.

## S28 Several presenters and the hot switch (owner, 2026-12-18)

Owner: "I should be able to add multiple presenters and pick which one from the screens layout, so I can hot switch into the recording and the projection. Only available in projection mode or with a hop device."

- **When.** In every Room screen mode, the presenter's laptop included (owner, 2026-12-20; before that the laptop mode kept one presenter and a new Allow replaced the one in).
- **Slots.** Up to 4 presenters are let in at once. Allow gives the lowest free slot and says so ("Allow as presenter 2"); with four in, Allow explains why it cannot run. The service calls slot 1 `presenter` and the others `presenter2` to `presenter4` (admit `{slot}`, kick `{role, reason}`, signals to the host marked `from`). The hop device stays its own single slot. Old pages and an old Mac see slot 1 only.
- **On air and standing by.** One presenter is ON AIR: its picture feeds the recording and the Projector or hop picture. The others STAND BY, connected and sharing. The first one let in goes on air by itself; a later one stands by. Nobody is put on air by anything but the host, except the first.
- **The hot switch.** The Screen row of the Stage console has one tile per presenter (name, small live picture, "1 · On air" / "2 · Standing by"). Pressing a tile or its number key (1 to 4) puts that presenter on air at once, with no reconnect: the Mac plays the new presenter's last picture and replays what its page said (hello, share kind, crop, quiet) into the feed, then the full stream ramps up. The crew page's operator Screen row shows the same tiles (`pickSlide` with `slideId` `presenter2` ...; a standing-by tile has no picture, only its name and "Standing by"; the Mac uploads one live picture, the on-air one's).
- **Bandwidth.** The Mac says `caps.standby: true|false` in every mode. A standing-by page lowers its existing send path to about 320 px wide at 2 fps (about 150 kbps data video, 250 kbps track) and sends no sharp stills; going on air restores full quality and forces a key frame. An older page ignores `standby` and just sends full quality.
- **Page words.** On air: a small "On air" badge. Standing by: "Standing by", "You're connected. The host will put you on." The share-only flow is as in S27. After a switch the line says "You're off the audience screen now." (the one that left the air) or "You're in the recording." (the one that went on), until the next change (`Rules.roleChangeLine`).
- **Leaving.** If the on-air presenter leaves or is removed, the room screen shows the waiting card (S27) and nobody is put on air by themselves; the host picks. The Mac never stops anyone's share except through Remove (a tile's menu, or the Presenter card).
- **Laptop mode (owner, 2026-12-20).** Allowing a second presenter with the presenter's laptop as the room screen puts them on STANDBY: their stream reaches neither the recording nor anything else, and the one on air stays on air. NOTHING switches by itself, ever (a presenter testing on a spare monitor backstage must not change the recording); only the host presses a presenter card (console or crew page) or a number key. The standby card reads "Standby · not in the recording" with the small live preview (console). With two or more presenters in on laptops the console shows one line: "Two presenters on laptops: the audience screen goes dark while cables are swapped. Hop device or This Mac switch without a gap." (`HotSwitchRules.laptopHint`). Switching the room screen between modes no longer sends anyone away (the old "room-screen" cut is gone; the service still knows the kick reason).
- **Principle.** "What the people see is what the recording should see": the recording's screen box shows exactly what the room screen shows, never a held picture (S29.9).
- **Code.** `HotSwitchRules` (pure: slots, who is on air, the laptop hint, tiles), `PresenterRTC` (one `PresenterPeer` per slot; `putOnAir`), `PresenterPeer` (`setOnAir`, `setStandby`; a standing-by peer touches no shared singleton and replays its feed words when promoted), `PresenterTiles` (thumbnails), `OwnSlideRules.cards(... presenters:)`, `server/questions/appsail/stage.js` slots.
- **Not yet tried on real hardware:** four real browsers, the page's live encoder switch, number keys with focus in a text field.

## S29 The mode handshake: the page always knows which flow to guide (owner bug, 2026-12-19)

**The bug.** The host chose Room screen = Hop device; the presenter joined, the Mac logged `asked the page for 30 fps, projector on (noDisplay), on air.`, and the page still said "Plug in the audience screen as an extended display" (the room flow). Forcing `?projector=1&reason=noDisplay` on localhost shows the right flow, so the page's rules were fine; the Mac's `caps` never reached the page.

**Root cause.** The page (the offerer) makes the `control` channel; the Mac hears about it in `didOpen dataChannel` and wrote `caps` at once (`PresenterPeer.adopt`). The channel can still be `connecting` at that moment, and `Outbox.step` threw away everything queued for a channel that was not open yet. The Mac's log line is written when the message is queued, so it looked sent. The de-dup guard (`capsSent` and the `lastCaps*` fields) then refused to send the same caps again, and the page never asked. After 4 s the page gave up waiting for `caps` and went on as if the Projector were off (`flowFor` returns `room` when nothing was said). Nothing ever corrected it: a page that reconnects or re-says hello got nothing, either.

**The handshake (messages, in order).**
1. The Mac says its Room screen mode to the service: `POST /api/stage/session {code, resume?, mode}` when the room is made, `POST /api/stage/<code>/mode {mode}` (host key) whenever the choice changes, and `admit {id, allow, slot?, mode}`. `mode` is `share` (This Mac, Hop device) or `room` (Presenter's laptop). It follows the choice only, never whether the Projector or hop page is showing right now.
2. The page knocks. The knock answer `GET /knock` (and the `join` answer of a rejoin with a token) carries `mode` (`share`, `room` or `null` when the service has not heard). The page keeps it as its first value, so it knows its flow before it shows any step.
3. The WebRTC link opens. On `control` open the page sends `{"type":"capsPlease"}` (every connect and reconnect; again after 2.6 s while still unheard, three asks at most). The Mac ALWAYS answers a `capsPlease`, bypassing its de-dup, and also says caps when the control channel reports open, on every mode, fps, standby or projector change, and on a new channel (the de-dup state restarts).
4. `caps` now carries `mode` and `seq` (a number that counts per link: the page ignores a lower one, and a new link restarts from 1). The other fields stay for old pages. The Mac logs each one: `... ; mode share #3 (page asked).` (why: `first`, `page asked`, `control channel opened`, `mode a -> b`, `changed`). The page logs `greenroom: mode <was> -> <now> (admit | caps #n)`.
5. `Outbox` no longer drops what it holds for a channel that is still opening: it waits (up to 5 s) and sends when open.

**What the page shows.**
- Mode unknown (no `mode` from the service, no `caps` yet; and no old-style `projector` word either): a neutral "Getting ready…" step (`setupStep` `wait`), never the extend steps. An old Mac that never speaks: after `MODE_WAIT_MS` (8 s) the page goes on as if the room screen were the laptop (room flow), as before.
- `share`: only Share (and `plive`). `room`: extend, allow, share, go. An old Mac without `mode` still works through `projector` (true means share, false means room), debounced as in S27 for its notes.
- Mode change while connected (the host switches the choice): the Mac says `caps` at once and the page moves to the other flow, without the 2 s debounce (a choice is not a flicker). The existing rules for "already live" stay: live in the share flow stays share (`soLive`); live and full screen on the big screen in the room flow stays room until the presenter leaves full screen (`roomLive`).
- Demo: `?mode=share|room#demo-setup` pins the mode (`?projector=` still works).

**Code.** `RoomScreenChoice.mode(place:)`, `CapsSnapshot` and `StageCapsRules.shouldSend/why` (`StageRTCRules.swift`), `StageControlMessage.capsPlease`, `PresenterPeer.sendCaps(force:because:)`, `Outbox`, `PresenterRTC.postMode`; service `stage.js` (`roomMode`, `/mode`, `admit.mode`, `session.mode`), `stage-rules.js` `cleanMode`; page `present/rules.js` (`flowFor` with `mode`, `modeEvent`, `modeNewLink`, `modeWaiting`, `capsAskAgain`, `stepView('wait')`), `present.js` (`modeHeard`, `askCaps`, the 8 s wait).

**Tests.** `npm test` in `server/questions` (mode on knock/admit/session/rejoin; the page rules above in `present.test.js`); `RoomScreenChoiceTests` (mode from the choice, caps words, an explicit ask is always answered, bodies to the service, `capsPlease` parsed).
**Not proven on real devices.** That `didOpen` really arrives with the channel still `connecting` (the failure is explained from the code and the log, not captured); a real Hop device switch with a presenter connected; Safari and Firefox pages; the 8 s wait against a Mac that never answers.

- **S29.9 Black, never a held picture (owner, 2026-12-20).** In every mode the recording's screen box and the Projector are BLACK, at once, when the on-air presenter stops sharing, their capture ends or mutes, the presenter leaves or the link is lost, or (laptop mode) the display they share is unplugged. There is no last frame and no "The presentation has stopped" picture in the recording (every status card draws black: `PresentationRules.slotLook`); the words live in the console ("Presenter's screen: nothing showing", `noScreenLine`). The question and join cards keep their rules (stage-mode S9.10a) and draw over the black.
  - **The page** (`present.js`) tells the Mac `{"type":"screen","state":"none"}` on `control` when the track ended or muted, or the captured display is no longer in the screen list (`getScreenDetails()`, `screenschange`, `screen.onchange`, a 1 s check; `Rules.screenState`, `screenListed`, `screenMessage`), and `{"state":"live"}` when it is back. A display never matched at the start is never called gone. After `none` the page stops re-sending the kept picture as key frames (`d.blank`; a frozen capture keeps its old slide otherwise); after `live` it forces a key frame. A still slide on a display that is there keeps its kept-frame key frames, as before.
  - **The Mac** parses `.screen(live:)` (`StageControlMessage`). `none`: `PresentationFeed.presenterScreen(live:false)` holds the video, drops the still and the quiet clock and puts a black status card (`StatusCard.blank`) over the slot; frames that still arrive are ignored (the peer drops them too, `screenGone`, and forgets its kept frame so a standby tile and a later switch have no stand-in). `live`: frames flow; the black stays until the first new frame. A quiet capture (3 s) is black on the Projector, not a calm card. A slide the Mac drew itself is not the capture and ignores `none`.
  - **Not provable without hardware:** Chromium's real behaviour when an HDMI display is pulled (track ended, frozen, or neither), Safari and Firefox pages.

## S30 Live truth for presenters (2026-12-20; `live-truth.md` LT7, LT8, LT19, LT20)
The presenter and hop streams carry SSE event `room` (the room state) and a named `ping` every 5 s (12 s of silence = dead); `GET /api/stage/<pc>/state` reads it once. Ended: the page stops the share and shows "Session ended. Thank you." Host lost: the share runs on and the page says "The host's Mac stopped responding. Anything recorded is safe on that Mac. Waiting for it to come back." A remembered or linked code is checked with `GET /api/stage/<pc>/mode` before it is shown; 404 shows "That session has ended. Enter the new code from the host."

# Stage presenter over greenroom.onslate.in + WebRTC (S11)

Owner decision 2026-12-15 (option B: build now, alongside the Stage console).
Replaces the Mac-served presenter page (S3/S8) as the main path. The local page stays as a
fallback until this is proven live, then goes.

## What changes for people

- **S11.1** The presenter opens `greenroom.onslate.in`, picks "I'm presenting", and types the
  **presenter code** shown in Greenroom (Stage → Presentation). The audience keeps using the
  audience code there ("Ask a question"). The two codes are different; the audience code can
  never make someone the presenter.
- **S11.2** No certificate warning: the page is on onslate.in's real certificate. Catalyst
  (AppSail app `greenroom`) only introduces the page and the Mac. Video, slide changes,
  uploads and cards then go **straight over the local Wi-Fi** by WebRTC (encrypted). Same
  network needed, as before. No relay this round.
- **S11.3** Everything the presenter could do stays: PDF upload (drawn sharp by the Mac),
  live links in our frame (Google/Zoho/PowerPoint embeds, other sites), HTML decks, the
  overlay cards, the private-Google help strip, two clicks for share + full screen.
  - HTML decks play from the presenter's own laptop (unpacked in the browser), not the Mac.
  - Sites that refuse to be framed are mirrored by the AppSail app (same S8.4 rules: public
    hosts only, one origin per presenter session, no cookies, size caps), not the Mac.

## Contract (both sides build to this)

### Codes and sessions (AppSail, `/api/stage`)
- `POST /api/stage/session` with `X-Host-Key` of a questions session and body
  `{"code": "<audience code>"}` → `{"presenterCode": "ABC234"}`. Calling it again rotates the
  presenter code (old one dies, a live presenter is told `bye`). Same alphabet as audience codes.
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
  `contentHint = "detail"`, max 1080p30, `maxBitrate` 6 Mbps. PDF path sends no video.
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
  - A presenter code is only believed when it is 4 to 12 letters or digits.
  - The Mac does not send `bye` or anything unasked to the presenter; on ICE failure it closes its side and waits for the page
    to join again. `joined` always starts a fresh connection; an `offer` on a live connection is a renegotiation (the page
    adds its video track when the presenter switches to a link).
  - `upload` takes PDFs only on this path (HTML decks play in the presenter's browser). Slide requests are answered in order
    on `slides`; an unknown slide gets an `error` on `control`.
  - No codec preference is set: H.264 arrives as a hardware-decoded pixel buffer, VP8/VP9 as I420 converted with vImage.
- Not verified: nothing was run against the live service (it was not deployed when this was built), no real browser,
  no Local Network permission behaviour, and whether the Zoom SDK's own copy of libwebrtc symbols clashes at launch.


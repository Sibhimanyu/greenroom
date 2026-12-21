# The hop device (H1 to H12)

Owner, 2026-12-18: the Projector can show on the host's Mac, or, when the HDMI cable does not reach the Mac, on a **hop
device**: a laptop in the room, plugged into the room screen, that shows the Projector's picture. One hop device per
session, at most. Companion to `stage-webrtc.md` (the knock and allow machinery, S12; the Projector edge cases, S27) and
`stage-mode.md` (the Projector, S10.8).

## What people see

- **H12 (owner, 2026-12-18) Room screen: one three-way choice.** The card is titled **Room screen**: **Presenter's laptop** | **This Mac** | **Hop device**
  (`HopRules.Place`), with one plain line under it. It decides the presenter's flow, so there is never doubt.
  - *Presenter's laptop* (the default for a new user): the old guided flow (HDMI, extend, allow, share, full screen). The Projector is off, the Mac only
    records, `caps.projector` is false. A Projector window opened by hand (a layout, the Views menu) moves the choice to This Mac
    (`RoomScreenChoice.placeWhenWindowOpens`).
  - *This Mac*: choosing it opens the Projector window at once when an extended second display is there. Presenters get the share-only flow.
    With no display the card says "No second screen found." (or "Set the screen to extended, not mirrored.") under the chosen option; the radio already offers the hop device.
    **Decision:** while This Mac is chosen but nothing shows, `caps` still says `projector:true`, with `reason:"noDisplay"` (or `"off"` when the host hid
    the window), so the page keeps the share-only flow and its calm note "The audience screen isn't showing right now. Keep sharing." (S27 E2); a presenter is
    never sent to HDMI steps unexpectedly. The same holds for a hop device not yet let in (`RoomScreenChoice.capsFacts`).
  - *Hop device*: as H1 to H11.
  - The choice is remembered per Mac (UserDefaults `roomScreenPlace`, excluded from settings transfer); a restored hop device starts waiting for its page.
  - The bar's old Projector button is now "Audience screen: ...": This Mac is a plain show / hide (`Audience screen: this Mac . on . <display>` / off); with no
    display, the laptop or a hop device it is a quiet status label (`ProjectorButton.isLabel`), never a faded dead button ("Audience screen: presenter's laptop",
    "Audience screen: hop device . live"). Compact titles for narrow bars.
  - Switching mid-session follows S27: the presenter's share is never stopped; the page debounces 2 s; to Presenter's laptop while someone is live share-only
    they are told the room screen is off (`reason:"off"` line) and the recording still gets their screen. Leaving Hop device ends its page ("ended").
  - Pure rules: `RoomScreenChoice` (`RoomScreenChoiceTests`), `HopRules.Place`.
- **H1** In the Stage console's sidebar there is a **Projector** card with a choice: **On this Mac** (the Projector window, as
  always, opened with the Projector button in the bar) or **On a hop device**. Never both at once. A new session starts on
  this Mac: the choice is not remembered, so an old pairing never surprises anyone.
- **H2** Choosing **On a hop device** closes the Projector window (and no layout opens it again while the choice stands),
  disables the Projector button in the bar ("Audience screen: hop device ..."; its help says to change it in the card), and shows
  the card's hop part: the state, **Link and QR...** (the usual scan-to-join sheet, with the link `<service>/hop/#<team code>`),
  a knock to Allow, and a quiet **Remove**.
- **H3** On the laptop at the room screen the person opens the link (or types the address and code): `/hop/`, a page in any modern
  desktop browser (Chrome, Edge, Firefox, Safari; Windows too), nothing to install. The code from the link is carried in the
  address after the `#`; the page shows "Show the audience screen here" with **Ask to show it** (the code is typed when the link has none).
  A phone or an old browser is told to use a laptop.
- **H4** The host sees the knock **labelled "Hop device wants to project"**, with the browser line under it ("Chrome 131 on
  Windows"), in the Projector card and in the QR sheet, with Allow and Decline like a presenter's. A hop knock never shows in
  the Presenter card or the Presenter dock button, and one that arrives while the Projector is on this Mac is declined at once.
- **H5** Once allowed, the Mac sends the **full Projector picture** (what the Projector window draws: the presenter's screen or
  slides, question cards, the join card, aspect-fit on black, 1920 by 1080) to the page over WebRTC on the same Wi-Fi. The page
  shows it on a black stage, fitted, **no cursor**, with a **Go full screen** button (a browser needs a click; the F key does it
  too). The button goes away in full screen. About half a second of delay is fine and expected.
- **H6** The Projector counts as open while a hop device is paired (so the Mac draws the cards, `projector: true` goes to the
  presenter page, the program has its Projector viewer), even through a blip: the cards never flip owners on every hiccup.

## Edge cases

- **H7 Drops.** The hop page that loses its link shows **Reconnecting...** over the last picture (dimmed) and reconnects by
  itself (rejoin with its token, no knock; backoff 0.5 s doubling to 5 s). The Mac's console says **Hop device offline** ("It
  reconnects by itself. The recording is not affected."). The recording never depends on the hop device: the renderer only reads
  the program, as the window's does, and stops when the link is down.
- **H8 Watchdog.** The Mac sends `{"type":"beat"}` on `control` every 2 s; the page counts the link dead after 7 s of silence
  (and after ICE `failed`, `closed` or 4 s of `disconnected`), so a Mac that changed network (S22) or a Wi-Fi that roamed is caught
  even when the connection state never says so.
- **H9 A second hop device replaces the first.** Allowing a second knock gives the service one `hop` slot: the old page hears
  `bye` `replaced` and shows **"Another hop device took over"**; its token is dead.
- **H10 Switching back or ending.** **On this Mac** (or the session ending, or New code for a new session) ends the hop page with
  a clear ended state, never a setup screen: `ended` is "The audience screen is back on the host's Mac", `closed` is "The session ended",
  `rotated` is "The host started a new session", `removed` (the host's Remove) is "The host removed this device", `replaced` as H9.
  The page then shows no picture and leaves full screen.
- **H11 The service restarts** (S26). The Mac makes the room again under the same code; the hop page knocks again by itself for
  90 s (like a presenter's page). **The host presses Allow once more** (a restart forgets who was let in). Untested on real hardware.
- **H12 The presenter is unaffected.** A presenter and a hop device are in the room at once with separate tokens; replacing or
  removing one never touches the other. The presenter's share is never stopped by the Projector's place changing (S27).

## How it works (and why this way)

**One road, the video track.** The Mac already runs libwebrtc (stasel/WebRTC 159, `PresenterPeer`) and has the Projector's
frames as pixel buffers (`ProjectorRenderer.onFrame`). Sending them is a normal video track: a `RTCVideoSource` (screencast mode:
slides keep their size and give up frames when the link is short) fed with `RTCCVPixelBuffer` frames, capped at 30 a second,
8 Mbps. No JPEG or WebCodecs data path (the presenter's S15 road exists because a browser CANNOT send steady H.264 over a track;
the Mac can, and the browser plays a track natively, with hardware decoding and no code of ours). The page offers a **receive-only
video line** and a data channel `control`, with H.264 first in its codec list (the Mac encodes H.264 in hardware); the Mac answers,
adds its track to that line (libwebrtc reuses it, so the answer says send-only) and sets the bitrate cap.

**One room, one signalling path.** The hop device is a role beside the presenter in `appsail/stage.js`, not a second service:

| What | How |
|---|---|
| Knock | `POST /api/stage/join {presenterCode, kind:"hop", browser}`; the knock is stored with `kind:"hop"` and reaches the Mac as `knock` with `data.kind:"hop"` and `from:"hop"`. Presenter knocks are shaped as before. |
| Allow | `POST /api/stage/<code>/admit` (unchanged): a hop knock fills the `hop` slot (`hopHash`), a presenter's fills the presenter's. Replacing the hop device sends it `bye` `replaced`. |
| Signals | The page uses `?role=hop&t=<token>` on `stream` and `signals`, and `to:"host"` on `signal`. The Mac's go out `to:"hop"`; the hop page's reach the Mac stamped `from:"hop"` (a presenter's carry no `from`). `S.canSend(from, to)` is the rule: the host talks to either, each of them only to the host. |
| Ending | `POST /api/stage/<code>/kick {role:"hop", reason:"removed"|"ended"}` (X-Host-Key): the page hears `bye` with that reason. The room closing or rotating tells it `closed` / `rotated`. |
| Resume | A reload or a reconnect joins with `{kind:"hop", presenterToken}` and does not knock; the Mac hears `joined` from `hop` and starts a new peer. |

**Mac pieces** (all in `App/Presentation/` unless said): `HopRules.swift` (pure, tested `HopRulesTests`: the place, the link state
machine `off / waiting / connecting / live / offline`, the words, the frame cap, the control words), `HopPeer.swift` (the one
libwebrtc connection: answer, send track, `control`, beat), `HopProjector.swift` (`@MainActor`, `.shared`: the choice, the peer, and
the `ProjectorRenderer` that runs only while the link is live; `RoomScreen.setProgram` hands it the same program), `PresenterRTC`
(routes `from:"hop"` signals, sends `to:"hop"`, `kick` for Remove and Switch back, declines a hop knock when the Projector is on
this Mac), `RoomScreen.place` / `toggleOnSecondDisplay` (refuse while `HopProjector.blocksWindow`), the console's Projector card
(`StageConsoleView.projectorSection`) and `QuestionsRules.TeamLinkRole.hop` (the QR sheet; not in `allCases`, so the code banner keeps
its two buttons).

**Page** (`server/short-link/site/hop/`): the stable bootstrap `index.html`, `shell.html`, `hop.css`, `rules.js` (pure, tested by
`server/questions/test/hop.test.js`) and `hop.js`. `scripts/appsail-site.sh` copies the whole site folder, so `/hop/` ships with it
(`static-rules.js` `DIRS` lists it so `/hop` gets its slash). Localhost demo: `/hop/#demo` (the live picture, a canvas stream in the real
video element), `#demo-code`, `-start`, `-knock`, `-connecting`, `-reconnecting`, `-ended`, `-taken`, `-removed`, `-closed`; never on any other host.

## Getting the first picture (H13 to H16, 2026-12-19, live bug)

Live bug: the page sat on "Connecting to the Mac…" although ICE connected and the control channel opened. Causes found and fixed:
the page's only way out was the `<video>` element's `playing` event, while the whole stage was `display:none` (a hidden video is not
played by Chrome); the Mac sent frames only as they were drawn, so a still picture sent before the link was up never came again;
and the Mac relied on libwebrtc's track-reuse rule to bind the track to the page's receive-only line.

- **H13 Frames keep flowing.** The Mac keeps the newest Projector frame and sends it again when nothing was sent for 1 s
  (`HopRules.keepAliveEvery`, a 0.5 s tick), so a still picture or the waiting card always reaches a page that connected late. The
  moment ICE connects the last frame goes out at once. The 30 fps cap stays.
- **H14 The page never waits blind.** The video line is chosen explicitly on the Mac: the offer's video transceiver gets the track and
  `sendOnly` before the answer is made (a new line only if the offer had none, and it is logged). The page's stage is laid out but
  transparent while hidden (`#stage[hidden]`, never `display:none`). A picture counts on `playing`, `loadeddata`, `resize` or a video-frame
  callback with a real size. When the control channel opens the page says "Connected. Waiting for the picture…"; no picture after 6 s
  (and again at 10.5 s) sends `{"type":"frame"}` on `control` and the Mac sends its last frame again; after 15 s the page makes a new
  connection (`Rules.pictureStep`). While waiting, the console gets a `greenroom hop: …` line every 3 s from `getStats()`: packets, frames
  received, frames decoded, codec, decoder, the video element's state, and what it means (`Rules.pictureDiagnosis`).
- **H15 The Mac logs what it sends.** Every 6 s while connected: `Hop device: sent 1920x1080@fps kbps, encoded N frames, fed N (kept, cap-dropped), codec, encoder, limited by …`
  (`NO FRAME ENCODED YET` when none), and once in the answer: `answer: video line mid … set to send-only`.
- **H16 One peer per offer.** Every offer from the page gets a fresh peer (a rejoining page makes a new connection; a second offer on an
  answered peer would be a renegotiation it never means). A `joined` that arrives after the page's offer is ignored, not allowed to tear
  the peer down (`HopRules.joinedAction`).

## Not in this round

- Sound. The hop device shows the picture only; the room's sound is whatever the room already uses.
- More than one hop device, or a hop device AND the window at once (H1).
- A relay for networks where the Mac and the laptop are not on the same Wi-Fi (same as the presenter, S11.2).
- Showing the hop device's own state to the co-host page.

## Status

| | |
|---|---|
| H1 to H6 | Built; Mac side builds and its rules are tested; the page is checked in localhost demo states (screenshots kept outside the repo). |
| H7, H8 | Built on both sides; **untested on a real network drop**. |
| H9 | Built and tested on the service. |
| H10 | Built; the service side tested; **untested with a real Mac switching back**. |
| H11 | Built by reuse of the presenter's restart handling; **untested**. |
| H13 to H16 | Built; rules tested (Swift and node); **not yet seen on real hardware** (the fix for the live "Connecting" hang). |
| The picture | **Never run on real hardware**: the track, the 30 fps cap, 8 Mbps, H.264 negotiation with Windows browsers and the full-screen look on a real room screen have not been seen. |

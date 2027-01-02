# Live: the page and the laptop

What a crew member's browser and a lab laptop's agent say to each other in a live session (docs/specs/lab-crew.md CR18, CR31, CR34). The server's half is
`server/lab/API-live.md`: who is in a session, who has control, and the small messages that introduce the two. The page's half is built
(`server/lab/web/live/live-link.js`, `live-input.js`), and so is the agent's (`src/agent_live.rs`, `src/live/`; tested end to end by `tests/live.rs`).
What the agent added or settled is in section 6.

`protocol-examples/` holds a good and a bad one of each message; change it with this file.

The page hides what a person may not do. **The laptop is what enforces it.**

## 1. Setting up

1. The page makes one ECDSA P-256 certificate per visit and one connection per laptop, with no ICE servers (same network only). Every attempt has a new
   `conn` (32 hex).
2. It asks `POST /api/labs/live/:session/permit {laptop, fingerprint}` for that certificate.
3. It sends `POST …/signal {laptop, conn, kind: "offer", data}`. The laptop receives it in the `signals` of `POST /api/labs/agent/live`, with the
   sender's `person` id, and acknowledges it in the next call's `got`.
4. The laptop answers with `POST /api/labs/agent/signal {laptop, session, person, conn, kind: "answer", data}`.
5. No trickle from the page: the offer holds its candidates (gathering is waited for, at most 1.5 s; they are mDNS `.local` names, which the laptop may
   not be able to resolve). The laptop must put its real addresses, on one UDP port, in the answer. It may send more later as `kind: "address"`.
6. The browser connects to the laptop's addresses; the laptop learns the browser's from the checks that arrive.

`data` of an offer, at most 8000 characters (section 6 has what was measured):

```json
{"v": 1, "permit": "<payload>.<signature>", "sdp": "v=0\r\n…"}
```

`data` of an answer, or a refusal:

```json
{"v": 1, "sdp": "v=0\r\n…", "sig": "<base64 DER ECDSA>"}
{"v": 1, "refused": "permit"}
```

`data` of an address: an `RTCIceCandidateInit`, `{"candidate": "candidate:…", "sdpMid": "0", "sdpMLineIndex": 0}`.

**Before answering, the laptop checks** (API-live.md "Signed permissions"): the permit's signature against its pinned key; `laptop` is itself; `session` is
the one it is in; `exp` not passed; `person` is the signal's `person` and is in `crew` with that `role`; and, once DTLS is up, that `fp` is the
certificate the browser actually connected with. Any failure: refuse, or close.

**The laptop signs its answer** with the key it joined with (the one it signs its server calls with), ECDSA P-256 over SHA-256, DER, over the UTF-8 text

```
greenroom-lab-answer-v1\n<session>\n<laptop>\n<conn>\n<sdp of the answer>
```

The page gets the public key from the snapshot (`laptops[].key`, SPKI DER in base64, the key the laptop joined with) and refuses an answer without a good `sig`.

A laptop has at most one connection per `(person, conn)`; a new `conn` from the same person and browser tab does not close others (another tab is allowed).

## 2. Media

The offer's lines, in this order:

| mid | from | kind | what |
|---|---|---|---|
| 0 | laptop | video H.264 | the screen, without the laptop's own overlay (the strokes) |
| 1 | laptop | video H.264 | the camera |
| 2 | laptop | audio Opus | the laptop's microphone |
| 3 | page | audio Opus | hold to talk; silent until `talk.on` |

The agent finds its lines by these numbers (`mid` 0 to 3), which is what a browser gives them in this order.

H.264 is the helper's own stream, packetization-mode 1, not encoded twice. Frames are paced, the bitrate follows the estimate (RTCP), and a key frame is
sent on a PLI and on `keyframe`. A line the laptop has nothing for sends nothing: the page then shows no camera picture. The page's buffer starts at 0 and
grows to 200 ms while frames are lost or freeze.

## 3. Channels

Both are made by the page. Each message is one JSON object of at most 16 KB with a `type`.

| label | options | carries |
|---|---|---|
| `pointer` | `ordered: false, maxRetransmits: 0` | `control.move` and `pointer.move` only |
| `keys` | ordered, reliable | everything else, both ways |

Every message **from the page** also has `n`, which counts up by one per channel and connection, and `at`, the page's own milliseconds
(`performance.now()`, rounded). The examples leave them out after the first.

### Late input

Reliable messages can arrive over a second late. For each connection the laptop keeps `offset = min(arrival − at)` over the last 30 s and computes
`lateness = arrival − at − offset`.

- `control.move` or `pointer.move` with an `n` lower than the newest seen on `pointer`: drop.
- A `pointer.move` or `pointer.click` more than **500 ms** late: drop (no answer).
- A `control.click` down, a `control.key` down, a `control.move` or a `control.scroll` more than **500 ms** late: drop, and answer `denied` with `late`.
- **A release is never dropped** (click up, key up, `control.release_all`), however late.

### Page to laptop

| message | who may | what the laptop does |
|---|---|---|
| `{"type":"permit","permit":"…","n":12,"at":60412}` | anyone connected | checks it as at the start and moves the connection's expiry. Sent about every 60 s |
| `{"type":"streams","screen":true,"camera":true,"sound":true,"max":1920}` | anyone | what to send: `max` is the screen's longest side. `false`: stop that line. A tile nobody has open asks for `camera:false, sound:false, max:640` |
| `{"type":"keyframe","stream":"screen"}` | anyone | sends a key frame (at most one a second) |
| `{"type":"control.click","x":0.5,"y":0.25,"button":"left","action":"down","modifiers":["shift"]}` | the controller | as PROTOCOL.md 6.8; `action` is `down` or `up`; `modifiers` are those held |
| `{"type":"control.move","x":0.51,"y":0.26}` | the controller | pointer; a drag while a button is down |
| `{"type":"control.scroll","x":0.5,"y":0.5,"dx":0,"dy":-3}` | the controller | lines, `+dy` down, at most 20 each way |
| `{"type":"control.key","key":"Return","down":true,"modifiers":["shift"]}` | the controller | key names of PROTOCOL.md 6.7; a repeated `down` is a key repeat. Modifier keys are never sent by themselves: apply `modifiers` |
| `{"type":"control.hold","keys":["a"],"buttons":["left"]}` | the controller | every 250 ms while anything is held: all that is still down |
| `{"type":"control.release_all"}` | the controller | lets go of every key and button this connection holds |
| `{"type":"pointer.move","x":0.51,"y":0.26}` | host, operator | **Point** (CR45, only with `point`): a dot on the laptop's screen, PROTOCOL.md 6.18. On the `pointer` channel, at most 30 a second, newest only, nothing while the cursor rests or is off the picture |
| `{"type":"pointer.click","x":0.51,"y":0.26}` | host, operator | a ripple there; on `keys` |
| `{"type":"pointer.hide"}` | host, operator | takes the dot away at once; on `keys` |
| `{"type":"mark.begin","id":"…32 hex","tool":"pen","color":"#B42318","points":[{"x":0.1,"y":0.2}]}` | host, operator | PROTOCOL.md 6.4; drawn on the laptop's overlay |
| `{"type":"mark.points","id":"…","points":[{"x":0.12,"y":0.21}]}` | host, operator | at most 4096 points |
| `{"type":"mark.end","id":"…"}` | host, operator | |
| `{"type":"mark.erase","id":"…"}` | host, operator | removes that one stroke, the page's Undo (only with `undo`) |
| `{"type":"mark.clear"}` | host, operator | removes all strokes |
| `{"type":"device.set_volume","level":0.5,"muted":false}` | host, operator | PROTOCOL.md 6.13; answered by `device.levels` |
| `{"type":"device.set_brightness","level":0.8}` | host, operator | the same |
| `{"type":"talk.on"}` / `{"type":"talk.off"}` | the talker | opens or closes the speaker path for mid 3 |
| `{"type":"identify"}` | host, operator | shows which laptop this is (PROTOCOL.md 6.10; only with `identify`) |
| `{"type":"device.set_bluetooth","on":false}` | host, operator | PROTOCOL.md 6.13; only when `device.levels` had `bluetooth`. Ask before turning off |
| `{"type":"command","request_id":"w1","name":"power.mode","mode":"low"}` | host, operator | PROTOCOL.md 6.14, one of `ready.commands` (below); answered by `command.result` |
| `{"type":"heat","on":true}` | host, operator, moderator | **Live heatmap** (CR47, only with `heat`): send the tester's clicks and pointer, or stop |
| `{"type":"calibrate"}` | host, operator | runs eye calibration on the laptop (only offered with the `calibrate` capability) |
| `{"type":"permission.ask","permission":"camera"}` | host, operator | `screen`, `camera`, `mic`, `accessibility` or `input` (the last two from 0.1.15): the laptop asks its own person (only with `ask`). Nothing else asks: a session brings up no question by itself (PROTOCOL.md 6.19) |

`x`, `y` are 0 to 1 of the screen picture, from the top left. Pointing needs no control, moves no cursor and clicks
nothing, and is not part of the recording or of what is kept of the tester. The dot goes 1 s after the last message;
the laptop also takes it away when that connection closes, its person's role changes, or nothing has pointed for 3 s.
At most 60 pointer messages a second are obeyed. There is no `control.start` or `control.end` on this connection: who may send input is the
server's `control`, which the laptop reads each second.

### Laptop to page (all on `keys`)

| message | when |
|---|---|
| `{"type":"ready","caps":["draw","undo","point","calibrate","ask","identify","heat"],"commands":["power.mode","apps.list"]}` | once the channel opens. The page offers only what is listed |
| `{"type":"state","screen":"ok","browser":"ok","camera":"denied","mic":"ok","speaking":false}` | after `ready` and on every change. Each of `screen`, `browser` (the test website is open), `camera`, `mic`: `"ok"`, `"denied"`, `"missing"`; leave out what is unknown. `speaking`: the tester is talking now |
| `{"type":"device.levels","volume":0.5,"muted":false,"brightness":0.8}` | to the host and operators: after `ready` and on every change. A value with no control is left out; with none at all, only after some were sent. The page shows a slider only for a value it was sent |
| `{"type":"command.result",…}`, `{"type":"test.progress",…}` | to the connection that sent the command (PROTOCOL.md 6.14, 6.16) |
| `{"type":"device.info",…}` | to the host and operators: after `ready` and on every change (PROTOCOL.md 6.15, without `mac`, `interface`, `controller`) |
| `{"type":"heat.…"}` | only after `heat` on (below) |
| `{"type":"alive"}` | every second |
| `{"type":"denied","of":"control.key","reason":"control"}` | a message was not obeyed: `role`, `control` (not yours), `late`. At most one a second |
| `{"type":"bye","reason":"permit_expired"}` | before closing: `permit_expired`, `role`, `removed`, `session_over` |

The lobby's checks show only what `state` says.

### Commands (CR47)

`ready.commands` lists the `command` names this connection may send and this laptop can carry out, of: `power.lock`,
`power.sleep`, `power.restart`, `power.mode`, `power.display_wake`, `display.appearance`, `display.night_shift`, `focus.dnd`,
`audio.list_outputs`, `audio.set_output`, `audio.set_input_volume`, `apps.list`, `apps.open`, `apps.open_url`,
`test.prepare`, `test.finish`. It is empty for a moderator. Arguments, results, codes, `confirm` (restart) and rate limits
are those of PROTOCOL.md 6.14. Anything else answers `command.result` with `unsupported`. `power.sleep` and
`power.restart` are refused (`busy`) while the laptop records; the page asks its person first.

Wi-Fi name: `device.info.wifi.ssid`, absent when macOS will not say it. Dark mode and Night Shift: `appearance`,
`night_shift`. Microphone level: `input_volume`. Play through: `audio.list_outputs` and `audio.set_output`. Battery:
`battery_percent`, `charging`, `power_mode`, `power_modes`. Do Not Disturb cannot be read and is listed only on a Mac
that has the two shortcuts of PROTOCOL.md 6.14.

### Live heatmap (CR47)

Only with `heat`, and only after this connection sent `heat` on. Positions are 0 to 1 of the screen from the top left;
times are milliseconds since this tester began. Nothing else is ever in these messages: no keys, text, addresses, names
of things clicked or window titles. What the crew does while controlling is left out.

| message | when |
|---|---|
| `{"type":"heat.state","input":"ok"}` | first, and on change. `"blocked"`: the laptop may not read input (macOS: Input Monitoring is off), so there are no clicks or pointer; say so |
| `{"type":"heat.sum","t":93000,"grid":[48,27],"pointer":[[50,3],[51,7]]}` | once, then: where the pointer has been since this tester began, as `[cell, count]` with `cell = row*48 + column`, one count per sample, only cells with any |
| `{"type":"heat.sum.clicks","t":93000,"clicks":[[0.51,0.26,81200]]}` | with it: the clicks so far as `[x, y, t]`, the newest 500 |
| `{"type":"heat.point","t":93100,"x":0.52,"y":0.27}` | live, at most 10 a second |
| `{"type":"heat.click","t":93150,"x":0.52,"y":0.27}` | live |
| `{"type":"heat.reset"}` | Next tester: forget everything shown; times start again at 0 |

The page keeps "Last 30 seconds" from `t`; "Since the start" is the sums plus what arrives live. The laptop keeps the sums
in memory only, for the session's current tester, and drops them at Next tester and at the end of the session. They hold
what happened while the laptop was being watched or recorded.

### The Mac app (CR39 step 2)

A linked Mac in the same session speaks these same messages over its own TLS control connection and takes its pictures
there (`PROTOCOL.md` 18), with a `mac` permit where a page has a `permit`. Everything below holds for it unchanged. It
counts towards the laptop's 16 connections and 3 a person.

## 4. Roles, and letting go

- Input is obeyed only from the connection whose `person` is `control`; sound is played only from `talk`; `mark.*`, `pointer.*`, `device.set_*`, `command`, `identify`, `calibrate` and `permission.ask` only from
  `host` and `operator`. A moderator can watch and talk.
- **The laptop releases every held key and button** of a connection when: no `control.hold` for 1 s while something is held; either channel closes; the
  connection fails or disconnects; `control` changes; the person leaves `crew` or changes role; the permit runs out; the session ends.
- A new role, or gone from `crew`: send `bye`, close. The page connects again with a new `conn` if it is still crew.
- The permit's `exp` passed with no newer one: `bye`, close.
- The tester's own input always works, and nothing here can prevent the tester ending the session.

## 5. Errors, on each side

| what happens | page | laptop |
|---|---|---|
| no answer in 20 s | "has not answered"; tries again with a new `conn` (1, 2, 4, 8, then every 15 s) | |
| answer, but no connection in 15 s, or ICE `failed` before it was ever on | "This browser and the laptop can't reach each other on this network" | drops the half-open connection after 20 s |
| `disconnected` for 5 s, `failed`, or `keys` closes | lets go, says the connection was lost, tries again | releases, closes |
| nothing for 3 s (`alive` missing) | shows that the picture stopped; keeps the connection | |
| refusal or `bye` | says it could not connect; tries again | |
| `/permit` answers 4xx | closes, says why | |
| a message it cannot read, or an unknown `type` | ignores it | ignores it |

Neither side writes input, text, the permit or the SDP to a log.

## 6. The agent, as built

**The connection.** str0m, ICE-lite, one UDP socket on port **8771** (bound at the first session) for every browser, the system's own crypto (no
OpenSSL, no aws-lc). Answers name the laptop's IPv4 addresses (not loopback or link-local); no `kind: "address"` is sent, and the page's are not
needed. At most **16 connections**, 3 for one person; the next gets `refused: "full"`. A connection not up in 20 s, disconnected for 5 s or silent for
15 s is dropped. Other refusals: `busy`, `permit`, `offer`, `network`.

**One owner of the capture.** A web session is refused (`busy`) while a paired Mac host's session, a lab's request or an update runs; a running preview
is ended. While a web session is on, a host's session, preview, update and power commands and the lab's requests are refused. A recording started at the
laptop (`grlab record`) stays, and the session watches the same capture.

**Bitrate: the recording first.** Browsers and the recording share the same encoded frames. The encoders follow the lowest estimate of the healthy
connections (500 kbit/s or more; 85 % of it, less 150 kbit/s), the camera giving way before the screen, never above normal. While a recording runs the
screen is never below **70 %** of its normal rate (2.45 Mbit/s at 1080p) and the camera never below normal: a browser that cannot take that loses
frames. With no recording the floors are 800 and 400 kbit/s. `streams.max` is not acted on: the laptop never scales a picture for one viewer.

**Channels.** `ready.caps` lists `draw`, `undo` and `calibrate` when the helper has an overlay, `ask` when it can ask for permissions, `microphone` always (a take can be made without it). Messages from the page
over 16 KB, or more than 16 keys or buttons held at once, are not obeyed. `state.speaking` comes from the Mac helper's microphone level; the Windows
helper does not send it (always `false`). Modifiers on a click are pressed around it.

**Recording without the microphone.** `"microphone": false` in the order (`server/lab/API-live.md`, `/record`; left out means `true`) records no microphone track. The capture keeps the microphone, so the crew can still listen, and the crew's voices are still saved on their own tracks (`PROTOCOL.md` 6.29). The laptop says it can do this with `microphone` in `ready.caps`, to browsers and to a Mac alike, and with `"microphone": 1` in `here`.

**Orders.** `record: false` in a poll answer is obeyed without an order (stopping is always safe); starting a take, the site and a new round come only
from a signed order for this laptop and session, newer than the last one. A session that is gone stops and saves its take. Nothing is put over the
tester's screen at the start or the end: the menu bar item says "Watched" or "Recording" (`indicator`, `PROTOCOL.md` section 9), never the tasks or the tester's label.

**Known limits.**

* An offer must fit 8000 characters with its permit. The page asks for one bundle (`bundlePolicy: "max-bundle"`), or Chrome repeats every address on all
  five lines: with loopback addresses added that was 7,957 characters before the permit, and is 6,069 with one bundle. A machine with very many network
  interfaces could still pass the limit; the page then says so.
* The page is not told when the laptop's helper refuses control (no Accessibility permission): there is no message for it.
* **Talk (CR50).** The speaker opens when Talk is pressed, and the server is asked four times a second whose turn it is. What is
  said meanwhile is held for up to 1.5 seconds and played once the turn is theirs; without a turn it is dropped, never played
  or recorded. The laptop keeps about 60 ms of voice waiting (120 ms on a bad network) and catches up by leaving out quiet,
  then by playing a little faster. A page should keep sending from the press and not wait for its own request for the turn.

**Asleep** (LA12). A laptop in a session is kept awake, display too. One that sleeps anyway (lid, Sleep, low battery)
says so first with `POST /api/labs/agent/asleep` (`PROTOCOL.md` section 14), so the session page can say "<name> went
to sleep". The session is not ended by it: on wake the laptop polls again and takes it up if the server still names it.

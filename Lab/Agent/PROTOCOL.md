# Greenroom Lab: wire contract

Protocol version **1**. The agent (`grlab`, Rust, this folder) is the server; the host (Swift, Greenroom Lab)
is the client. `src/client.rs` is a working reference host and `tests/loopback.rs` runs the whole contract
below, so when this text and the code disagree, the code in `src/protocol.rs`, `src/pairing.rs` and
`src/framing.rs` wins and this file has a bug.

Names used below: **host** = the control-room Mac; **agent** = `grlab` on a tester device; **helper** =
the Swift session helper on the tester device (section 9).

---

## 1. Network

| Thing | Value |
|---|---|
| Port | TCP **8770** by default (`grlab run --port`), advertised in Bonjour. Never 8742/8743 (the phone camera). |
| Network | The ordinary network the Macs are already on (the same Wi-Fi as everything else): the agent listens on all interfaces, nothing is pinned. Traffic is protected by the pinned mutual TLS of section 2, not by where it flows. Video shares that network with whatever the tester is testing. |
| Discovery | Bonjour `_greenroomlab._tcp` on every interface; the advert's addresses follow the Mac's. Announced again every minute, on waking and when the addresses change, with no goodbye first. |
| TXT record | exactly `id` (opaque 16 hex chars), `name` (display name, 60 chars max), `v` (protocol version, `1`), and `setup=1` only while one of the five permissions is not allowed (screen, camera, mic, accessibility, input; a PC has camera and mic switches only). Nothing else. |
| Instance / host name | `grlab-<first 8 of id>` / `grlab-<first 8 of id>.local.`. Never the machine's own name. |

Advertising proves only that a device exists. Every connection except pairing is refused without a paired key (the TLS handshake admits any certificate; the agent then answers `not_paired` on anything but the `pair` stream).

## 2. TLS

* **TLS 1.3 only**, mutual. Both sides present a self-signed certificate and both **pin by fingerprint**.
  There is no CA, no name check and no expiry check; the only trust anchor is the fingerprint.
* **Fingerprint** = SHA-256 of the DER certificate, lowercase hex, 64 characters. No colons.
* Key type: use **ECDSA P-256** (the agent's own is P-256). The agent verifies handshake signatures with ring
  (ECDSA P-256/P-384, Ed25519, RSA-PSS), so any of those works, but P-256 is what is tested.
* SNI: send any name; the reference host sends `grlab.greenroomlab.invalid`. The agent ignores it.
* The client **must** present a certificate. The host makes its identity once and keeps it, the way
  `App/WifiCam/WifiCamIdentity.swift` does (self-signed, kept on disk, imported to memory).
* **Agent pins the host**: the handshake succeeds only if the host certificate's fingerprint is in the agent's
  trust store, **or** a pairing window is open (then any certificate passes the handshake, and only the `pair`
  stream is served, see 4).
* **Host pins the agent**: after pairing, the host pins the agent's stored fingerprint in
  `sec_protocol_options_set_verify_block` (read the leaf certificate, SHA-256 it, compare). While pairing, the
  host accepts any certificate, records the fingerprint it saw, and lets the SPAKE2 exchange vouch for it (5).
* An unpaired or unpinned host is refused with a TLS alert. In TLS 1.3 the client's own handshake can complete
  before the server's rejection arrives, so a **refusal can show up as an error on the first read or write**
  after connecting. Treat any failure on the first message exchange as "refused / not paired".

## 3. Messages on the wire

Every message, in both directions, on every connection, is:

```
u32 big-endian N         length of kind + body (N >= 1, N <= 8 388 609)
u8  kind                 1 = text (UTF-8 JSON), 2 = binary
[N-1] body
```

Text bodies are one JSON object each with a `"type"` string. Binary bodies are WifiCamWire frames (8). The 8 MiB
bound is `WebSocketParser.maxMessageBytes`. A zero length, an oversize length or an unknown kind closes the connection.

JSON rules: unknown fields are ignored; an unknown or malformed `type` gets
`{"type":"error","code":"unknown_type",...}` (not fatal) on the control stream; invalid JSON gets `bad_message`.
Numbers are JSON numbers; all coordinates are `0.0 ... 1.0`; all clock values are **integer microseconds**.

## 4. Connections per device

The host opens one TLS connection per stream. **The first message on every connection is `open`** (host to agent):

```json
{"type":"open","v":1,"stream":"control","host_id":"3f9c...","host_name":"Control room A"}
{"type":"open","v":1,"stream":"screen","host_id":"3f9c...","host_name":"Control room A","session_id":"s1"}
```

| `stream` | Direction | Carries | Needs |
|---|---|---|---|
| `pair` | both | the pairing exchange (5) | an open pairing window |
| `control` | both | JSON control messages (6) | paired |
| `screen` | agent to host | H.264 frames of the whole display, plus `config` text | paired + a running session with `screen` |
| `camera` | agent to host | H.264 frames of the tester's camera | paired + session with `camera` |
| `mic` | agent to host | Opus blocks of the tester's mic | paired + session with `mic` |
| `sound` | agent to host | Opus blocks (stereo) of what the tester's Mac plays, never the helper's own talk-back | paired + session with `sound` (`system_audio`, 0.1.4+) |
| `talk` | host to agent | Opus blocks of the control room's voice | paired + a running session |

* `host_id` is the host's opaque id (any stable string up to 64 chars); `host_name` is shown in `grlab status` (60 chars).
* `v` must be `1`; otherwise `{"type":"error","code":"version","fatal":true}` and the agent closes.
* A host not in the trust store gets `error{code:"not_paired",fatal:true}` and a close (it can only get this far
  while a pairing window is open).
* Media/talk connections whose `session_id` is not the running session, or for a stream the session did not
  ask for, get `error{code:"no_session",fatal:true}` and a close.
* **One control connection per device.** The same host opening a second one replaces the first (the old one gets
  `error{code:"replaced",fatal:true}`); a different host gets `error{code:"busy",fatal:true}`. This keeps two control rooms from fighting over one tester.
* Up to **four devices** per host session: the host simply opens these connections to each device; the agent
  knows nothing about other devices.

Timeouts: TLS handshake 10 s; first message 5 s; each pairing step 10 s; any write 10 s (a peer that stopped reading).
Accepted sockets use TCP keepalive (idle 5 s, then every 2 s, 3 probes; 0.1.6+).

### Keep-alive and link loss

The host **must send `clock.ping` at least once a second** on the control stream (it needs them for the clock anyway).
If the agent receives nothing on the control stream for **5 s** it sends `error{code:"silent",fatal:true}`,
closes the connection and treats the host link as lost **as of the last message received**. A TCP close counts
the same, from the moment of the close. Section 7 says what link loss does.

## 5. Pairing

The usual way: the observer clicks **Pair** next to the found device in Greenroom Lab (`pair.request`, below). The agent opens a **5-minute**
window itself and has the session helper draw a **6-digit code** (digits `0-9`, leading zeros allowed) on the tester's screen
(`pairing.show`, section 9). The code is never sent to the host: the observer reads it off that screen and types it into the host's
*Pair a device* sheet. Fallback when no helper or display is available (`pair.failed no_display`): an admin runs `sudo grlab pair` on the
device, which opens the same window and prints the code in the terminal.

* **Three wrong tries close the window** (and void the code). Only one attempt runs at a time (`busy` otherwise),
  so tries cannot be raced. An attempt that is dropped half-way counts as a wrong try.
* A window a host asked for belongs to that host: another host's `pair.spake` is refused with `busy` and costs no try.
* Opening the window again (`pair.request` by the same host, or `grlab pair`) makes a new code and gives three new tries.
* The card hears each outcome (`pairing.update`, section 9): a wrong code shows "That didn't match. N tries left." on the same card, success
  shows a check and "Paired with <host>" for 1.5 s, and a closed window (third wrong try, `pair.cancel`, expiry) shows "Pairing closed" for 2 s; then the card leaves.

### Asking for a code (`pair.request`)

On a connection opened with `stream:"pair"` (TLS accepting any host certificate), the host's **first message** decides what the
connection is for: `pair.request`, `pair.cancel`, or `pair.spake` (the exchange below). Requests and cancels are short: one answer, then close.

```
H -> A  open {stream:"pair", host_id, host_name}
H -> A  {"type":"pair.request","host_name":"Control room A","host_fingerprint":"<host cert fp>"}
A -> H  {"type":"pair.waiting","expires_in_s":300}                       code is on the tester's screen
     or {"type":"pair.failed","reason":"no_display|busy|rate_limited|protocol","tries_left":0}
H -> A  {"type":"pair.cancel"}      (a new `pair` connection; no answer; the agent closes)
```

* `host_name` is what the card says ("Pairing with Control room A"); the agent strips control characters and cuts it to 60.
  `host_fingerprint` must equal the fingerprint the host presented in TLS (else `protocol`).
* `no_display`: no helper is connected (or it cannot draw), or `grlab pair` already opened a window: type the code from the terminal.
  `busy`: a window another host asked for is open, or this computer is in use (a session or a recording). `rate_limited`: see below.
* `pair.cancel` closes the window and hides the card, only for the host that asked. The 10-second cooldown then applies.
* **Limits** (`src/pairing.rs`, `RequestLimiter`): one open window at a time; no new request for **10 s** after a window closes
  (paired, third wrong try, cancel or expiry); at most **5 requests per minute** per peer address, served or not. Every request is
  logged by the agent. The same host may ask again while its own window is open (new code, new tries).
* Already paired hosts do not need any of this.
* **Before a host is known** its messages may be 16 KB at most, and one address may have 12 connections that have not yet
  sent `open` (32 in all); more are dropped at once.

### Message flow

All on a connection opened with `stream:"pair"`, TLS with the agent accepting any host certificate.
`b64` = standard base64 with padding. `fp` values are lowercase-hex SHA-256 fingerprints.

```
H -> A  open {stream:"pair", host_id, host_name}
H -> A  {"type":"pair.spake","spake":"<b64 of host SPAKE2 message>","fingerprint":"<host cert fp>"}
A -> H  {"type":"pair.spake","spake":"<b64 of agent SPAKE2 message>","fingerprint":"<agent cert fp>",
         "device_id":"<id>","name":"<name>"}
H -> A  {"type":"pair.confirm","mac":"<hex>"}
A -> H  {"type":"pair.confirm","mac":"<hex>"}          (only if the host's mac verified)
H -> A  {"type":"pair.done"}                           (only if the agent's mac verified)
A -> H  {"type":"pair.paired","device_id":"<id>"}      then the agent closes
```

Failure at any point after `open`: `{"type":"pair.failed","reason":"wrong_code|window_closed|expired|busy","tries_left":N}`
and a close. A wrong code reveals nothing but `tries_left`.

Each side checks that the `fingerprint` the other **claims** equals the one it **observed** in the TLS
handshake ("swap and confirm"); a mismatch aborts.

### The cryptography (must match `src/pairing.rs` exactly)

* **SPAKE2 over Ed25519**, the python-spake2 / magic-wormhole construction as implemented by the Rust crate
  `spake2` 0.4.0 (`Ed25519Group`). Host is side **A** (`start_a`), agent is side **B** (`start_b`).
  Password = the 6 ASCII code bytes. `idA` = `greenroom-lab/host`, `idB` = `greenroom-lab/agent` (ASCII, no NUL).
  The wire message is the crate's output: 33 bytes, a side byte (`0x41` for A, `0x42` for B) then a 32-byte point.
  `finish` returns a 32-byte key `K` (SHA-256 of the transcript, per the crate).
* **Confirmation MAC** = `HMAC-SHA256(K, label || lp(fp_host) || lp(fp_agent) || lp(msg_A) || lp(msg_B))`, hex.
  `lp(x)` = 4-byte big-endian length then the bytes. `fp_*` are the 64-character ASCII hex strings; `msg_A` and
  `msg_B` are the full 33-byte SPAKE2 messages. `fp_host` / `fp_agent` are each side's **observed** value, so a
  man in the middle (who presents different certificates on each leg) cannot make either MAC verify.
  Labels (ASCII): host's MAC `greenroom-lab/pair/confirm/host`, agent's MAC `greenroom-lab/pair/confirm/agent`.
* The host sends its confirmation first; the agent answers only after verifying it (so a wrong guess learns nothing about the agent's side).
* Compare MACs in constant time.

> **For the Swift host:** SPAKE2 on Ed25519 is not in CryptoKit (no point addition or scalar multiplication on arbitrary
> points) and the construction must match the Rust crate byte for byte, so the host links this code as a static library with
> a C ABI: `pairing-ffi/include/labpairing.h` + `target/universal/liblabpairing.a` (`pairing-ffi/build-universal.sh`), with the
> Swift wrapper `pairing-ffi/swift/LabPairingFFI.swift` (`LabPairingSession`). Host flow: `new(host, code)`, send `message`,
> `finish(agentMessage, hostFingerprint, agentFingerprint)` with the fingerprints the host observed in TLS, send `mac()`, check the
> agent's MAC with `verifyPeerMAC`, then send `pair.done`. See README.md.

### After success

* The agent stores `{fingerprint, id: host_id, name: host_name, paired_at}` in its trust store
  (`trust.json`, owner-only; a host with the same id or fingerprint is replaced).
* The host stores the agent's `{fingerprint, device_id, name}` in its trust store and pins it from now on.
* **Unpair** from either side: `grlab unpair <host>` removes the host and **cuts its live connections at once**
  (`error{code:"unpaired",fatal:true}` on control, media closed); the host's own removal just forgets the agent's fingerprint.

## 6. Control messages (`stream: "control"`)

Agent's first message after `open` is `hello`. Everything is JSON text. `->` host to agent, `<-` agent to host.

### 6.1 Connection

```json
<- {"type":"hello","v":1,"device_id":"913276a17af9ae91","name":"Lab Mac 1","os":"macos","agent_version":"0.1.0",
    "helper_connected":true,"session_id":null,"clock_us":48213377,
    "permissions":{"screen":true,"camera":true,"mic":true,"accessibility":false,"input":false}}
```

* `capabilities` (0.1.4+, also on `status`): what this device can do now: the command names of 6.14 (`permissions.ask` from 0.1.5), `preview`, `system_audio`, `pointer`, `bluetooth` (6.13), `capture.autoresume` (0.1.6+, 6.20), `network.keepalive` (0.1.6+, 6.21), `network.lock` (0.1.10+, 6.21) and `network.control` (0.1.10+, 6.22). Left out while empty
  (no helper yet); a `status` follows when the helper has said. A host fades what is not listed.
* A second host's `error{code:"busy"}` also carries `holder`, the name of the host that holds the device.
* `session_id` non-null: a session is already running (the host reconnected); resume by opening media streams for it.
* `clock_us`: the agent's monotonic clock now, a rough first offset sample.
* `permissions`: what macOS has allowed the helper (6.12). Left out until the helper has reported it, and by agents older than 0.1.1.

```json
<- {"type":"status","helper_connected":true,"session_id":"s1"}
<- {"type":"error","code":"busy","message":"...","fatal":true}
```

`status` is pushed when the helper connects or disconnects and when the permissions change; it carries the same `permissions` object as `hello`. `error.fatal=true` means the agent closes next.
Codes: `version`, `not_paired`, `unpaired`, `busy`, `replaced`, `silent`, `expected_open`, `bad_message`,
`unknown_type`, `invalid` (field out of range; message says which), `no_session`, `session_active`,
`helper_unavailable`.

### 6.2 Clock

```json
-> {"type":"clock.ping","id":7,"t1":1000200}
<- {"type":"clock.pong","id":7,"t1":1000200,"t2":48213900,"t3":48213912}
```

See section 10. The agent also accepts `clock.pong` (ignores it).

### 6.3 Session

```json
-> {"type":"session.start","session_id":"s1","screen":true,"camera":false,"mic":true,"fps":30,"max_dimension":1920}
<- {"type":"session.started","session_id":"s1","streams":["screen","mic","talk"],"t_agent_us":48300000}
-> {"type":"session.stop","session_id":"s1"}
<- {"type":"session.stopped","session_id":"s1","reason":"host_stopped"}
```

* `screen` default true, `camera` default false, `mic` default true. `fps` and `max_dimension` (longest side, px) are optional. `session_id`: 1 to 64 chars, chosen by the host.
* **The Mac's sound** (0.1.4+, capability `system_audio`): `"sound":true` (default false) also asks for what the tester's Mac plays, as
  its own `sound` stream; `session.started.streams` lists it when it will be sent. Ignored without the capability and in a preview. Send it only
  when `capabilities` lists `system_audio`. It is everything the Mac's apps play **except the helper's own sound** (`excludesCurrentProcessAudio`),
  so the control room's talk-back is never in it. It needs the same Screen Recording permission as the screen. Volume and mute on the tester's
  Mac are the Mac's own business; muting in the control room only silences the control room, the take still records the stream.
* Sending `session.start` again with the same id is answered again with `session.started` (idempotent); a different
  id while one runs is `session_active`.
* Errors: `helper_unavailable` (no helper connected); `busy` (the lab is restarting or resetting this device, section 14).
* `session.stopped.reason`: `host_stopped`, `host_link_lost`, `helper_lost`, `replaced`. It is also sent unprompted
  when the agent ends the session itself (10 s of host link loss: only if the host is somehow still connected).
* **Preview** (0.1.4+, capability `preview`): `"preview":true` asks for a glance at the screen, for a grid of machines.

  ```json
  -> {"type":"session.start","session_id":"p1","preview":true,"fps":3,"max_dimension":640}
  <- {"type":"session.started","session_id":"p1","streams":["screen","talk"],"t_agent_us":48300000}
  ```

  Screen only: `camera` and `mic` are ignored; `fps` defaults to 3 and is at most 5; `max_dimension` defaults to 640 and is at most 960.
  Nothing is logged (no input tap, and the agent drops any `input.event` or `control.started` during a preview), nothing of the helper's is
  drawn on the tester's screen, the set-up window stays available and nothing is kept on the device. macOS still shows its own screen
  recording indicator. Marks, `control.start` and control input, gaze and `clipboard.*` are refused (`no_session`). `talk.on|off` and the
  `talk` stream work (playback only: no echo cancellation, so the microphone is not opened).
  * A real `session.start` (any id) replaces a running preview: the host gets `session.stopped{reason:"replaced"}` for the preview, then
    `session.started`. So does a preview with another id. `preview:true` while a real session runs is `session_active`.
  * A preview ends at once when its host's link is lost, when the helper reconnects (ask again) and when `agent.update` is accepted.
  * Stopping a preview does not release keep-awake (6.14). Without the capability: `error{code:"unsupported"}`.
  * A host that does not send `preview` gets a normal session, with the input log, exactly as before. Send `preview` only when `capabilities` lists it.
* After `session.started`, open `screen` / `camera` / `mic` / `talk` connections with the same `session_id`.
* Stopping a session: stops capture, closes every media connection.

### 6.4 Marks (host draws on the tester's screen)

Coordinates are device-normalised: `0..1` across the captured display, origin top-left, y down. The helper draws them
on a click-through overlay that is excluded from the screen recording. Colour is `#RRGGBB`.

```json
-> {"type":"mark.begin","id":"m1","tool":"pen","color":"#FF3B30","points":[{"x":0.10,"y":0.20}]}
-> {"type":"mark.points","id":"m1","points":[{"x":0.12,"y":0.21},{"x":0.15,"y":0.25}]}
-> {"type":"mark.end","id":"m1"}
-> {"type":"mark.erase","id":"m1"}
-> {"type":"mark.clear"}
```

`tool`: `pointer` (a laser dot that follows the points and fades), `pen`, `highlighter`, `arrow`, `eraser`
(the `ScreenAnnotation.Tool` cases). `id`: 1 to 64 chars, unique per stroke. `mark.points` adds points to a stroke that is
still being drawn (at most 4096 points per message). `mark.erase` removes one stroke by id; `mark.clear` removes all.
Needs a running session. Points outside `0..1` are `invalid`. The agent forwards valid marks to the helper unchanged, in order, and does not reply.

### 6.18 Laser pointer (0.1.5+, capability `pointer`)

```json
-> {"type":"pointer.move","x":0.51,"y":0.26}
-> {"type":"pointer.click","x":0.51,"y":0.26}
-> {"type":"pointer.hide"}
```

The observer points at the tester's screen. `x`, `y` as marks (`0..1` of the captured display, origin top-left). The helper draws a
soft dot with a short trail on the same click-through overlay as marks (so it is excluded from the screen recording), a ripple for
`pointer.click`, and takes the dot away 1 s after the last message (`pointer.hide`: at once). It **never** moves the tester's cursor
and never clicks. The host sends `pointer.move` at most 30 times a second, keeping only the newest position, and sends nothing while
the observer's cursor rests or is off the picture. Needs a running session (not a preview); no reply. Send only when `capabilities`
lists `pointer`. The host logs `pointer.on|off|click` itself and keeps the positions beside the take for its player.

### 6.6 Talk-back

```json
-> {"type":"talk.on"}
-> {"type":"talk.off"}
```

`talk.on` opens the speaker path in the helper; the audio itself travels on the `talk` stream (8). After `talk.off` the
helper keeps the path open for 8 s (queued audio plays out, the next press starts at once). A muted or zero-volume
output is reported as `speaker` unavailable with the reason. The host
logs `talk.start`/`talk.end` itself; the agent does not echo them.

### 6.7 Take control

```json
-> {"type":"control.start","control_id":"c1"}
<- {"type":"control.started","control_id":"c1"}
<- {"type":"control.denied","control_id":"c1","reason":"accessibility_not_granted"}
-> {"type":"control.click","x":0.5,"y":0.25,"button":"left","action":"click"}
-> {"type":"control.move","x":0.51,"y":0.26}
-> {"type":"control.scroll","x":0.5,"y":0.5,"dx":0,"dy":-3}
-> {"type":"control.key","key":"Return","down":true,"modifiers":["shift"]}
-> {"type":"control.end","control_id":"c1"}
```

* `button`: `left|right|middle`; `action`: `down|up|click` (default `click`). `dx`/`dy`: lines (positive `dy` scrolls down).
* `key`: a platform-neutral name (`a`, `Return`, `Escape`, `ArrowLeft`, `F5`); `modifiers` from `shift`, `control`, `alt`, `command`.
* The helper owns the answer: it replies `control.started` or `control.denied` (macOS Accessibility permission). The
  host must wait for `control.started` before sending input, and the helper ignores input outside a `control.start`...`control.end` pair.
* A session end or link loss ends control. The host logs `control.start/click/end` itself.

**Dragging and double clicks.** A `control.move` while a button is down drags with it; on the Mac the helper posts the
button's drag event, with the modifiers held at the press and the same click count, and moves once more before a
release that is somewhere else. Presses of one button within the system's double-click time and 5 points count up
(2 is a double click, 3 selects a line); Windows counts them itself. Buttons still down when control ends are let go.

### 6.8 What the device reports

```json
<- {"type":"input.event","t":48999000,"kind":"click","x":0.40,"y":0.60,"button":"left"}
<- {"type":"input.event","t":49001500,"kind":"key","key":"Return","down":true,"modifiers":["command"]}
<- {"type":"device.connected","device":"screen","detail":"Built-in Retina Display"}
<- {"type":"device.lost","device":"camera","reason":"denied"}
```

* `input.event`: the tester's own clicks, keys, scrolls and moves, stamped `t` on the **agent clock** (microseconds).
  Keys carry the key name only, never typed text. `kind`: `click|key|scroll|move`. Feeds `T.<Device>.events.json`.
* `device.connected` / `device.lost`: `device` is one of `screen`, `camera`, `mic`, `sound`, `speaker`, `input`, `helper`.
  `reason` for a lost capture source: `denied` (OS permission missing), `unavailable`, `stopped`, or the helper's detail text.
  It is a sentence to show a person; `code` (6.20) is what to test.

### 6.10 Identify

```json
-> {"type":"identify","tester_label":"Tester 2"}
```

* The device shows a card with its own name (34 pt) and `tester_label` (up to 60 characters; may be empty) under it for 3 s, so the
  observer can tell which laptop is which. Needs no session, only a helper (`helper_unavailable` otherwise). Ignored while a calibration runs.

### 6.9 Gaze calibration (experimental)

```json
-> {"type":"gaze.calibrate","calibration_id":"g1","points":[{"x":0.1,"y":0.1},{"x":0.5,"y":0.1}],"dwell_ms":1500}
<- {"type":"gaze.calibrated","calibration_id":"g1","dots":[{"x":0.1,"y":0.1,"start":49001000,"end":50501000}],"completed":true}
```

* Needs a running session (the helper stamps on the agent clock). `points`: 1 to 25, each within `0..1`; `dwell_ms`: 500 to 5000.
  The agent forwards it to the helper unchanged and does not reply itself.
* The helper shows the dots one at a time on its overlay (large, high contrast, never in the screen capture), after a short
  lead-in, and answers with `gaze.calibrated`: for each dot, when it came up (`start`) and went (`end`), agent-clock
  microseconds. `completed` is false when the run was cut short (a new calibration, `session.stop`, link loss); `dots` then
  holds the ones that were shown. A second `gaze.calibrate` replaces a running one.
* What the tester sees: a card for 3 s counting 3-2-1 with "Esc to skip"; a 70 % black dim over the whole screen; one dot at a time
  (28 pt lime, deep-green ring, a white centre that shrinks over the dwell), each gliding in over 300 ms (the first 300 ms of its dwell);
  "4 of 9" at the bottom; then a "Thanks, all done." card for 1.2 s and the dim lifts. The intro (3 s) and a 0.6 s lead-in come before the
  first dot, so the host should wait `3.6 s + points x dwell + slack` for the answer. The standard order is the centre, the four
  corners (TL, TR, BR, BL), the four edge middles (T, R, B, L), each 8 % in from the edge; the helper shows the points it is sent.
* **Esc skips.** The helper hears Esc through its listen-only event tap (needs Input Monitoring) only while a calibration runs. It then
  lifts everything and sends, in this order, `gaze.skipped` and `gaze.calibrated` with `completed:false`:

```json
<- {"type":"gaze.skipped","calibration_id":"g1"}
```

* The host turns the times into take-clock milliseconds and logs one `gaze.calibration` event per dot (R44). The gaze estimate
  itself is made on the host after the take from the camera layer; nothing about it crosses this link.

### 6.11 Update on request

Nothing updates by itself: the host asks, after the person presses **Update**.

```json
-> {"type":"agent.update","version":"0.2.0",
    "url":"https://github.com/Sibhimanyu/greenroom/releases/download/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz",
    "sha256":"<64 hex, from the release's .sha256 asset>"}
<- {"type":"agent.update.progress","step":"downloading"}      then "checking", "installing", "restarting"
<- {"type":"agent.update.failed","reason":"A session is running on this device. Try again when it ends."}
```

* Only a paired host reaches the control stream (section 2). `reason` is a sentence for the person.
* Refused before anything is downloaded: `version` not `x.y.z`; `url` anything but that version's asset exactly; `sha256` not 64 hex; version not newer than the agent's own; a session is running; an update is already running; the agent is not the installed service (`run --loopback`). While an update runs, `session.start` gets `error{code:"updating"}`. An update the lab asked for (section 14) runs this same path; so an update is also refused while the lab is restarting or resetting the device.
* The agent downloads with `curl` (https only) into `<state dir>/update/` (root only), checks the SHA-256, unpacks, checks that the packaged `grlab --version` says `grlab <version>`, copies the installed binary and helper app to `.previous` there, writes `pending.json`, places the new files with the installer's own steps, starts the rollback watchdog, then `launchctl kickstart -k` for the helper and itself. The link drops; the host reconnects and reads the new `agent_version` in `hello`.
* **Rollback.** The watchdog is a one-shot LaunchDaemon (`com.sibhimanyu.greenroom.lab.update`) that runs the *previous* binary (`grlab update-watch`), and runs again at boot if the Mac went down mid-update. The new agent confirms itself after its first `hello` to a host, or after 10 s up, which removes `pending.json`, the previous files and the watchdog. If `pending.json` is still there after 30 s, the watchdog puts the previous files back, restarts both jobs, and the old agent reports `agent.update.failed` right after its next `hello`. A helper app that is broken on its own is not detected.
* After a reconnect during an update the agent repeats the current `agent.update.progress` after `hello`.
* An agent from before this message answers `error{code:"unknown_type"}`: it needs the install command once.
* **Windows** agents use only `version`: the host sends the Mac package's `url` and `sha256` to every device, so they are ignored, the address of `grlab-windows-<arch>-<version>.zip` is built by the agent and the checksum read from its `.sha256` asset. The version checks and the refusals are the same.

**Signed releases** (LA16). Beside each archive is `<archive>.sig`: base64 of an Ed25519 signature over the UTF-8 text
`greenroom-lab-release-v1\ngreenroom-lab-agent\n<platform>\n<version>\n<sha256 of the archive, lower-case hex>`,
`platform` one of `macos`, `windows-x86_64`, `windows-arm64`. The agent holds two public keys (`src/release_sig.rs`: the
one in use and a spare) and checks this after the checksum and before anything is unpacked or run, whoever asked: a
paired host, the lab or `grlab update`. Missing or wrong: `agent.update.failed` with "This update is not signed by
Greenroom Lab, so it was not installed.", the lab's `did` with reason `signature`, and the agent in use goes on. An
update never installs an older or the same version.

### 6.12 Set-up window on request

```json
-> {"type":"setup.show"}
```

The agent tells the helper (`setup.show`, section 9) to open its set-up window on the tester's screen. Refused with `error{code:"session_active"}` while a session runs (the window never opens over a test) and `helper_unavailable` without a helper. There is no success reply; progress shows as changes in `permissions`.

### 6.25 The session's Mac records it (capability `recording.state`)

The tester's menu bar says **Recording** when the Mac records the session from its end (CR35). The Mac says so; the
laptop cannot know otherwise.

```json
-> {"type":"recording.state","on":true,"screen":true,"camera":true,"mic":true,"sound":false}
-> {"type":"recording.state","on":false,"screen":false,"camera":false,"mic":false,"sound":false}
```

What the Mac app does:

1. Send it only when `hello` or the last `status` has `recording.state` in `capabilities`. Without it the agent is older:
   send nothing.
2. Send it on the **control stream** of the session, after `session.started`.
3. **When a recording starts** (and when one resumes after a pause): `on: true`, with `true` for each stream the Mac is
   writing to disk: `screen`, `camera`, `mic` (the tester's microphone), `sound` (what the tester's Mac plays). At least
   one must be `true`.
4. **When what is being recorded changes** (a stream added to or left out of the recording): `on: true` again with the
   new set. Each message replaces the last.
5. **When the recording stops or is paused**: `on: false`.
6. **After the control link is connected again** during a recording: send `on: true` again, once `hello` has arrived.
   The agent forgets it with the link.
7. Nothing to send when the session ends: the agent forgets it with the session.

There is no success answer. `error{code:"no_session"}`: this Mac has no session running (none, a preview, or another
Mac's). `error{code:"invalid"}`: `on` with no stream.

The agent accepts it only from the Mac whose session it is. While it is on, the item is the red dot and "Recording"; a
stream that is captured and not named is listed as seen but not recorded. A paired Mac that sends nothing gets no item,
as before; a lab's Mac that sends nothing is "Watched". No card, sound or notification.

### 6.26 Whose computer it is now

* A session is the Mac's that started it until it is over, also while that Mac's link is down (the 10 s of 7). Any other
  Mac's control stream is answered `error{code:"busy","holder":…}` and closed; only the session's Mac hears the tester.
* While a web session runs, or another Mac holds the laptop by permit (18), a Mac may only read: `clock.*`, `apps.list`
  and `audio.list_outputs`. Any other command is a `command.result` with `busy`; `agent.update` is
  `agent.update.failed`; any other message is `error{code:"session_active"}`.
* "In use" (a session that is not a preview, a recording, a web session, or a lab Mac's) stops the lab's requests,
  `agent.update`, `grlab update`, and restart, shut down, log out and sleep asked during a web or lab Mac session.

### 6.27 Who may send what

Every message, stream, command and capability names its senders in one place (`src/who.rs`, the command table in `src/control.rs`, and `src/live/rules.rs` for the web page). One that is not named is refused.

| From | Paired Mac | This Mac (`--this-mac`) |
|---|---|---|
| Clock, session, marks, pointer, setup.show, calibrate, web test, taken control | yes | yes |
| Commands `apps.list`, `apps.open`, `apps.open_url`, `permissions.ask` | yes | yes |
| Talk, identify, volume, brightness, Bluetooth, `recording.state`, the other commands | yes | no |
| `power.sleep`, `power.restart`, `power.log_out`, `power.shutdown`, `network.*`, `agent.update` | yes | no |
| What only the service or the helper says | no | no |

A refusal is `this_mac` on This Mac, and `unknown_type` for a message no Mac may send; a refused command answers with `command.result` carrying the same code. A Mac let in by a permit (18) is a member of a lab's session and follows `PROTOCOL-live.md` instead.

The web page's people: `host` and `operator` may send everything in `PROTOCOL-live.md`; `moderator` may talk, renew a permit and choose the pictures (`talk.on`, `permit`, `streams`, `keyframe`). Any other role is refused those too, with `denied` reason `role`. Letting go (`talk.off`, `control.release_all`, `control.hold`, a button or key up) is obeyed from anybody.

### 6.13 Volume, brightness and Bluetooth

```json
-> {"type":"device.set_volume","level":0.5,"muted":false}
-> {"type":"device.set_brightness","level":0.8}
-> {"type":"device.set_bluetooth","on":false}
<- {"type":"device.levels","volume":0.5,"muted":false,"brightness":0.8,"bluetooth":false}
```

* `level`, `volume`, `brightness` are 0...1. A set outside that range is `error{code:"invalid"}`.
* `volume` and `muted` are the default output device's; `brightness` is the built-in display's. A Mac without the control (external display only, lid closed, an output with no volume of its own) leaves the value out: `volume` and `muted` together, `brightness` alone.
* `bluetooth` is the Bluetooth controller's power (`true` is on); `device.set_bluetooth {on}` switches it. A device that cannot read it leaves the value out and does not list `bluetooth` in `helper.controls` (and so in `capabilities`); a host shows the switch only when both are there. macOS has no public API: the helper looks up IOBluetooth's `IOBluetoothPreference…ControllerPowerState` calls at run time. Windows uses `Windows.Devices.Radios`.
* The controller follows a Bluetooth switch a moment later, or not at all. The Mac helper says `device.levels` again about 2 s after a set, changed or not; the Windows helper says it at once.
* Turning Bluetooth off disconnects the device's Bluetooth keyboard, mouse and headphones.
* Sets need the helper, not a session (`error{code:"helper_unavailable"}` without it). There is no reply of their own: the change comes back as `device.levels`.
* The agent sends the latest `device.levels` right after `hello` and after `session.started`, and passes on every change (including ones made on the tester's Mac). If the helper disconnects, it sends an empty `device.levels` (no values) to a host that may have shown some.
* An older agent never sends `device.levels`, so a host shows controls only after receiving one.

### 6.14 Commands (0.1.4+)

One message asks for one thing; one `command.result` answers it. `name` is also the capability name in `capabilities`.

```json
-> {"type":"command","request_id":"r1","name":"apps.open","bundle_id":"com.apple.Safari"}
<- {"type":"command.result","request_id":"r1","name":"apps.open","ok":true}
<- {"type":"command.result","request_id":"r1","name":"apps.open","ok":false,"code":"not_found","reason":"That app is not installed."}
```

* `request_id`: 1 to 64 characters, chosen by the host (else `error{code:"invalid"}`, the one case without a result). `reason` is a sentence for the person.
* Commands need no session except `clipboard.*` (a real session) and `input.type_text` (take control, 6.7).
* If the helper disconnects no result comes: give up after 60 s (`test.*`: 5 minutes).

| `name` | arguments | result extras | run by |
|---|---|---|---|
| `power.lock` | | | helper (`SACLockScreenImmediate`, private) |
| `power.display_sleep` | | | helper (`pmset displaysleepnow`) |
| `power.sleep` | | | service (`pmset sleepnow`) |
| `power.restart` | `confirm` | | service (`shutdown -r now`) |
| `power.shutdown` | `confirm` | | service (`shutdown -h now`) |
| `power.log_out` | `confirm` | | helper (asks loginwindow; polite, apps may hold it up; macOS may ask the tester once to allow it) |
| `power.mode` | `mode`: `low`, `auto` or `high` | | service (`pmset`; Mac only; 6.28) |
| `power.display_wake` | | turns a sleeping display on (LA15) | service (Mac only) |
| `power.keep_awake` | `on` | | helper (power assertion; let go when a real session ends, or the host leaves with no session) |
| `apps.list` | | `apps` | helper |
| `apps.open` | `bundle_id` | | helper |
| `apps.open_url` | `url` (http or https, 2048 bytes) | | helper |
| `apps.quit` | `bundle_id` | `still_running` after 5 s; never forces | helper |
| `apps.force_quit` | `bundle_id` | | helper |
| `apps.hide_others` | `bundle_id` (optional: the app to leave; else the one in front) | | helper |
| `display.night_shift` | `on` | | helper (CoreBrightness, private) |
| `display.appearance` | `mode`: `dark` or `light` | | helper (SkyLight, private) |
| `display.select` | `display_id` (from `device.info`) | | helper; the screen stream restarts with a new `config`; marks and input follow; back to the main display when a session ends |
| `audio.list_outputs` | | `outputs` | helper |
| `audio.set_output` | `device` (an output `id`) | | helper |
| `audio.set_input_volume` | `level` 0...1 | | helper |
| `focus.dnd` | `on` | | helper; listed only if the Mac has the shortcuts `Greenroom Lab Focus On` and `Greenroom Lab Focus Off` (there is no public API) |
| `permissions.ask` (0.1.5+) | `permission`: `screen`, `camera`, `mic`, `accessibility` or `input` | `text`: `allowed`, `prompted` or `card` | helper (6.19) |
| `input.type_text` | `text` (1 to 4000 characters) | | helper; typed as characters (layout independent), newline = Return, tab = Tab; needs Accessibility |
| `clipboard.set` | `text` (64 KiB) | | helper |
| `clipboard.get` | | `text` | helper; refuses what a password manager marked concealed |
| `test.prepare` | `preset` | progress, then the result (6.16) | helper |
| `test.finish` | `after` | progress, then the result (6.16) | helper |

`apps`: `[{"bundle_id":"com.apple.Notes","name":"Notes","pid":102,"active":false,"hidden":false,"unsaved":true}]`: ordinary (Dock) apps
without the Finder and the helper. `unsaved` comes from Accessibility and is **left out when unknown**; `false` is not a promise.
`outputs`: `[{"id":"BuiltInSpeakerDevice","name":"MacBook Air Speakers","current":true}]`.

`code`: `invalid`, `unsupported`, `helper_unavailable`, `rate_limited`, `confirm_required`, `confirm_reused`, `no_session`, `no_control`,
`secure_input`, `concealed`, `not_found`, `still_running`, `permission`, `busy`, `failed`.

**While the computer records to its own disk** (section 11), `power.sleep`, `power.restart`, `power.log_out` and
`power.shutdown` answer `busy` ("This computer is recording. Stop the recording first."), and the confirm token is not
used up. No message stops a recording.

**Confirm tokens.** `power.restart`, `power.shutdown` and `power.log_out` need `confirm`: 8 to 128 printable ASCII characters without
spaces, made by the host after the person confirmed (use a new UUID each time). The agent refuses a token it has seen (the last 64). It is
a guard against accidents and repeats, not a secret: the paired link is the authentication. `shutdown` does not wait for unsaved work.

**Rate limits** (`rate_limited`): 30 commands in a burst then 10 a second; each power action (not `keep_awake`) once per 3 s;
`test.*` once per 2 s; `apps.list` and `audio.list_outputs` 4 a second; `clipboard.*` 5 a second. The service commands
(`power.sleep|restart|shutdown`) exist only on an installed root service.

### 6.15 Device info (0.1.4+)

Pushed, never asked for: after `hello` (and `device.levels`), then when something changes (the helper looks every 5 s; small wobbles in
signal and free space are ignored). Each message is the whole picture. Every field is optional.

```json
<- {"type":"device.info","model_name":"MacBook Air (13-inch, M3, 2024)","model_id":"Mac15,12","chip":"Apple M3","memory_bytes":17179869184,
    "os_version":"15.2","disk_free_bytes":100000000000,"disk_total_bytes":500000000000,"battery_percent":80,"charging":true,"on_ac":true,
    "wifi":{"ssid":"Lab","rssi_dbm":-52,"noise_dbm":-91,"tx_rate_mbps":866},
    "displays":[{"id":1,"width":1440,"height":900,"pixel_width":2880,"pixel_height":1800,"scale":2.0,"main":true,"builtin":true}],
    "captured_display":1,"screen_locked":false,"on_console":true,"secure_input":false,"appearance":"light","night_shift":false,"keep_awake":false,"input_volume":0.6,
    "power_mode":"auto","power_modes":["low","auto","high"],"mac":"aa:bb:cc:dd:ee:ff","interface":"en0","at_login_window":false,"controller":"Control room A","control_active":false}
```

* `input_volume` is the default input device's, absent when it has no volume control (set it with `audio.set_input_volume`).
* `width`/`height` are points. `wifi` is absent off Wi-Fi; `ssid` is absent without Location permission (the helper does not ask). `model_name` is Apple silicon only.
* `screen_locked`, and `on_console:false` (another user in front). At the login window there is no helper: only the service's fields come, with `at_login_window:true`.
* `mac`, `interface` (of the connection this host came in on; with a private Wi-Fi address it is the one the network sees, and it can change),
  `at_login_window`, `controller` (the host holding the device) and `control_active` (take control is on) are the service's.
  One control connection per device: a second host cannot watch; it gets `busy` with `holder`.

### 6.16 Prepare for test, After test (0.1.4+)

```json
-> {"type":"command","request_id":"p1","name":"test.prepare","preset":{"quit_apps":true,"skip_unsaved":true,"keep":["com.apple.Terminal"],
     "dnd":true,"volume":0.5,"brightness":0.8,"bluetooth":false,"hide_desktop_icons":true,"open_app":"com.apple.Safari","open_url":"https://example.com",
     "keep_awake":true,"empty_downloads":false,"clear_clipboard":false}}
<- {"type":"test.progress","request_id":"p1","phase":"prepare","step":"quit_apps","status":"skipped","index":1,"total":8,"reason":"Skipped Notes: unsaved changes","app":"Notes"}
<- {"type":"command.result","request_id":"p1","name":"test.prepare","ok":true}
-> {"type":"command","request_id":"f1","name":"test.finish","after":{"quit_apps":["com.apple.Safari"],"dnd_off":true,"release_keep_awake":true,"show_desktop_icons":true}}
```

* Every preset field is optional; absent or `false` means the step is not run (`skip_unsaved` defaults to `true`). Steps, in this order:
  `quit_apps`, `clear_clipboard` (empties the clipboard), `empty_downloads`, `volume`, `brightness`, `bluetooth`, `dnd`, `hide_desktop_icons`, `open_app`, `open_url`, `keep_awake`.
  `bluetooth` is `true` (turn on) or `false` (turn off); only absent leaves it as it is. After test does not put it back.
  `index` of `total` counts these steps; `quit_apps` sends one line per app (`app`), or one "No apps to quit".
* `status`: `ok`, `skipped` (with `reason`: unsaved changes, did not quit, or this Mac cannot do it) or `failed`. A step that fails does not
  stop the rest; the result is `ok:false, code:"failed"` if any failed. One run at a time (`busy`).
* **Apps are never force-quit.** Each is asked to quit and given 5 s. `quit_apps` leaves the Finder, the helper, `keep` and `open_app`.
* `empty_downloads` **moves** the contents of Downloads into `Downloads/Before test <date time>/` (hidden files, unfinished downloads and
  earlier such folders stay). macOS may ask the tester once for access to Downloads.
* `hide_desktop_icons` sets Finder's `CreateDesktop` and restarts the Finder; `show_desktop_icons` removes the setting.
* `test.finish` phases are `finish`; steps `quit_apps` (only the listed bundle ids, unsaved ones skipped), `dnd`, `show_desktop_icons`, `keep_awake`.

### 6.17 Wake-on-LAN (host side)

A sleeping Mac has no agent. The host keeps `device.info.mac` and sends a **magic packet**: 6 bytes `0xFF`, then the 6 MAC bytes 16 times
(102 bytes), as a UDP datagram to port 9 (or 7) of the subnet broadcast address (for example `192.168.1.255`) or `255.255.255.255`, with
`SO_BROADCAST`. It works only if "Wake for network access" is on, the Mac is on the same subnet, and the access point passes broadcasts to
sleeping clients (often it does not, or only on power). Bonjour Sleep Proxy may wake it too. There is no reply: watch for the device to
reappear, and say "Wake may not work on this network" if it does not.

### 6.19 Permissions: asked at set-up, never by a session (0.1.15+; docs/specs/lab-admin.md LA10)

**A session brings up no question and no card on the tester's screen.** `capture.start` and `control.start` ask for
nothing: a stream without its permission is `device.lost` with the reason (and `permissions` in `status` says which is
missing), and `control.start` is `control.denied`. The crew have an Ask button, which sends `permissions.ask`.

**The set-up window asks for all five**, one after another, before it offers a lab: Camera, Microphone, Screen Recording,
Accessibility, Input Monitoring, none of them skippable. After them it raises macOS's other questions (the table below)
behind one **Continue**. A laptop joined from Terminal with one of the five missing opens the window too.

* **It opens by itself** when the helper starts (log-in, restart, "Quit & Reopen", its own restart), at the first of the
  five missing; when a session has just ended; and when one is taken away. Never during a session. Closed by the person
  (the red button, or **Not now** on a set-up laptop), it stays closed until the next of those: there is no timer.
* A laptop set up before 0.1.15 with all five allowed opens once, for macOS's other questions.
* The control-room Mac itself (`--this-mac`) needs the first three, may skip the other two, and is asked nothing else.

**What Lab does that macOS can ask about**

| What | What Lab does |
|---|---|
| Camera, Microphone, Screen Recording, Accessibility, Input Monitoring | Asked at set-up. A capture never asks: a camera or microphone not yet asked for is `denied`. |
| System sound | No question of its own: ScreenCaptureKit, under Screen Recording. |
| Bluetooth (6.13) | Asked at set-up. Until allowed the helper neither reads nor sets it, and offers no `bluetooth`. |
| Downloads folder (`test.prepare`) | Asked at set-up (the folder is read once). Before that the step fails with `permission`. |
| Log out (Apple Events to loginwindow) | Asked at set-up. The helper first reads macOS's answer without asking; if it would ask, or said no, `permission`. Whether macOS asks at all for loginwindow only a real Mac can settle. |
| Reading the clipboard (`clipboard.get`, macOS 15.4+) | macOS asks at each reading and there is no asking ahead, so **Lab does not do it**: `clipboard.get` is left out of `capabilities` and answered `permission` (unless the Mac already lets the helper read, as before macOS 15.4). |
| Sharing "screen and audio" asked again (macOS 15+) | The first is raised at set-up (one picture is taken and thrown away). **It cannot be avoided**: macOS repeats it from time to time, possibly during a session. A management profile can stop it (`forceBypassScreenCaptureAlert`, macOS 15.1+); so would Apple's Persistent Content Capture entitlement, given on request to remote-desktop apps. The set-up window says to click Allow. |
| Local network | No question: Bonjour and the connections are the root service's, and macOS does not ask daemons (TN3179). The helper talks to it over a local socket. |
| Location (the Wi-Fi's name) | Not asked for: `ssid` is left out without it (6.16). |
| Login item, "Background items added" | A notification at install, not a question. It cannot be avoided without a management profile. |
| The test browser (6.23) | Chrome runs as itself on a throwaway profile, first-run pages off. Whatever the website under test asks is Chrome's own. Whether Chrome asks for the keychain or the local network there only a real Mac can settle. |
| Recording to disk | No question: the root service writes in its own folder. |
| Do Not Disturb | Runs two Shortcuts the person made. Whether Shortcuts asks at the first run only a real Mac can settle. |
| Apps (list, open, quit, hide), lock, sleep, display, sound levels, writing the clipboard | No question. |

* **The old entry is cleared first.** macOS prompts once per entry, and an entry made for an earlier build can look switched
  on without counting. So before any prompt for `screen`, `accessibility` or `input` that is still missing (the host's
  `permissions.ask`, or the set-up window), the helper sends `permission.reset` (section 9) and the
  service runs `/usr/bin/tccutil reset ScreenCapture|Accessibility|ListenEvent com.sibhimanyu.greenroom.lab.agent.helper`,
  then the helper prompts. A granted permission is never reset (nor one a fresh process of the helper says is granted), and
  not twice within 30 s. If the service says `ok:false` or nothing for 5 s, the helper runs the same command as the user.
* **A drag tile** ("Turn on Greenroom Lab Helper in the list, or drag this icon into it.") sits beside System Settings while
  that list is open for one of the three, until the grant or until the tester closes it. It also says which folder the app is
  in (the installed one is hidden from Finder) and has **Show in Finder**, for the list's + button.
* **Refused** (macOS will not ask again): a small card on the tester's screen, "Greenroom Lab needs the Microphone so the observer can
  hear you", with a button that opens that pane of System Settings and **Not now**. It never takes keyboard focus. It comes
  only from the crew's ask, also during a session (and is then in the screen recording).
* The host can ask at any time, with or without a session:

  ```json
  -> {"type":"command","request_id":"a1","name":"permissions.ask","permission":"mic"}
  <- {"type":"command.result","request_id":"a1","name":"permissions.ask","ok":true,"text":"card"}
  ```

  `text` says what happened on that Mac: `allowed` (nothing to do), `prompted` (macOS's prompt is up) or `card`. The answer does not
  wait for the tester: a grant shows as `permissions` in a later `status`. Send it only when `capabilities` lists `permissions.ask`.
* **After a grant** a running session starts the refused stream by itself and reports `device.connected`. Screen Recording and Input
  Monitoring are only seen by a new process, so the helper restarts itself (during a session only for one it asked for): the host gets
  `device.lost` `helper`, then `device.connected` `helper`, and the service sends `capture.start` again.
* A refused stream is reported as before: `device.lost` with the reason, and `permissions` in `status` says which are missing.

### 6.20 A stream that stopped by itself (0.1.6+, capability `capture.autoresume`)

macOS shows a "Currently Sharing" item in the menu bar with a "Stop Sharing" button. The agent does not hide or alter it. When a
screen or system-sound stream is stopped there, or a capture source fails, the helper says so and, for as long as the session or
preview is wanted, starts it again with a new source (a fresh `SCShareableContent` and filter).
The same goes for a screen or system-sound stream that cannot start because the display is off: it is tried until the display wakes.

```json
<- {"type":"device.lost","device":"screen","reason":"The screen capture stopped: The user stopped the stream","code":"user_stopped","resuming":true}
<- {"type":"device.connected","device":"screen","detail":"Display 1, 1920\u00d71080","code":"resumed"}
```

* `device.lost.code`: `user_stopped` (Stop Sharing, `SCStreamError.userStopped`), `failed` (any other stream or capture session
  error, or the camera or microphone went away) or `interrupted` (the system paused the camera; it is started again when the
  interruption ends). Left out for every other loss (`denied`, `unavailable`, `helper`). `reason` stays a sentence, so an older host reads as before.
* `device.lost.resuming`: `true` when the device is starting it again; left out (false) when it is not.
* `device.connected.code:"resumed"`: it is back. It can also follow a `denied` loss once the permission is allowed again.
* `device` is `screen`, `sound`, `camera` or `mic`. A `screen` that comes back sends a new `config` and a key frame first.
* Attempts wait 1 s, 2 s, 5 s, then 10 s each, with at most 6 per device in any minute; the waits start over after a stream has run
  30 s. Failed attempts are not reported. They end with the session or preview.
* **Permission taken away:** the attempt is refused, the host gets `device.lost` with the permission sentence and no `code`,
  attempts stop. Nothing is asked on the Mac (6.19).

**The lab's policy.** `/Library/Application Support/Greenroom Lab Agent/config` (development: `config` in the state folder) holds
`key = value` lines; `#` starts a comment. It does not exist by default, and the agent reads it at every `capture.start`.

```
resume_after_user_stop = false   # a tester's Stop Sharing is left as it is; default true
```

With `false`, `user_stopped` comes without `resuming` and the stream stays off until the next session or preview. Errors and
interruptions are still resumed. Any value other than `true`, `yes`, `on` or `1` counts as false.

```
sudo sh -c 'echo "resume_after_user_stop = false" >> "/Library/Application Support/Greenroom Lab Agent/config"'
```

### 6.21 Keeping Wi-Fi on (0.1.6+, capability `network.keepalive`)

The root service (not the helper) looks at Wi-Fi every 3 s with `networksetup`. It enables a disabled Wi-Fi network service,
turns the radio back on, and, if the Mac has not rejoined by itself after 8 s, takes turns between two fixes, again after 10, 20,
30 and then every 60 s. First (0.1.8+) it restarts the Wi-Fi: off, 2 s, on. That is the fix for a Mac disconnected from its network
by hand ("Disconnect" in Control Center), which macOS does not rejoin by itself and whose name newer macOS hides; after a restart
macOS joins its saved networks as it does when Wi-Fi is switched back on. Then it asks for the last network it saw this Mac on
(`-setairportnetwork`, with the password the keychain has; it never prompts); with the name hidden, up to three saved networks are
tried in the Mac's order. A Mac the agent never saw on Wi-Fi is not joined to anything.

```json
<- {"type":"device.notice","kind":"network_restored","detail":"Wi-Fi was turned off; turned back on","off_seconds":12,"age_s":3}
```

* Sent on the control stream right after the `clock.pong` of the first `clock.ping` that arrives once the network is back, so
  it cannot vanish into a connection that died. Up to 10 wait; they are not kept across an agent restart.
* `kind`: `network_restored`; from 0.1.10 also `network_switched_back` (the lock below), `network_switched` and
  `network_switch_failed` (6.22). Ignore kinds you do not know. `detail` is a sentence: that one, `Wi-Fi was disabled in Network
  settings; enabled again`, or `Wi-Fi left its network; connected again` (only after 10 s or more; `lost` before 0.1.8).
* `off_seconds`: from when the agent saw the problem to when it saw it fixed. Stamp it on the take clock when it arrives.
* Policy: `keep_network_on = false` in the `config` file of 6.20 turns it off (read every 3 s; no capability then). Default true.
  `grlab config` shows the settings and the lab network.
* **Windows** (`src/netsh.rs`): the same watchdog over `netsh`. A disabled Wi-Fi adapter is enabled; "restart" is disable,
  2 s, enable; the last network is remembered by its profile name (`netsh wlan connect name=<profile>`). With the radio
  off, the adapter is enabled and a join asked for, with the same backoff. `netsh` output is read in English only, and
  nothing is changed when it cannot be read.

#### The network lock (0.1.10+, capability `network.lock`)

A tester must not leave the lab's network. Policy `lock_network` in the `config` file, default true.

* **The lab network** is the Wi-Fi network the device was on while a paired host's control connection was up (not counted
  when that connection came over another interface, such as a cable). It is kept in `network-lock.json` in the state folder:
  the name, and on Windows the profile name. Never a password. While the lock is on it does not change; with
  `lock_network = false` it follows the host again. It is forgotten when no paired host is left.
* **Never locked:** a device that has not yet been on a Wi-Fi network with a paired host, or has none now.
* **Prevented, Windows:** `netsh wlan add filter permission=allow ssid="<lab>" networktype=infrastructure`, then
  `permission=denyall`. Other networks disappear from the list and cannot be joined. `netsh wlan show filters` is read first
  (English only; unread means untouched). Only filters the agent added are ever deleted.
* **Prevented, macOS:** `airportd <dev> prefs RequireAdminNetworkChange=YES RequireAdminIBSS=YES`; the values from before are
  written down and restored. Where `airportd prefs` does not answer, this layer is skipped and logged once.
* **Undone:** joined to a network of another name for more than 5 s, the device asks for the lab network
  (`-setairportnetwork`, `netsh wlan connect`), then takes turns with a restart of the Wi-Fi, after 10, 20, 30 and every
  60 s. Unjoined, the lab network is the only one asked for. A network whose name cannot be read is left alone.
  With the name hidden, macOS's is read from `/Library/Preferences/com.apple.wifi.known-networks.plist`: the network
  joined most recently (`src/known_networks.rs`).

```json
<- {"type":"device.notice","kind":"network_switched_back","detail":"Tried to join another network; back on Lab","off_seconds":9,"age_s":2}
```

Sent and queued like `network_restored`. The capability is listed while the device is locked, and a `status` follows a change.

**Unlocking.** The policy is read every 3 s; turned off, the filters or preferences are put back. `grlab uninstall` puts them
back too.

```
sudo sh -c 'echo "lock_network = false" >> "/Library/Application Support/Greenroom Lab Agent/config"'
Add-Content "C:\ProgramData\Greenroom Lab\config" "lock_network = false"      (administrator PowerShell)
```

To move a device to a new lab network: unlock, connect to it from the host on the new network, then set `true` again.

**How old a notice is.** A `device.notice` waits for a host to be heard from, so it can be sent long after the event.
`age_s` (whole seconds since it happened, time asleep counted) is filled in when it is sent; the field is optional, and
a host that does not know it ignores it. A notice older than 10 minutes is dropped, and at most 10 are kept. This holds
for the notices of 6.21 and 6.22 alike.

### 6.22 The observer and the Wi-Fi (0.1.10+, capability `network.control`)

Handled by the root service; none of it reaches the session helper. Only network names travel, never a password.

```json
<- {"type":"device.network","ssid":"Lab","saved":["Lab","Lab 5G"],"locked":true,"lab_ssid":"Lab"}
-> {"type":"network.allow_changes","minutes":10}
-> {"type":"network.allow_changes","off":true}
-> {"type":"network.switch","ssid":"Lab 5G"}
<- {"type":"device.notice","kind":"network_switched","detail":"Switched to Lab 5G","off_seconds":0,"age_s":1}
```

* `device.network` is sent after `hello` and on change. `ssid`: the network it is on, left out when not known. `saved`: the
  networks it can be switched to (macOS: `-listpreferredwirelessnetworks`; Windows: the saved profiles of
  `netsh wlan show profiles`, since no other network can be joined without a password). `locked`: the lock of 6.21 is on.
  `allowed_until` (seconds since 1970, the device's clock): only while the tester may change the Wi-Fi.
* `network.allow_changes`: `minutes` 1 to 240, or `off:true` to end it now. While allowed, the filters or preferences are
  put back and nothing is restored or undone. When it ends, the network the device is then on becomes the lab's if a paired
  host's link is up there over Wi-Fi, or does so within 30 s; otherwise the old lab network is kept and 6.21 joins it.
* `network.switch`: only a name in `saved`. The agent closes the host link, joins, and waits 30 s from then for a paired
  host to be heard. Heard: that network is the lab's, `network_switched`. Not heard: `network_switch_failed`, it joins the
  previous network again, and says `network_switched_back` ("Back on Lab after trying Cafe") once there. A join refused
  outright is `network_switch_failed` at once. The allowed time and a switch in progress are kept in `network-lock.json`, so
  a restart of the agent does not lose the way back. A host should wait a few seconds (8) before it reconnects.

### 6.23 A website under test (capability `web`)

The observer gives a link; nothing is asked of the site's owner. The helper opens Chrome in the tester's session with a **new,
empty profile** (never the tester's own) and a debugging port on 127.0.0.1; the service drives it over the Chrome DevTools
Protocol, puts `web/recorder.js` in every page and frame, and passes on what it says. One test at a time.

```json
-> {"type":"web.open","test_id":"w1","url":"https://example.com/","salt":"5f0c..."}
<- {"type":"web.state","test_id":"w1","state":"opening"}      then "open", later "closed" or "failed" (with "reason", a sentence)
-> {"type":"web.close","test_id":"w1"}
<- {"type":"web.event","test_id":"w1","e":{"t":48999000,"visit":"v3","tab":"t1","kind":"click", ...}}
```

* `web.open` needs a session, not a preview (`no_session`), and the capability (`unsupported`); `url` is http or https only (`invalid`).
  No Chrome, or none within 30 s: `failed`. A second test while one runs: `failed` for the new `test_id`. `web.close`, the end of
  the session and a lost helper close that Chrome and delete its profile. When it ends by itself, `closed` carries a `reason`.
* When a stopping session ends the test, the last `web.event`s and `web.state closed` come **before** `session.stopped`.
  A host that connects again during a test is sent its `web.state`.
* `t`: microseconds on the **agent clock**, taken in the page and mapped by the service (it measures the offset per page and corrects drift).
  A page's first messages wait up to 0.5 s for a round trip of 10 ms or less (wrong by at most half of it); a later correction
  backwards is applied gradually, so one page's times never run backwards.
* `visit`: one page being shown, from arriving to leaving; a route change without a load is a new visit (when the address, cleaned,
  changes: an `#anchor` or a rewrite of the same address is not one). A server's redirects are one visit; a page that sends
  itself on (meta refresh, script) is two. `tab`: one tab.
* **An address still being written** (search as you type): a change without a load of only a query (a route's included) or a fragment that is not a route (`#/a` to `#/b` is a path change: a new visit at once), within 1.5 s of
  the previous such change or of a key press in a field, stays the same visit while it keeps changing. When it has not changed for
  1.5 s (or something else happens first) the settled address starts one visit, stamped with its last change; what was seen since
  then is that visit's. Back and forward are never held.
* `visit.start` is sent once the page's title is there (at most 1.5 s), before the visit's other events; its `t` is when the page
  arrived. `page` is left out when not yet known (the first `view` has it). `title` is empty when it is only the address.
* A `view` without `box` is the tab's own page; a frame's window has none. `health request` leaves out the page's own status, which
  `load` carries.
* Page coordinates are CSS pixels from the page's top left. `kind` and its fields:

| kind | fields |
|---|---|
| `visit.start` | `url`, `title`, `via`: `open link back forward reload route typed new_tab`, `from` (visit), `page` [w, h] (left out when the page was too slow to say; its first `view` has it) |
| `visit.end` | `how`: `link back forward reload route typed closed_tab closed_browser crashed ended`, `to` (url, if known) |
| `view` | `rect` [x, y, w, h] of the page now visible, `page` [w, h], `screen` [x, y, w, h] where that sits on the display (0 to 1), `on` (tab visible and window in front). With `box` (an element print), `rect` is [scrollLeft, scrollTop, visible width, visible height] of that scrolling box: sent when it moves, and for every scrolling box at each `layout`, so what it hides does not count as seen |
| `layout` | `els`: up to 400 of `{"el":print,"rect":[x,y,w,h],"fixed":bool,"scroll":true}`: links, buttons, fields, headings, sections, frames, open suggestion lists, scrolling boxes. `rect` is in page coordinates as things stand at that moment, a fixed or sticky element's (`fixed`) too. `scroll` (only when true): a box that scrolls inside itself; its `rect` is the part that scrolls, its `path` starts the `path` of everything in it, and what it has scrolled out of sight is listed where it would be. Editable areas and rich editors have `role` `textbox`, an open suggestion list `listbox`. When the page settles and when it has changed |
| `click` | `el`, `at` [u, v] 0 to 1 inside the element, `xy` [x, y] on the page (`rect` too is in page coordinates), `button` (`left middle right`, or `key` for one made with the keyboard; `at` is then [0.5, 0.5]; which key is never said), `n` (1, 2, ...), `active` (the element can be clicked), `rect` |
| `answer` | `of` (the click's `t`), `what`: `navigated changed focused nothing`, `ms` |
| `hover` | `el`, `ms` (over 400 ms, on something clickable, without a click) |
| `field` | `el`, `what`: `enter leave`, on leave `ms`, `edits`, `erased`, `filled` (bool) |
| `health` | `what`: `load` (`ms`, `status`), `request` (`status` or `error`, `host`, `res` type), `script` (`name` of the error, `host`), `slow` (`ms` a long task blocked the page) |

* **Element print** (`el`): `{"key","tag","role","name","ctx","id","href","path","frame"}`. `name`: visible label, at most 60 characters.
  `ctx`: the nearest heading above it. `path`: tag and place, outermost first. `frame`: the embedded page's address, if any. `key`: a short hash of
  the parts that stay the same between testers and layouts. Two different elements of one page never share a key.
* **Never sent:** what is typed or pasted, a field's value, selected text, cookies, headers, bodies, error messages. `name` of a field is its label
  or placeholder. Addresses keep host and path; user info goes, query values become 6 hex of SHA-256(`salt` + value), a path part that looks like
  a token too, and a fragment is kept only when it is a route (`#/...`), treated the same way.
* **Masked words.** In `title`, and in `name` and `ctx` of every element print, email addresses and runs of 6 or more digits
  (spaces, dashes and dots between them allowed, as in phone and card numbers) become `…`; dates, times, year ranges and amounts
  (after a currency sign, or with decimals) stay. In `title`, so does every decoded query value of 3 or more characters of the
  current or previous page address. **The recorder** must apply the same email and number masking to `name` and `ctx` **before**
  it makes `key`, or one element gets a different key for every person.
* A page that is not http or https (Chrome's own pages, local files) is not read: only `visit.start`, `visit.end` and `health`.
* The recorder calls `labSend(<JSON>)` with one object or an array, in its isolated world: `k` (the kind), `t`
  (`performance.timeOrigin + performance.now()`, ms) and the fields above; `answer.of` is the click's `t` as it sent it;
  addresses raw. The service maps the times, adds `frame`, says `navigated` itself, and drops every field not listed here.

Helper IPC: `{"type":"web.launch","test_id"}` to the helper, which answers `{"type":"web.launched","test_id","port","pid","version"}` or
`{"type":"web.failed","test_id","reason"}`, and says `{"type":"web.exited","test_id"}` when that Chrome quits; `{"type":"web.quit","test_id"}` ends it
and deletes the profile. The helper starts Chrome on `about:blank`, reads the port from `DevToolsActivePort`, and never touches another Chrome.

### 6.24 Which app is in front, and what was clicked in it (capability `activity`)

```json
<- {"type":"activity.event","t":48999000,"kind":"app","app":"Safari","id":"com.apple.Safari"}
<- {"type":"activity.event","t":48999000,"kind":"element","app":"Notes","id":"com.apple.Notes","role":"button","name":"New Note","ctx":"","box":[0.1,0.2,0.05,0.03],"click":[0.12,0.21],"active":true}
<- {"type":"activity.event","t":48999000,"kind":"idle","on":true}
```

* Only during a session, never in a preview, and never for clicks the observer makes. `app` on every change and once at the start.
* `element`: after a tester's click outside the web test's Chrome, asked of the accessibility tree (macOS) or UI Automation (Windows), off the input
  path, given up after 250 ms. `box` and `click` are 0 to 1 on the display. `name` only for things one presses or opens (buttons, links, menu items,
  tabs, checkboxes) and for a field its label. Never text content, values, window titles or anything in a secure field.
* `idle`: no mouse or key for 10 s (`t` is the last input + 10 s), then `on:false` at the first one, with the time it happened.
* `role` is one of `button link menuitem tab checkbox radio textbox combobox slider listitem treeitem image text document other`. `ctx` may be empty.
  A `name` is left empty when it is the window's title or part of it, has several lines or is over 120 characters; otherwise it is cut to 60.

### 6.28 Power mode (CR47; capability `power.mode`, macOS)

* `device.info` says `power_mode` (`low`, `auto` or `high`: the one for the power source in use now) and `power_modes`, what
  this Mac has. `high` is listed only where macOS offers High Power (some MacBook Pro, Mac mini and Mac Studio models).
  Both fields are absent when the Mac has no power modes, on Windows and before the service is installed.
* `power.mode {mode}` (only while a session runs, else `no_session`) sets it for the charger and for the battery (a source that cannot do that mode keeps its own). A mode
  not in `power_modes` answers `unsupported`.
* **The laptop's own setting comes back.** Before the first change the service writes both values down (on disk). It puts
  them back when no session runs any more (ended, link or server lost), and when it starts, so a crash or a restart cannot
  leave it changed. Nothing else in the energy settings is touched.

### 6.29 The crew's voices in a recording (CR48)

While a take records, what a crew member says to the tester is recorded from what arrives on the laptop to be played: a web
page's talk (PROTOCOL-live.md mid 3) from the one whose turn it is, and the session Mac's `talk` stream. Nothing else, and
nothing while paused. Each person gets one AAC track, as long as the take, silent where they did not talk, on the take's
clock; at most 16 people a take. The laptop's own sound track does not hold them.

A web session's take asked for without the microphone (`PROTOCOL-live.md`, "Recording without the microphone") has these
tracks and no microphone track.

What the other tracks pick up: on a Mac the helper's own playing is left out of the sound track, for a web session as for the
Mac app, and with no headset the microphone is echo-cancelled by macOS while somebody talks (how well is not measured). On
Windows the sound track leaves it out from Windows 10 2004 on, and **the microphone has no echo cancellation**: without a
headset the voice is heard in the tester's track too.

In the take's package (nothing is added when nobody talked):

| what | content |
|---|---|
| `Take N voices/Crew voice 1.m4a`, `2`, … | one per person of the crew, in the order they first talked |
| `Take N voices/Control room.m4a` | the session Mac's talk stream |
| `Take N voices/voices.json` | one entry per track, after the microphone's: `{"name": "Crew voice 1", "userID": 0, "file": "Crew voice 1.m4a", "firstHeardMs": 5200, "secondsHeard": 3.4, "person": "<id>"}` |
| the take's entry of `lab-web.json` | `"voices": [{"person": "<id>", "name": "Crew", "path": "Take 1 voices/Crew voice 1.m4a", "offset": 0.0}]` (`"name": "Control room"` and no `person` for the Mac) |

**For the server (`upload` `file`, `finish`; `server/lab/API-live.md`).** The files are in `Take N voices/`, so the file
list takes them as it is; they count toward the 40 files. At `finish` the server keeps `voices` in the `lab-web.json` it
writes (only entries whose `path` is among the files), puts the name the person had in the session in place of `name`, and
drops `person` (a person it does not know stays "Crew"). The laptop is never told a name (CR16). The page is given a signed
address for each path like `mic`'s, and the player lays them on the same clock with their own switches.

**An older server** accepts and keeps the files but writes a `lab-web.json` without `voices`, so its web player does not
play them; the folder in WorkDrive has them, named "Crew voice N". A server that passes `voices` on without naming them
shows "Crew".

## 7. Safety: a host that goes quiet

**Coming back (0.1.6+).** When the same host opens a new control connection, or its control connection goes silent, the agent
closes that host's media and talk connections; open them again. A `session.start` on the new connection is never refused with
`session_active` because of what that host's older connection left running: a different `session_id` replaces it
(`session.stopped` `replaced`, then `session.started`), the same one resumes it.

When the host link has been lost for **10 s** while a session runs, the agent stops capture and ends the session (`grlab` logs it):
nobody is watching, so nothing keeps recording the tester's screen. A host that reconnects within the 10 s keeps its session. The 10 s
counts from the last message received (silent link) or from the TCP close. Only the host that started the session keeps it: another paired host that connects in those 10 s does not stop the clock.

## 7a. Staying awake (LA12)

While a session runs (a host's, also between two of its links; a web session; a lab's Mac session) or this computer
records, neither the system nor the display sleeps by itself, and a display that is dark at the start is woken. A linked
control room without a session keeps the system awake only. It ends with the last of these and with the agent; no energy
setting is changed. A closed lid, Sleep, `power.sleep` and `power.display_sleep` still work.

**Uploads.** From a take's start until no web session's recording is waiting to upload, between tries and while its
package is made, the system is held awake, not the display. Let go after **15 minutes in which nothing moved** (offline,
the host's WorkDrive, a missing permission); a chunk accepted, a new take, or a session or recording going on starts the
15 minutes again, and time asleep does not count. Waking and a change of this computer's addresses try every upload again
at once. While a session or a recording keeps the upload waiting, the server is still told it is on its way (`start`, then
`progress` every 4 minutes). During a send `progress` comes at most every 3 s, from curl's own count, never more than
was handed to the network, and no failed `progress` stops an upload. The log says when an upload begins, what it waits for and when it is done, with the time and no name or id.
Code: `src/awake.rs`. The installed macOS service holds `caffeinate -i -d -w <pid>`
(system only: without `-d`) and starts it again if it stops; on Windows the service holds the system and the helper the
display (`awake`, section 9). `grlab run` outside the installed service keeps the system only.

Before a real sleep the laptop tells the lab's server (`asleep`, section 14), and the agent's log gets a line with the
time, and another on waking.

## 8. Media

Media goes out **in the existing `WifiCamWire` format** (App/WifiCam/WifiCamWire.swift), so `WifiCamDecoder` and
`WifiMicIngest` / `OpusPacketDecoder` decode it unchanged. One message per frame. A **binary** message is:

```
byte 0      kind: 1 H.264 key frame, 2 H.264 delta frame, 3 JPEG (not used), 4 Opus, 5 PCM16
bytes 1-8   capture time, microseconds, unsigned 64-bit big-endian, on the AGENT's monotonic clock
bytes 9...  payload (must be non-empty: WifiCamWire.parseFrameHeader refuses a bare header)
```

* **Video** (`screen`, `camera`): payload = one access unit as length-prefixed NAL units (AVCC), not Annex B. The prefix
  size is the `avcC` record's `lengthSizeMinusOne + 1` (almost always 4). Key frames carry SPS/PPS in the `config`, not in-band.
* **Audio** (`mic` agent to host, `talk` host to agent): kind 4, **one Opus packet per message, 20 ms, 48 kHz, mono**
  (`PhoneMicRules.rate`); the timestamp is the capture time of the packet's first sample.
  `sound` is the same but **stereo** (`"channels":2` in its `audio` text, 96 kbps).
* **Text messages on a media connection** are the phone page's (`WifiCamWire.PhoneMessage`), same JSON:

  ```json
  <- {"type":"config","codec":"avc1.64001f","width":1920,"height":1080,"description":"<b64 avcC>"}
  <- {"type":"audio","codec":"opus","rate":48000,"channels":1}
  <- {"type":"audioOff","reason":"denied"}
  -> {"type":"keyframe"}                -> {"type":"restart"}
  -> {"type":"ping"}  <- {"type":"pong"}
  ```

  `config` precedes the first video frame and is **repeated after any encoder restart** (the decoder must rebuild its format
  description). `description` is the `AVCDecoderConfigurationRecord`, base64 (`WifiCamWire.parseAVCC` reads it).
  `audio` precedes the first audio block. When a media connection opens, the agent first sends the latest `config`/`audio`
  it has, then asks the helper for a key frame.
* **Back-pressure.** The agent drops frames for a host that cannot keep up (bounded queue) and asks the helper for a key frame;
  the host sees a gap and a fresh key frame, never an unbounded delay. The host may also send `keyframe` or `restart` at any time.
* The host's `talk` frames are sent as kind-4 binary messages stamped on the **host's** take clock; the agent hands
  them to the helper in arrival order. (The host knows what it sent and when, so it needs no clock conversion for its own file.)

## 9. Helper IPC (service to session helper, macOS)

**Windows:** the Windows helper (`win-helper/`) implements this too, with the same framing, messages and media frames,
over the named pipe `\\.\pipe\greenroomlab-helper` (development: `greenroomlab-helper-<hash of the state dir>`, printed by
`grlab run`). The pipe's access list admits SYSTEM and the user signed in at the console, and each client's user and
session are checked. The service starts `grlab-helper.exe --pipe <name>` in that session, one at a time, restarts it if it
exits, and ends it at sign-out and when the service stops. `helper.hello.uid` is its Windows session id (the service does
not use it), `resume_after_user_stop` has no effect there (Windows has no "Stop Sharing" button), and `hello.os` is
`windows`.

The service listens on a Unix-domain socket (`/var/run/greenroomlab/helper.sock` installed; `<state dir>/helper.sock` in development), mode `0600`,
handed to the console user; the helper connects and each connection's peer uid is checked. Framing is the same as section 3.
**Text** = JSON below. **Binary** = `u8 stream` + one WifiCamWire frame (8): `1` screen, `2` camera, `3` mic (helper to service), `4` talk (service to helper), `5` sound (helper to service).
One helper at a time; a new one replaces the old; the service tells the host (`device.lost helper` / `device.connected helper`).

Service to helper:

```json
{"type":"service.hello","v":1}
{"type":"capture.start","session_id":"s1","screen":true,"camera":false,"mic":true,"fps":30,"max_dimension":1920,"agent_clock_us":48300000}
{"type":"capture.stop"}
{"type":"bitrate","stream":"screen","bps":2450000}
{"type":"host.gone"}
{"type":"keyframe","stream":"screen"}
{"type":"pairing.show","code":"123456","host_name":"Control room A","expires_at":1766400000}
{"type":"pairing.update","state":"wrong_code","tries_left":2}
{"type":"pairing.update","state":"paired"}
{"type":"pairing.update","state":"closed"}
{"type":"pairing.hide"}
{"type":"indicator","state":"recording","streams":["screen","camera","mic"],"unrecorded":["camera"]}
{"type":"identify","device_name":"Lab-04","tester_label":"Tester 2"}
{"type":"device.state","name":"Lab-04","paired":false}
{"type":"setup.show"}
{"type":"permission.reset_done","permission":"accessibility","ok":true}
{"type":"forward","message":{"type":"mark.begin","id":"m1","tool":"pen","color":"#FF3B30","points":[{"x":0.1,"y":0.2}]}}
```

* `pairing.show` (after a `pair.request`): the helper draws a **centred card on the overlay panel**: "Pairing with <host_name>", the
  code in large mono type ("123 456"), a hint and an "Expires in m:ss" countdown to `expires_at` (Unix seconds). It needs no session. The
  overlay stays click-through, and while the screen is captured the overlay window is excluded, so the card is not in the stream.
  The helper hides it by itself at `expires_at` (and ignores a card that has already expired), showing "Pairing closed" first.
* `pairing.update` changes the card in place: `wrong_code` (with `tries_left`; one shake and an amber line), `paired` (a check and
  "Paired with <host>" for 1.5 s) or `closed` ("Pairing closed" for 2 s); the helper takes the card down after the linger.
  `pairing.hide` removes it at once, with no message: the admin command `grlab pair` replacing the window, or shutdown. The service also hides it if the
  helper link closes. In `--selftest` the synthetic overlay prints `SELFTEST {"event":"pairing.show","code":...}` (for tests only; a
  real helper never prints or logs the code).
* `bitrate` (live web sessions): the average rate for the `screen` or `camera` encoder from now on, never above its normal one; `bps: 0` gives it back.
  The Mac helper also sends `voice` when the tester starts or stops talking (microphone level; the Windows helper does not).
  A forwarded `control.click` may carry `modifiers`, pressed around it.
* `device.state`: the name the control room sees and whether any host is paired; sent after the helper connects and when either changes. The set-up window uses it for the name and to tell a laptop that was paired before. It is sent after a mid-session `capture.start`, so the window cannot open over a session.
* `setup.show` (6.12, or `grlab setup`): open the set-up window.
* `lab`: news for the set-up window about the lab (section 14, "The set-up window"), in answer to the helper's `lab.*`.
* `permissions.ask` (6.19) comes as a `forward`ed `command`. The helper asks for nothing by itself.
* `capture.start.sound:true` (left out otherwise): capture what this Mac plays with ScreenCaptureKit (48 kHz stereo,
  `excludesCurrentProcessAudio`), send it as `audio` text + Opus blocks on stream `5`, report it as `capture.state` device `sound`.
* `capture.start.resume_after_user_stop:false` (left out when true): the policy of 6.20.
* `capture.start.preview:true` (left out otherwise): screen only, no overlay, input log, camera or microphone, and the set-up window is not closed.
* `host.gone`: the control host left and no session runs; the helper lets go of keep-awake.
* Commands (6.14) come as `forward` with the `command` message; the helper answers `relay` `command.result`, `test.progress` and `device.info`.
* Volume, brightness and Bluetooth (6.13) need no session: `forward` carries `device.set_volume`, `device.set_brightness` and `device.set_bluetooth`, and the helper
  sends `relay` `device.levels` after `service.hello` and on every change (polled once a second, moves under 0.005 ignored).
  Brightness goes through the private DisplayServices framework. `--selftest` simulates both and never touches the Mac's own.
* `awake {on}` (Windows only, the Mac helper is never sent it): a session or a recording wants the display. While on, the
  helper keeps the display and the PC from sleeping, and sends an input that moves nothing at the start (a dark display
  comes on) and every 30 s (no screen saver or idle lock); after `power.display_sleep` none until somebody uses the PC.
  Off when the link to the service drops. Section 7a.
* `indicator`: the tester's menu bar item (Windows: notification-area icon). `state` is `none` (no item), `watched` (a web session
  is on and nothing is recorded, also with no browser connected) or `recording` (a take, from a web session or `grlab record`; in a
  web session a paused take is `watched`, otherwise it stays `recording` until Stop), or the session's Mac records it (6.25). A
  paired host's session with no recording is `none`. `streams`: of `screen`, `camera`, `mic`, `sound`, those captured now; `unrecorded`: of those, what a web session's take
  leaves out, or the session's Mac does not record (6.25). Empty lists are left out. Sent on every change, and to a helper that (re)connects while the state is not `none`; an
  older helper ignores it. The item is a red dot and "Recording", or an eye and "Watched", and a menu of one disabled line
  (Windows: the icon alone, the same words as its tooltip): never a name, a task or a label, no card, sound or notification.
  A click on it is in neither `input.event` nor `activity.event`. The helper removes it when the link closes. `--selftest` prints
  `SELFTEST {"event":"indicator",...}`.
* `identify` (from the host's control `identify`, 6.10): a card with the device name and the tester label for 3 s. It shows over a
  pairing card, which comes back after it.
* The card, the calibration dim and the dot all live in the one overlay panel, so the capture exclusion that covers marks covers them.
* `forward.message` is a host message passed on **unchanged**: `mark.begin|points|end|erase|clear` (draw on the overlay), `pointer.move|click|hide` (6.18),
  `talk.on|off` (open/close the speaker path), `control.start|end` (take control), `control.click|move|scroll|key` (inject input) and `gaze.calibrate` (6.9: draw the calibration dots on the overlay), and `device.set_volume|set_brightness|set_bluetooth` (6.13).
* `capture.start.agent_clock_us` is the agent clock at the moment the message is sent; the helper stamps frames with
  `agent_clock_us + (its monotonic time now - its monotonic time when it received this message)`, so all stamps are on one clock.
  On reconnect mid-session the service sends `capture.start` again.

Helper to service:

```json
{"type":"helper.hello","v":1,"helper_version":"0.1","uid":501,"display_width":2560,"display_height":1440,
 "capabilities":{"screen":true,"camera":true,"mic":true,"speaker":true,"overlay":true,"input_log":true,"input_inject":true}}
{"type":"voice","speaking":true}
{"type":"capture.state","device":"screen","status":"running","detail":"Built-in Retina Display"}
{"type":"capture.state","device":"camera","status":"denied"}
{"type":"capture.state","device":"screen","status":"unavailable","detail":"The screen capture stopped: ...","code":"user_stopped","resuming":true}
{"type":"helper.permissions","screen":false,"camera":true,"mic":true,"accessibility":false,"input":false}
{"type":"device.rename","name":"Lab-04"}
{"type":"permission.reset","permission":"accessibility"}
{"type":"helper.controls","controls":["power.lock","apps.list","preview"]}
{"type":"stream.text","stream":"screen","text":{"type":"config","codec":"avc1.64001f","width":1920,"height":1080,"description":"<b64>"}}
{"type":"relay","message":{"type":"input.event","t":48999000,"kind":"click","x":0.4,"y":0.6,"button":"left"}}
{"type":"relay","message":{"type":"control.started","control_id":"c1"}}
```

* `permission.reset` (6.19): `permission` is `screen`, `accessibility` or `input`. The service acts only when the last
  `helper.permissions` says that one is missing, only on the helper's own bundle id, and answers `permission.reset_done`
  (`ok:false`: refused or `tccutil` failed). The Windows helper never sends it.
* `helper.permissions`: sent after `helper.hello` and on every change.
* `lab.watch | join | check | cancel | confirm | leave` (macOS helper only; section 14, "The set-up window").
* `device.rename`: the name typed in the set-up window; the agent saves it in its config, re-announces itself and answers with `device.state`.
* `capture.state.status`: `running|stopped|denied|unavailable`; the service turns these into `device.connected` / `device.lost`, passing `code` and `resuming` (6.20) through.
* `stream.text.text` is any section-8 text message (`config`, `audio`, `audioOff`); the service keeps the latest per stream and
  sends it to hosts as they connect.
* `relay.message` is passed to the host: only `input.event`, `gaze.calibrated`, `gaze.skipped`, `control.started`, `control.denied`, `device.connected`, `device.lost`, `device.levels`, `device.info`, `command.result`, `test.progress`, `activity.event`.
* `helper.controls`: after `helper.hello`, the capabilities this Mac has. The service keeps only names it knows and adds its own power commands.
* The Swift helper (`helper/`) implements this section; `tests/fixtures/helper_ipc.json` holds one example of every message
  (and two media frames), and both `tests/helper_fixture.rs` and `helper/Tests/HelperMessagesTests.swift` parse each and write it
  back unchanged, so the two sides cannot drift. Add a message to the fixture when you add one to either side.
* Frame stamps: the helper stamps a frame with the capture time the OS gave the buffer (host-time clock), mapped as above
  (`AgentClockMap`), not with the time it left the encoder. A screen that stops changing sends nothing, so the helper re-encodes
  the last picture after 1 s idle (and within 250 ms when a key frame is waiting), keeping the stream alive and answering
  `keyframe` on a still screen.
* Back-pressure: a delta video frame or audio block that would queue behind more than 4 MiB is dropped and a key frame is
  requested from the encoder; text messages and key frames are never dropped.
* `capture.state.device` names used: `screen`, `camera`, `mic`, `sound`, `input` (the event tap), `speaker` (talk-back). With no Input
  Monitoring permission, `input` is `denied` and no `input.event` is sent; with no Accessibility permission, `control.start`
  is answered `control.denied{reason:"accessibility_not_granted"}`.
* Talk-back with no headset: the helper turns on voice processing (echo cancellation) and, while `talk.on` lasts, takes the
  microphone from that same audio path (only it is echo-cancelled) instead of `MicrophoneTap`; the `mic` stream is continuous.
* Overlay: the helper draws marks in a borderless, click-through, all-spaces panel and excludes it from the screen capture
  (`SCContentFilter(excludingWindows:)`). The agent draws **nothing** of its own; the OS's own camera/mic/screen-recording indicators stay.

## 10. Clock sync

All agent stamps (frames, audio blocks, `input.event.t`, `session.started.t_agent_us`) are on the agent's monotonic clock:
microseconds since the agent process started. The host maps them onto its take clock:

1. Every second send `clock.ping{id,t1}` with `t1` = host take-clock microseconds at send. The agent replies at once with
   `t2` (agent clock when the ping was read) and `t3` (agent clock when the pong is sent). Let `t4` be the host clock when the pong arrives.
2. For each exchange: `rtt = (t4 - t1) - (t3 - t2)`; `offset = ((t2 - t1) + (t3 - t4)) / 2` = agent clock minus host clock.
3. Keep the last ~16 samples and **use the offset of the minimum-rtt sample** (queueing only adds delay), the same idea as
   `PhoneAudioAligner` (it also lets its least-delay offset creep up by at most 200 ppm per second so a real drift is followed: do the same).
4. Host time of an agent stamp = `stamp - offset`. Re-estimate continuously; never step backwards by more than a few milliseconds
   without re-anchoring the audio (see `PhoneAudioAligner.reanchorSeconds`).

`src/clock.rs` (`Sample`, `OffsetEstimator`, `PingTracker`) is the reference.

## 11. Local admin commands (`grlab`)

`grlab pair | status | setup | unpair <host>` talk to the running agent over an owner-only Unix socket
(`/var/run/greenroomlab/admin.sock`) with one JSON line each way: `{"cmd":"pair.open"}`, `{"cmd":"status"}`,
`{"cmd":"unpair","host":"Control room A"}` `{"cmd":"setup.show"}` answered by `{"ok":true,"data":{...}}` or `{"ok":false,"error":"..."}`.
`status` includes `permissions` when known, `live` (`{on, key}`: a web session, and the kept server key's id), `lab` (the lab's name, or null) and `care` (true while a request of the lab's is being carried out; `grlab update` then waits). `grlab join | leave` use `lab.*` (section 14). `grlab setup` run without root cannot reach the socket, so it asks the helper directly (`GreenroomLabHelper --show-setup`).
This is not a network interface; the host never uses it.

**Recording to the laptop** (README, "Recording to the laptop's disk") is asked for here only, as `record::Command`:
`{"cmd":"record.start","take":1,"session":"local","name":null,"screen":true,"camera":true,"mic":true,"sound":true}`,
`record.pause`, `record.resume`, `record.stop`, `record.state`, `record.list`,
`{"cmd":"record.delete","session":"local","take":1}`, `record.finish`. `status` includes `recording` (true or false).
No host message starts or stops one, and one made this way is never uploaded (a web session's is: `server/lab/API-live.md`, "Uploading"). `grlab install`, `uninstall` and `update` ask `status` first and refuse while it
says `recording`. `record.list` marks a finished take that has raw files left with `kept` and `problems`; `record.state`'s
`last` has the same two. A recording with no host session runs a capture of its own: `capture.start` to the
helper with no `session.started` to any host, and its `input.event`s go to the file only. A `session.start` then takes
that capture over (`session_active` if it asks for less than is being recorded, or for a preview). The section 9
messages are unchanged.

**Windows:** the named pipe `\\.\pipe\greenroomlab-admin`, open to SYSTEM and elevated administrators only, so run
`grlab pair|status|unpair` in an administrator PowerShell. `grlab setup` does not ask the Windows helper: there are no
permissions to grant but the camera and microphone switches in Settings.

### Installing on Windows

`irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 | iex` in an administrator PowerShell (`docs/lab/install.ps1`).
`grlab install` puts `grlab.exe` and `grlab-helper.exe` in `C:\Program Files\Greenroom Lab` (added to PATH), keeps state in
`C:\ProgramData\Greenroom Lab` (SYSTEM and Administrators; the key SYSTEM only), creates the auto-start LocalSystem service
`GreenroomLab` (restarted on failure) and allows TCP 8770, UDP 5353 and UDP 8771 (live web sessions) in the firewall. `grlab uninstall [--purge]` reverses it.
`grlab join` and `grlab leave` run in the same administrator PowerShell (section 14).
Updates (6.11) take `grlab-windows-<x86_64|arm64>-<v>.zip`: the files are staged beside the install folder, a detached copy of
the old `grlab.exe` (`update-apply`) stops the service, swaps them, starts it and rolls back as above.

## 12. What the Swift host must do (checklist)

1. Make and keep a self-signed P-256 identity; pin the agent's fingerprint (verify block); accept any certificate only while pairing.
2. Browse `_greenroomlab._tcp` on the normal network; read `id`, `name`, `v` from TXT.
3. Pair: `pair.request` (the code appears on the tester's screen), then SPAKE2/Ed25519 + HMAC exactly as in 5 (link `liblabpairing.a` through `labpairing.h`, wrapped by `LabPairingFFI.swift`; CryptoKit cannot do it).
4. Per device: control connection, then `clock.ping` every second from the first second.
5. `session.start`, wait for `session.started`, open the media/talk streams with the same `session_id`; decode with the existing `WifiCamDecoder`/`WifiMicIngest`.
6. Map agent stamps with the min-RTT offset; write them on the take clock.
7. Treat a refusal on the first read as "not paired"; show `unpaired`, `busy`, `silent` in plain words.
8. Log host-side events (`mark.*`, `talk.*`, `control.*`, `device.connected/lost`) on the take clock itself.

## 13. This Mac (`grlab run --this-mac`, macOS; spec R54)

The control-room Mac as a machine. The agent and helper are the ones above, started by Greenroom Lab, with nothing installed.

```
grlab --state-dir DIR run --this-mac --port 0 --name "This Mac" --trust-host FILE
GreenroomLabHelper --socket DIR/helper.sock --this-mac --leave-out-pid <Lab's pid>
```

* Loopback (127.0.0.1) only; no Bonjour, updater, power commands or network keeper. `DIR` is made 0700.
  `--this-mac` needs `--state-dir` and `--trust-host`; `--trust-host` without it is an error.
* `FILE` is `{"fingerprint","id","name"}` (public values; fingerprint 64 lowercase hex). That host and no other is
  trusted, and the trust file in `DIR` is neither read nor written.
* The only line on stdout, once it is up (logs go to stderr, which the starter must drain):
  `{"event":"ready","port":N,"device_id":"…","fingerprint":"…","helper_socket":"…"}`
* The agent ends when its stdin does. The helper ends when its socket closes, and after 20 s without reaching it.

**What is asked of it** is an allow list (`src/this_mac.rs`); everything else, known or not, is refused with code `this_mac`:

| Allowed | |
|---|---|
| streams | `control`, `screen`, `camera`, `mic`, `sound` (`session.started.streams` never has `talk`) |
| messages | `clock.*`, `session.start/stop`, `setup.show`, `mark.*`, `pointer.*`, `gaze.calibrate`, `web.open/close`, `control.*`, `command` |
| commands | `apps.list`, `apps.open`, `apps.open_url`, `permissions.ask` |
| capabilities | those commands, `preview`, `system_audio`, `pointer`, `capture.autoresume`, `web`, `activity`, and `this_mac` |

How a refusal looks: a `command` gets `command.result` `{"ok":false,"code":"this_mac"}`; any other message gets
`error{code:"this_mac","fatal":false}` (`agent.update` too); a `talk` connection gets the same with `fatal:true`;
`pair.request` and `pair.spake` get `pair.failed{"reason":"this_mac","tries_left":0}`.

The agent also drops the helper's `device.levels` and `device.rename`, answers `permission.reset` with
`permission.reset_done{ok:false}` (the helper then clears its own entry), and hangs up on a helper that a newer one
replaces.

**The helper** (`--this-mac`, or any copy whose bundle id ends in `.thismac`):

* Never looks at or starts the LaunchAgent job, and never reconnects.
* Its bundle id is the installed one plus `.thismac` (`Lab/scripts/build-this-mac.sh`), so its permissions are its own.
  It must be started through LaunchServices (`NSWorkspace.openApplication`, a new instance) for macOS to count them
  as its own. It restarts itself the same way after a grant that needs a new process (a new pid), and keeps its
  socket and Lab's pid in its own defaults, for macOS's "Quit & Reopen", which passes no arguments.
* Picture and sound leave out the application of `--leave-out-pid`, windows opened later included. Until
  ScreenCaptureKit lists it, nothing is captured: `device.lost` `code:"failed"`, `resuming:true`, then retried.
* Clicks, scrolls and pointer positions on that app's windows (the window under the pointer decides) and keys while it
  is in front are not reported, nor counted as the tester being there; it is never an `activity.event` app. Esc still
  skips a calibration.
* Reads no volume, brightness or Bluetooth.

## 14. Joining a lab (`grlab join`; spec docs/specs/lab-admin.md LA5)

Not part of the host protocol: the agent talks to the lab's server over HTTPS. Direct pairing is unaffected, and
`run --this-mac` never joins, so it takes none of what a lab may ask. Code: `src/lab.rs`, `src/care.rs`, `src/agent_care.rs`.

**Server.** A build constant, `lab::SERVER`, Lab's Development address in release builds since 0.1.13. Debug builds have the placeholder (`https://greenroom-lab.invalid`), with which
`join` answers "Labs are not available yet" and nothing is sent. Debug builds have a hidden
`join --server URL` (https, or http to 127.0.0.1 / localhost); a release build ignores it.

**Who makes the requests.** The service: on Windows only SYSTEM can read the identity key. `grlab join | leave` are
an administrator's and ask it over the admin socket: `lab.join {server?}` → `{code, expires_in_s}` or `{already}`,
`lab.joined` → `{state, lab?, trouble?}`, `lab.confirm {yes}`, `lab.leave` → `{lab, told}`.

**Requests.** `POST`, JSON, `content-type: application/json`, to `<server>/api/labs/agent/…`:

| Path | Body | Answer used |
|---|---|---|
| `join` | `key` (SPKI DER, base64), `fingerprint`, `name`, `kind` ("MacBook Air"; `Mac`/`PC` when unknown), `os` ("macOS 15.2", "Windows 11"), `version` | `code` (six digits, or refused), `expires` (ms) |
| `joined` | `fingerprint` | `state`: `waiting`, `expired`, `claimed` with `lab` |
| `confirm` | `fingerprint`, `yes`, `live` (1, on macOS and Windows) | with yes: `laptop` (1 to 64 of `A-Za-z0-9_-`) and maybe `permit_key`. A lost answer is asked for once more |
| `here` | `laptop`, `version`, `care` (1), `live` (1), `health` | `state`: `linked`, or `removed`; with `linked`, maybe `do: {id, name}` and `permit_key` |
| `did` | `laptop`, `id`, `state`, `reason?`, `left_open?` | the status only |
| `leave` | `laptop` | the status only |
| `asleep` | `laptop` | none: nothing in the answer is read (below) |
| `live` | `laptop`, `live` (1), `got`, `rec?` | the live session, if one wants this laptop (`server/lab/API-live.md`; up to 64 KB) |
| `signal` | `laptop`, `session`, `person`, `conn`, `kind`, `data` | the status only |

The last two and `permit_key` (kept once, never replaced) are for live web sessions: `PROTOCOL-live.md`.

Error answers are read for their `code` only (`clock`, `expired`); the server's words are never shown.

**Fingerprint.** `lab::key_fingerprint`: lower-case hex SHA-256 of the public key's SPKI DER. It is **not** the
certificate fingerprint of sections 2 and 5 (`identity::fingerprint`), though the key is the same one.

**Signature.** `x-lab-time` (ms), `x-lab-nonce` (16 random bytes, hex), `x-lab-signature` (base64 of an ASN.1 DER
ECDSA P-256 / SHA-256 signature) over these seven lines, joined with `\n`, none after the last:
`greenroom-lab-agent-v1`, the server's host name (lower case, its port only when not 443), `POST`, path, time, nonce, hex SHA-256 of the body bytes.
`tests/data/lab-signature.json` is a shared vector (throwaway key).

**HTTPS** is the system `curl`: `-q` (no `.curlrc`), https only, no redirects, 10 s to connect, 15 s in all, answer
at most 8 KB (64 KB for `live` only). The address, headers and body go in as a config on standard input, never as arguments.

**Membership** is `lab.json` in the state folder, written like the trust store (0600; Windows: SYSTEM). It survives
updates; `uninstall` removes it, with or without `--purge`, after asking the running service for one `lab.leave`
(5 s at most, and a failure changes nothing about the uninstall). Missing or damaged means "in no lab". The lab's name is
stripped of control and direction characters and cut to 60 before it is kept or printed.

**Here.** While in a lab the service sends `here` about every 60 s (±15 %), and at once after joining. After a
failure the gap doubles, to 10 minutes. Only a `200` changes anything: `{"state":"removed"}` forgets the lab, and
`do` with `linked` is a request (below). Each request has a thread of its own, so nothing else waits on the server.

**Terminal.** `join` shows the code, asks `joined` every 3 s, says that the lab's admins will be able to update,
restart, lock and reset this Mac (or PC), then asks `Join <lab>? (y/n)`. Ctrl-C exits 130 and, at the
question, answers no. No input is a no. Ten minutes unanswered ends it.

**The set-up window** (macOS) does the same over the helper link. The service makes the requests, exactly as for Terminal.

```json
-> {"type":"lab.watch"}
<- {"type":"lab","event":"state","lab":"Northside Lab"}          no "lab": in none. Again on every join and leave, whoever made it
-> {"type":"lab.join"}
<- {"type":"lab","event":"code","code":"482913","expires_in_s":600}
-> {"type":"lab.check"}                                           every 3 s while the code shows
<- {"type":"lab","event":"waiting","trouble":true}                or "expired", or {"event":"claimed","lab":"Northside Lab"}
-> {"type":"lab.confirm","yes":true,"auth":"<64 hex digits>"}     "No": yes false, no auth
<- {"type":"lab","event":"joined","lab":"Northside Lab"}          or "declined"
-> {"type":"lab.leave","auth":"<64 hex digits>"}
<- {"type":"lab","event":"left","told":true}
-> {"type":"lab.cancel"}                                          the window's join is dropped; no answer
<- {"type":"lab","event":"failed","what":"join","reason":"offline"}
```

`what` is `join`, `confirm` or `leave`. `reason`: `offline`, `clock`, `too_many`, `refused`, `server`, `unavailable` (no
labs in this build, the control-room Mac, not a Mac), `busy` (a Terminal join is going, or a password box is up),
`not_allowed` (no administrator's password), `expired`.

**An administrator's password.** The helper is any program of the person logged in, so nothing it says is believed.
`lab.join`, `lab.check` and `lab.cancel` join nothing and need none. A yes to `lab.confirm`, and `lab.leave`, are
carried out only after the service (root) has asked macOS itself (`src/admin_auth.rs`): the helper makes an empty
authorisation in the person's session (`AuthorizationMakeExternalForm`, 32 bytes, `auth`), and the service asks for the
right `com.sibhimanyu.greenroom.lab.agent.membership` on it. macOS shows its password box, checks the name and password
and answers yes or no; no password reaches Lab. The service writes the right again before each use (group `admin`, not
shared, no timeout), because any user may add a right that is not there yet. A service that is not root allows nothing.
The join being confirmed and the lab named in the box are fixed before the password is asked; if another join replaced
it meanwhile, nothing is joined. A window join never takes the place of a Terminal join; Terminal takes anybody's.
The code is sent to the helper only, and neither it nor `auth` is logged.

**Going to sleep** (LA12). When the system is about to sleep (a closed lid, Sleep from a menu or from the crew, a low
battery), a laptop that is in a lab sends one signed request and then lets it sleep:

```json
-> POST /api/labs/agent/asleep {"laptop":"lp_1"}
<- {"state":"linked"}                                            or "removed"
```

The agent holds the system's notice only until that call is over, 3 s at most, and never refuses the sleep. It is best
effort: with no network, or when the machine gives no notice (power cut, crash), nothing arrives and the laptop is only
silent. There is no message for waking: the next `here`, sent at once on wake, says it. Between the notice and the wake
the agent sends no `here`.

For the server: keep the signed time (`x-lab-time`) of the last `asleep` on the laptop. The laptop **is asleep** while
no `here` signed later than that has arrived (a `here` signed earlier can arrive after it, and changes nothing;
`live` polls change nothing). The crew then reads "<name> is asleep. Open its lid or press a key."; a laptop that only stopped answering "has not been heard" (docs/specs/lab-words.md). The call
changes nothing else: no health, no `seen`, no `do`. An older server answers 404, which changes nothing.

### A lab laptop stays reachable (LA15)

What `here` says more, in `health` (a server that does not know a key ignores it):

| key | what |
|---|---|
| `screen` | `"on"` or `"off"`: the display sleeps. macOS only |
| `locked` | `true` while the screen is locked or nobody is logged in |
| `on_battery` | `true` on battery |
| `wake_mac` | `"aa:bb:cc:dd:ee:ff"`: the hardware address of the interface that reaches the server now, for the wake signal (6.17). Never shown on a page or logged |

What the `linked` answer of `here` may say more:

| key | what the laptop does | absent |
|---|---|---|
| `stay_online` | `false`: it is not kept awake for being plugged in | on |
| `wake_before` | the start times (ms) of this laptop's coming bookings. It sets its own wake-up 10 minutes before each of the next five in the coming week, and removes the ones no longer listed | none |

**Plugged in and in a lab, it does not sleep** (`stay_online`): macOS holds `caffeinate -s`, which macOS itself applies on
the charger only; Windows asks to stay on while on AC. The display is not held, so it turns off and locks as set. It ends
with the agent, on leaving and on `removed`. No energy setting is changed. A closed lid or Sleep still sleeps.

**Wake-ups** are `pmset schedule wake` with the owner `com.sibhimanyu.greenroom.lab.agent`. The agent keeps a list of those it
made and cancels only those, one by one; others' are never touched. Windows: none.

**Two more requests** (`do`, answered by `did` like the others; carried out during a session or a recording too):

| `name` | `do` also has | What happens | Fails with |
|---|---|---|---|
| `screen_on` | | the display is turned on for a few seconds, then its own settings go on. It does not unlock | `not_installed`; Windows: `other` |
| `wake` | `mac` | a wake signal (6.17) to this laptop's own network only, port 9 | `not_installed`; `other` for an address that is not six bytes of one device, or when nothing could be sent |

**For the server.** Store per laptop the last `wake_mac` and show it to nobody. `wake` is handed to another laptop of the
**same lab** that is online, plugged in, and whose `here` came from the same public address, and `mac` is only ever the
`wake_mac` that the sleeping laptop itself reported. `done` means the signal was sent, not that anything woke: watch for the
sleeping laptop's `here` for 30 seconds. Send `stay_online` from the laptop's setting, and `wake_before` on every `here`
(the laptop removes what is no longer listed). The host turns a screen on from the session with the command
`power.display_wake` (PROTOCOL-live.md); an admin with `screen_on`.

### What a lab may ask of a laptop (LA7)

```json
-> here {"laptop":"lp_1","version":"0.1.0","care":1,
         "health":{"session":false,"permissions":{"screen":true,"camera":false,"mic":true,"accessibility":false,"input":true},
                   "battery":80,"charging":false,"disk_free":1234,"update_failed":"start",
                   "waiting":{"count":1,"bytes":1234}}}
<- {"state":"linked","do":{"id":"c1","name":"reset"}}
-> did  {"laptop":"lp_1","id":"c1","state":"started"}
-> did  {"laptop":"lp_1","id":"c1","state":"done","left_open":["Notes"]}
```

`session` is always there. What is not known is left out: `permissions` without a helper (a PC reports `camera` and
`mic` only), `battery`, `charging` and `disk_free` (bytes) until the helper has said them, `update_failed` unless an
update failed (it goes once the running version is another one). `waiting` (CR33; `protocol-examples/here.json`) is
the recordings not up yet: how many, and their bytes on disk, raw files included; not the one being recorded. Left out
when there are none, so an older agent and an empty disk read the same.

**Deleting a waiting recording** needs no message of its own: once its owner has deleted it for good, the laptop's
upload calls are answered `deleted_for_good` and it removes its copy, whether or not the upload had begun. Never one
being recorded. How soon: with nothing on, at its next try (5 s after the last, doubling to 10 min while tries fail;
again at once after a wake or a network change); while a session is on, within 4 min. A long upload of another
recording is finished first.

**What is read of `do`.** `id` (1 to 64 of `A-Za-z0-9_-`) and `name`. Nothing else in the answer is read: no
address, version, path or text from the server is ever used.

| `name` | What happens | Needs |
|---|---|---|
| `update` | the newest release is found as `grlab update` finds it, then the path of 6.11 with all its checks and rollback | the installed service |
| `restart_agent` | macOS: `launchctl kickstart` of the helper, then the service. Windows: a detached `grlab restart-service` stops and starts the service | the installed service |
| `restart`, `sleep` | the service's power commands (6.14) | the installed service |
| `lock` | the helper's `power.lock` | a helper |
| `reset` | the helper's `test.prepare` with `quit_apps`, `skip_unsaved` and `clear_clipboard`: unsaved work stays open, no file is touched, the agent, the helper and the system's own parts are not quit | a helper |

Any other name is answered `failed` / `unknown` and nothing is done.

**`state`** is `started`, `done`, `failed` or `busy`. **`reason`**, with `failed`: `download`, `checksum`, `signature` (LA16), `start`
(did not start, went back), `newest` (nothing newer), `not_installed`, `no_helper`, `unknown`, `other`.
`left_open` (only after `reset`) is at most 5 app names of 60 characters, cleaned like the lab's name; it is held in
memory only, never written to disk or logged, so a `did` sent again after a restart goes without it.

**Busy.** While a session runs (a preview is not one; it is ended), an update runs (also one by `grlab update`, or
an unconfirmed one less than 5 minutes old) or another request is being carried out, the answer is `busy` and
nothing is done. The check and the claim are made under the lock `session.start` takes, so no session can begin in
between; from then until the request ends, `session.start` gets `error{code:"busy"}` (`updating` during an update)
and a host's `agent.update` is refused. A busy `update` is not remembered, so the same `id` runs when it comes
again; any other busy request is over.

**Once only.** `care.json` in the state folder (written like `lab.json`) holds the request under way, the ids
already finished (the last 64) and the `did`s not yet sent. It is written before anything is done; if it cannot be,
nothing is done. An id seen before is not carried out again. `started` is sent first. A `did` that cannot be sent
goes again before the next `here`, oldest first; a 400, 404, 409, 410 or 413 drops it. Leaving, or being removed,
clears everything.

**After a restart.** A `restart` or `restart_agent` that was under way is `done`: the agent came back. `update` is
`done` only when the running version is newer than the one it began from (asked once the new version has confirmed
itself), else `failed` / `start`. A `lock`, `sleep` or `reset` is `failed` / `other`: it is not known that it finished. A
`restart` or `restart_agent` or update that has not ended the service after 120 s is `failed` / `other`.

## 18. A lab's Mac, without pairing (spec docs/specs/lab-crew.md CR39 step 2; macOS agent)

A linked Mac app is one more page of an ordinary lab session (`server/lab/API-live.md`, "The Lab Mac app: one session
with the web"). Browsers and Macs are members alike, in any number and mix. No code is typed and **nothing is written to
the trust store**. Paired Macs outside a lab's session are unchanged. The step 1 `macorder` and `mac_ready` are gone.

**What the laptop reports.** `here` carries `mac: 2`, `tls` (its certificate's SHA-256) and `bonjour` (the `id` in its
TXT record).

**Getting in.** Every connection sends `open` with `permit`, a signed `mac` permit for this Mac's certificate
(`{"kind":"mac","kid","laptop","session","person","role","fp","iat","exp"}`). It is let in when, and only when: the
laptop holds the session with a good, current signed order; the permit's signature, kind, laptop, session and expiry
check out (30 s allowance, the server's time); `fp` is the certificate of this connection; and `person` is in the
order's `crew` with exactly `role` (`host`, `operator`, `moderator`). A certificate that never paired and fails this gets
`error{code:"not_paired"}`; a good permit while something else has the laptop gets `busy`. A certificate that has
paired and shows a good permit is a member like any other.

**The control stream** (open it first; the others are refused without it). The agent sends `hello` (`session_id` is the
lab's session, `capabilities` empty) and then speaks exactly what a browser's `keys` channel carries
(`PROTOCOL-live.md` 3): `ready`, `state`, `device.levels`, `device.info`, `command.result`, `test.progress`, `heat.*`,
`denied`, `alive`, `bye`. The Mac sends the page's messages there, one JSON object per text frame, with `n` and `at`:
`permit`, `control.*`, `pointer.*`, `mark.*`, `device.set_*`, `command`, `identify`, `calibrate`, `permission.ask`,
`heat`, `talk.on`/`talk.off`, `keyframe`. `control.click` is `down` or `up`; send `control.hold` while something is held.
`clock.ping` is answered, and something must be sent at least as often as on a paired link (`silent`). Anything else of
this document (`session.start`, `control.start`, `recording.state`, `agent.update`, ...) gets
`error{code:"not_allowed"}`: control, talk and recording are the server's word, for Macs and browsers alike.

**Pictures and voice.** `open` with `stream` `screen`, `camera`, `mic` or `sound`, and `session_id` the lab's session:
the frames of sections 8 and 9 as for a paired host, from the one capture that browsers and the recording share (never
encoded twice; `keyframe` on the stream as usual). `talk`: Opus blocks as in section 8; played and recorded only while
the server says it is this person's turn, with the same short hold as a browser's (CR50).

**Renewing and ending.** About every minute send the new permit: `{"type":"permit","permit":"…"}` (a bad one extends
nothing). The connection closes with `bye` (`permit_expired`, `role`, `removed`, `session_over`) and then
`error{code:"access_ended"}`: 30 s after the last permit ran out, at once when the person leaves the crew or changes
role, or when the session ends or this computer leaves the lab. Its other streams close with it. After a role change,
connect again with a new permit.

**Strangers.** At most 32 connections may be open without having sent an accepted `open`; more are closed at once.
The 10 s handshake and 5 s first-message limits are as before.

# Trial: the agent's H.264 and Opus straight to a browser over WebRTC (CR18, CR31, CR34)

A throwaway measurement, not product code. Run on 2026-12-31 on one Apple Silicon Mac, everything on loopback.

**Verdict: yes, with conditions.** Frames go from a Rust sender into Chrome with nothing re-encoded, at little CPU.
It is not yet shown to work over real Wi-Fi, in Safari, on Windows or on Intel Macs.

```
./run.sh "--seconds 45" "--seconds 45 --loss 1" "--seconds 45 --delay 50" "--case stolen"
```

It makes 10 s of synthetic media in a temporary folder (ffmpeg testsrc2 with the frame number as black and white blocks,
a 440 Hz tone), starts the sender, opens `receiver.html` in headless Chrome with a throwaway profile, prints one JSON
line per case and deletes the folder. `cargo test --release` checks the frame adapter and the permission rules.

## Library: str0m 0.26

| | str0m 0.26.0 | webrtc-rs 0.21.5 |
|---|---|---|
| Licence | MIT or Apache-2.0 | MIT or Apache-2.0 |
| Upkeep | about monthly releases, latest 2026-11-22 | very active; new sans-I/O rewrite, async API first stable in 0.20 (2026-07), 0.22 in alpha |
| H.264 passthrough | yes (`Writer::write` takes an Annex B frame) | yes |
| Data channels | yes | yes |
| Shape | sans-I/O: our own socket, our own loop, no tasks | Tokio tasks |
| Crypto | OS backends or aws-lc / RustCrypto; **no ring, no rustls** | ring and rustls by default |
| TURN client, mDNS | neither | both |

Sources: [str0m](https://github.com/algesten/str0m), [webrtc-rs](https://github.com/webrtc-rs/webrtc),
[announcement of the rewrite](https://webrtc.rs/blog/2026/07/31/announcing-webrtc-v0.20.0.html).

str0m was chosen for its small, steady surface and because the loss, delay and permission hooks are simply our code.
webrtc-rs is the one that matches our ring choice, and is the fallback; it was read about, not run.

**Crypto.** The trial uses `str0m-apple-crypto` (and names `str0m-wincrypto` for Windows, never compiled here).
`str0m-rust-crypto` 0.7.0 was tried first and still compiles aws-lc, because it turns on dimpl's `rcgen` feature.
The Apple backend needs a Swift toolchain to build. ring stays in the agent for signatures.

Cost: 78 crates in the tree, a 6.0 MB release binary for the whole trial.

## The adapter the real agent needs

The helper emits length-prefixed NAL units plus an avcC record. str0m wants Annex B: swap lengths for start codes and put
SPS and PPS ahead of each key frame (`src/media.rs`, `annexb`). Opus packets go in as they are. A browser key frame
request arrives as `Event::KeyframeRequest` and maps to the helper's `requestKeyframe()`.

## Numbers

1920x1080, 30 fps, H.264 High, no B-frames, key frame every 2 s, **6.1 Mbit/s** (our encoder averages 3.5 with a 6 peak,
so this is the heavy end), made with `h264_videotoolbox`. 45 s per run.

**Delay** here is from the sender handing a frame to WebRTC to Chrome's expected display time of that frame, matched by
the number in the picture, same clock. It leaves out screen capture, encoding and a real monitor, and headless Chrome
has no real vsync. Runs differ by about 10 ms (two clean runs: 21 and 29 ms at the median).

**Shown** is the share of sent frames the page actually presented. Chrome decoded nearly all of them in every run; frames
that arrive late in a bunch are decoded and never shown, so this is the honest measure of smoothness.

Loss applies to each datagram in both directions; delay is one way, applied in both directions (50 ms is a 100 ms round trip).

| Loss | One-way delay | Delay p50 / p95 ms | Shown | Freezes | Jitter buffer ms |
|---|---|---|---|---|---|
| 0 | 0 | 21-29 / 22-30 | 99% | 0 | 8 |
| 0 (Chrome's default buffer) | 0 | 36 / 37 | 99% | 0 | 8 |
| 1% | 0 | 40 / 42 | 97% | 0 | 10 |
| 3% | 0 | 41 / 43 | 87% | 3, 0.7 s | 19 |
| 1% | 5 | 52 / 53 | 97% | 0 | 10 |
| 3% | 5 | 40 / 56 | 89% | 0 | 18 |
| 1% | 25 | 52 / 84 | 83% | 2, 0.4 s | 19 |
| 0 | 50 | 78 / 80 | 99% | 0 | 8 |
| 1% | 50 | 70 / 170 | 60% | 4, 1.0 s | 43 |
| 1%, buffer default | 50 | 91 / 156 | 66% | 6, 1.3 s | 43 |
| 1%, buffer 200 ms | 50 | 278 / 279 | 99% | 0 | 181 |
| 3% | 50 | 151 / 186 | 46% | 15, 3.6 s | 88 |

Unless said otherwise the page sets `jitterBufferTarget = 0`.

- **Time to first picture:** 0.5-0.6 s on a clean link, 0.8-1.0 s at 50 ms delay, from creating the connection. About
  0.2 s of it is ICE gathering and 0.2 s the two 200 ms signalling polls (page and agent). A slower server poll adds
  directly. Signalling is not delayed by the simulation.
- **Data channel round trip** (p50 / p95 / worst, ms):

  | Case | Pointer (unordered, no resend) | Keys (reliable, ordered) |
  |---|---|---|
  | clean | 0.9 / 1-3 / 10 | 0.9 / 1-3 / 4 |
  | 50 ms delay | 101 / 102 / 106 | 101 / 103 / 105 |
  | 1% loss | 1.0 / 4 / 14 | 1.0 / 8 / **1001** |
  | 3% loss, 50 ms | 101 / 102 / 104 | 101 / 315 / **1201** |
  | 3 s blackout | 0.9 / 3 / 1156 | 0.9 / 1287 / **2786** |

  Pointer messages lost: about 2% at 1% loss, 5% at 3%, as expected.
- **Sender CPU:** 1.0-2.1% of one core per viewer (encryption, packets, the signalling stand-in; no encoding).
- **Frames dropped by the decoder:** 0 in every run. NACK and resend repaired all loss without a key frame request.
- **Audio:** 1% loss conceals about 1% of samples, 3% about 2.5-3%. Audio is not resent.
- **Key frame on request:** with a 3 s blackout Chrome sent 2 requests, the sender skipped to a key frame and the picture
  came back; total freeze 3.0 s.

## Binding the browser's certificate to the permission (CR34)

1. The page makes its certificate, takes the `a=fingerprint:sha-256` of its offer and asks the server to sign a
   permission: laptop, session, person, role, fingerprint, expiry (at most 2 minutes).
2. Before answering, the agent checks signature, laptop, expiry, and that every fingerprint in the offer is that one.
3. It then calls `rtc.direct_api().set_remote_fingerprint(..)` with the **permission's** value, so str0m ends the
   connection if the DTLS handshake shows another certificate.

| Case | Result |
|---|---|
| right certificate | picture, sound, both channels |
| permission names another certificate | refused before answering: "the offer is not from the permitted certificate" |
| expired permission | refused: "expired" |
| stolen permission, offer rewritten to match it | answered, then DTLS fails: "remote fingerprint no match"; 0 frames, 0 channel messages |

Not done here: renewal (send a fresh permission with the same fingerprint over the reliable channel and close when the
old one runs out), per-role filtering of channel messages, refusing a replayed offer. The browser gets the agent's
fingerprint from the answer the server relays; signing the answer with the laptop's enrolment key would let the page
check it is really that laptop.

## What browsers and systems require today

**Chrome.** The Local Network Access prompt covers fetch and subresources since Chrome 142, and has since been announced
for WebSockets and WebTransport. For WebRTC it is still listed as *Proposed*
([status entry](https://chromestatus.com/feature/5065884686876672), [blog](https://developer.chrome.com/blog/local-network-access),
[WebSockets intent](https://groups.google.com/a/chromium.org/g/blink-dev/c/O6GMKt44Ups)). So an https page can connect
today with no prompt. Expect one later: it needs a secure context, and the page must explain a refusal.

**mDNS-hidden addresses.** Without camera or microphone permission, Chrome and Safari put `<uuid>.local` in place of
local IPs. The agent need not resolve them: it puts its real addresses in the answer, the browser's checks arrive, and the
agent learns the browser's address from them (peer-reflexive,
[draft section 5](https://datatracker.ietf.org/doc/html/draft-ietf-mmusic-mdns-ice-candidates-03)). Seen here: Chrome
offered 3 `.local` candidates and str0m connected. It needs UDP from browser to agent to get through.

**Safari.** WebKit has long withheld host candidates from pages without capture permission
([WebKit blog](https://webkit.org/blog/7763/a-closer-look-into-webrtc)), later replaced by mDNS names
([bug 174500](https://bugs.webkit.org/show_bug.cgi?id=174500)). Local Network Access is being built in WebKit
([pull request](https://github.com/WebKit/WebKit/pull/72725)); no release with a prompt for WebRTC was found. **Safari was not
run**, including whether it accepts 1080p under the `profile-level-id` it offers.

**macOS permission for the agent.** Local network privacy does not apply to launchd daemons, root, or tools run from
Terminal ([TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)); our
agent is a LaunchDaemon. The exemption does **not** cover launchd agents, so the socket must not move into the per-user
helper. The application firewall is separate: it may ask, or block, for an app not on its list; signed software is
allowed automatically when that setting is on
([Apple](https://support.apple.com/guide/mac-help/change-firewall-preferences-on-mac-mh11783/mac)). This Mac's firewall is
on, and the trial bound loopback only, so **neither prompt was tested**. Sign the agent and check it on a second machine.

**Windows.** `grlab install` opens TCP 8770 and UDP 5353 only (PROTOCOL.md). WebRTC needs a UDP rule for the program
(or a fixed UDP port). One UDP port can serve all viewers.

**Office Wi-Fi with client isolation.** Laptop and browser cannot reach each other, so a direct connection fails however
it is signalled. It takes a relay (TURN). str0m has no TURN client, but the browser's own relay allocation is usually
enough: the server gives the page `iceServers`, and the agent adds a STUN-learned address as a candidate so the relay
will let it through. Not tried. The page should say "these two cannot reach each other on this network".

## Before building on this

- **Pacing and bitrate.** The trial sends each frame in one burst and never lowers the rate. Loopback forgives that;
  Wi-Fi may not. Turn on str0m's bandwidth estimate and pacer, and give the helper a way to change its bitrate.
- **Loss with delay** is poor at a zero buffer. On one LAN the delay is small; over a relay or bad Wi-Fi let the buffer
  grow (between 0 and 200 ms) instead of pinning it to 0. str0m was not seen to offer forward error correction.
- **Reliable key messages can stall for a second or more** after loss (SCTP retransmission timers), and after an outage
  queued pointer moves wait too. Stamp control messages and drop stale ones; check that a key-up is never left hanging.
- **Still to try on two real machines:** Chrome and Safari to a Mac and to a Windows laptop, same Wi-Fi and wired;
  firewall behaviour with the signed, installed agent; an Intel Mac build; a Windows build; an isolated guest network;
  real capture-to-glass delay (film both screens); several viewers at once; ten minutes or more.

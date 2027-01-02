# grlab (crate `labagent`)

The tester-device agent for Greenroom Lab: a background service that waits to be paired, talks to the host over
mutual TLS 1.3, relays screen/camera/mic from a session helper, takes marks and talk-back from the control room,
and shows the pairing code on its own screen. Rust core, macOS first (OS-specific code is behind `cfg` / modules so Windows and
Linux can be added). The wire contract for the Swift host is **[PROTOCOL.md](PROTOCOL.md)**.

```
host (Swift) ──mTLS 1.3, same Wi-Fi──▶ grlab service (root) ──Unix socket──▶ session helper (Swift, user session, helper/)
                                          pairing, trust, Bonjour                screen, camera, mic, speaker,
                                                                                 overlay (pairing card, marks), input
```

## Build and test

```sh
source "$HOME/.cargo/env"
cd Lab/Agent
cargo build
cargo test                       # unit tests + tests/loopback.rs (pairing, mTLS, hello, clock, marks, media, take control)
cargo clippy --all-targets -- -D warnings
```

Everything runs as a normal user. No test installs anything, listens beyond loopback, runs `launchctl`, or needs root.

The workspace has two crates: `labagent` (this folder; its binary is `grlab`) and `labpairing` (`pairing-ffi/`, the C ABI for the Swift host).
`tests/swift_helper.rs` runs the **real Swift helper** against the real agent; it skips unless `LABHELPER_BIN` is set.

```sh
Lab/Agent/helper/build.sh          # pairing-ffi (universal .a + test oracle), helper build, helper tests, then swift_helper.rs
```

**Both halves of laptop care** (PROTOCOL.md 14): one ignored test in `tests/care.rs` runs the real `server/lab` app
(in-memory store and made-up accounts, `tests/server/lab_server.js`) against the real agent over the system `curl`, on
127.0.0.1 only, with the Swift helper's pretend machine and stand-ins for the power commands, `launchctl` and GitHub.
About 20 s. It needs `node`, the built helper and the server's packages (not in git):

```sh
(cd server/lab/appsail && npm ci)                                      # once
cd Lab/Agent && LABHELPER_BIN=$PWD/../../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper \
  cargo test --test care -- --ignored
```

It does not show what only the deployed server can: see "What is NOT tested".

## Modules (`src/`)

| Module | What it is |
|---|---|
| `protocol` | serde types for every control message; version field; range checks |
| `pairing` | 6-digit code, 5-minute window, 3-try limit (pure state machine); the `pair.request` limits (one window, 10 s cooldown, 5 a minute per address); SPAKE2 + channel-bound confirmation MACs |
| `identity`, `trust` | self-signed P-256 identity (rcgen), SHA-256 fingerprint; trust store file (owner-only, atomic) |
| `transport` | mutual TLS 1.3 (rustls, ring) with fingerprint-pinning verifiers on both ends; plain listener on the normal network |
| `framing` | `u32 length + u8 kind + body` messages inside TLS |
| `media` | WifiCamWire frame header/avcC/text messages, copied from `App/WifiCam/WifiCamWire.swift` |
| `clock` | monotonic stamps; ping/pong offset estimation (min-RTT sample) |
| `discovery` | Bonjour `_greenroomlab._tcp` advert (opaque id + name only) on the normal network |
| `helper_ipc` | Unix-socket protocol to the session helper (the Swift side is `helper/`; `tests/fixtures/helper_ipc.json` keeps them in step) |
| `network` | the comms watchdog that keeps Wi-Fi on and on the lab network (pure decisions, and the `networksetup` words) |
| `netlock`, `known_networks`, `netsh` | the network lock (6.21): the lab network, the WLAN filters or `airportd prefs`, macOS's saved networks |
| `lab` | joining a lab: signed requests through `curl`, `lab.json`, the "here" loop (PROTOCOL.md 14) |
| `live`, `agent_live` | a live web session (below): permits and orders, the channel rules, bitrate, takes and the WebRTC engine (pure, `live/`); the poll, the socket and the capture (`agent_live.rs`) |
| `care`, `agent_care` | what a lab may ask of this laptop (six requests): `care.json` so each runs once; carrying them out through the power commands, the updater and the helper |
| `control` | machine controls: command names and checks, rate limits, confirm tokens, the service's power commands, the MAC address |
| `service` | LaunchDaemon / LaunchAgent plists, install and uninstall plans |
| `commands` | `Command` / `CommandRunner` for `launchctl` and `ditto` (recording runner for tests, system runner for install) |
| `update` | update on request (`agent.update`, `grlab update`): checks, download, swap, confirm, rollback watchdog |
| `record`, `agent_record` | recording to the laptop's own disk and finishing it into the take's package (below); the agent's side: the capture, the refusals, the admin commands |
| `agent` | the running service that wires the above to sockets |
| `client` | a reference *host* (used by tests; handy for poking a real agent) |
| `config` | state folders, ports, labels |

## Install on a tester Mac

`curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh` (script: `docs/lab/install.sh`; details and options in
`docs/lab-setup.md`). It fetches `grlab-macos-<version>.tar.gz` from the `lab-agent-v<version>` GitHub release, verifies it, places
`/usr/local/bin/grlab` and `/usr/local/libexec/greenroomlab/GreenroomLabHelper.app`, and runs `grlab install`.
Maintainers: `Lab/scripts/package-agent.sh` builds the tarball (`.build/lab-agent/`), `Lab/scripts/release-agent.sh` also prints the
(unrun) `gh release create` command. `GRLAB_DRY_RUN=1` makes the script print instead of act.

## Windows

The same crate builds `grlab.exe`: a Windows service with named pipes in place of the sockets (`src/win/`, `src/netsh.rs`).
The session helper is `win-helper/`. Install and protocol notes: PROTOCOL.md section 11. CI:
`.github/workflows/lab-agent-windows.yml` builds, tests and zips both processors; it does not publish.
Cross-compile check from a Mac: `cargo clippy --all-targets --target x86_64-pc-windows-gnullvm` with llvm-mingw.

## Command line

With the service installed, `pair`, `status`, `unpair` and `logs` need `sudo` (the admin socket is root-only); `--user` mode needs none.
The set-up window asks for all five macOS permissions before it offers a lab, then for macOS's other questions, and comes
back after any restart at the first one missing; a session never asks the tester for anything (PROTOCOL.md 6.19).
`install` writes `/Applications/Greenroom Lab.app`, a small opener for the set-up window (the helper has no Dock
icon); an updated laptop gets it when the service starts, `uninstall` removes it, and an app of that name that is not
the opener is left alone.
`install` skips copying `grlab` onto itself and copies a `GreenroomLabHelper.app` found beside the binary.

```sh
grlab install   [--name "Lab Mac 1"] [--dry-run]                       # sudo; LaunchDaemon + LaunchAgent
grlab pair                                                             # fallback: prints a 6-digit code (normally the host's Pair button shows it on screen)
grlab status
grlab join                                                             # sudo; join a lab (its admins can then update, restart, lock and reset this computer)
grlab leave                                                            # sudo; leave it
                                                                       # both also from the set-up window, behind an administrator's password (PROTOCOL.md 14)
grlab unpair "Control room A"                                          # by name, id or fingerprint
grlab config
grlab logs [-n 100]
grlab update    [--version X.Y.Z] [--dry-run]                          # sudo; newest release by default, rolls back if it does not start
grlab uninstall [--dry-run] [--purge]                                  # sudo; stops both jobs, removes the files
grlab run --loopback --user                                            # dev: the service in this process, 127.0.0.1, no Bonjour
```

`--user` (or `--state-dir DIR`) makes every command use `~/Library/Application Support/Greenroom Lab Agent/` (or DIR)
instead of the root-only service folder, so the whole thing can be driven without sudo:

```sh
grlab --user run --loopback &          # prints the fingerprint, listens on 127.0.0.1:8770
grlab --user pair                      # code for the host's Pair sheet (+ Add machine > Pair)
grlab --user status
```

`install --dry-run` and `uninstall --dry-run` print both plists and every command and change nothing.
`--name` is advertised in Bonjour: set it to something you are happy to broadcast on the lab LAN (the default is the Mac's name).

**Stop Sharing.** By default the screen and sound are started again after someone presses "Stop Sharing" in the menu bar
(PROTOCOL.md 6.20). To leave them stopped, put `resume_after_user_stop = false` in
`/Library/Application Support/Greenroom Lab Agent/config` (needs sudo; read at the next session).

**Wi-Fi is kept on.** The service turns Wi-Fi back on when it is switched off or disabled and rejoins the last network
(PROTOCOL.md 6.21). Tell whoever uses the Mac. `keep_network_on = false` in the same file turns it off; `grlab config` shows the settings.

**The network is locked.** Once a paired host has reached the device over Wi-Fi, it stays on that network: Windows hides
the others, macOS asks for an administrator to switch, and a switch is undone (PROTOCOL.md 6.21). To unlock, put
`lock_network = false` in the same file; `grlab uninstall` unlocks too. From Greenroom Lab the observer can also let the
tester change Wi-Fi for 10 minutes, or switch the device to another saved network (PROTOCOL.md 6.22).

## Recording to the laptop's disk

The frames the helper already sends (screen and camera H.264, microphone and system sound Opus) and the pointer,
activity and website events are copied into append-only files with a checksum per record, synced every second. Nothing
is encoded twice on the way. A thread of its own writes them; a slow or full disk never holds up the live streams, and
what was not kept is counted. Start, pause, resume and stop are local only for now:

```sh
grlab record start --take 1 [--session ID] [--name NAME] [--no-screen] [--no-camera] [--no-mic] [--no-sound]   # sudo
grlab record pause | resume | stop | state | list
grlab record delete --session ID --take 1
grlab record finish                                    # try again what could not be finished
```

At stop, or at the next start after a kill or a power cut, the take is made into the LW4 package
(`<recordings>/<session>/package/`): `web/Take N - <name>.mp4` (moov first, the machine's sound inside),
`web/cameras/`, the microphone as `.m4a`, `thumbnail.jpg`, the data files, the log and `lab-web.json`, under the names
and formats the Mac app writes. H.264 goes into the MP4 as it is; a screen that changed size mid-take has one sample
description per size, with the parameter sets in each keyframe too. The helper does the two jobs the service cannot,
AAC and the thumbnail (`GreenroomLabHelper --encode-aac`, `--thumbnail`), reading and writing only the two files the
agent opens for it. A root agent runs it as `nobody` if that works on a fixed input of the agent's own, and as itself if
not (the log says which); this has not been tried as root.

**A raw file is deleted only when what was wanted from it is in the package.** It stays in `raw/Take N/`, the take shows
as finished with `kept` files and a line in `problems`, and it is not tried again, when: part of it is damaged (what
follows the damage is still used, video from the next key frame); no picture could be made from it, or some had no
readable settings; or it holds media from inside a pause (a resume was lost). Damaged events keep every raw file, since
the pauses are then in doubt. Frames a pause or the Stop cut out are not wanted and do not keep a file, and a torn last
record is what a crash leaves, not damage. `record delete` removes a take with whatever was kept.

* `<recordings>` is `/Library/Application Support/Greenroom Lab Agent Recordings` for the service, on Windows
  `C:\ProgramData\Greenroom Lab Recordings` (beside the state folder, so `uninstall --purge` leaves it), else
  `<state dir>/recordings`. Owner-only.
* Under 5 GB free a recording does not start; at 10 GB it warns; at 2 GB it stops and saves. Only `record delete`
  deletes a recording: not a reset, an update, a restart or `grlab leave`.
* While recording, a lab's restart, sleep, lock, reset, update and agent restart are refused, as are `agent.update`,
  the host's `power.sleep`, `power.restart`, `power.log_out` and `power.shutdown` (`busy`; its `power.lock` and
  `power.display_sleep` are not), and `grlab update`, `install` and `uninstall`, and `install.sh`. Stop it first.
* A host's session and a recording share the capture. Stop of the session leaves the recording going; a host that
  starts one during a recording takes the capture over if it asks for every recorded stream and is not a preview.
* The person at the laptop sees a red dot and "Recording" in the menu bar (Windows: an icon by the clock, which
  Windows 11 may keep in the overflow), and macOS's own screen, camera and microphone indicators. During a web session
  with no take it is an eye and "Watched". Nothing pops up or sounds (CR35).

**Uploading (CR40).** A take recorded in a web session goes to the WorkDrive of whoever hosted when it started (`src/upload.rs`;
`server/lab/API-live.md`, "Uploading"). A take made with `grlab record` is never uploaded. It is sent while nothing is recording and no session is
on (a running send is cut off when one starts), one file at a time, read in pieces, and goes on where it stopped after a restart or a lost
network; failures are retried after 5 s, doubling to 10 minutes. What has gone is noted in `<session>/uploads/Take N.json` (ids and sizes; the
pass that allows sending is only ever in memory and on curl's standard input). A chunk is first written to a temporary file beside it (64 MiB at
most). The laptop's copy is deleted only when the server has checked the whole recording; a take with `kept` files stays. A laptop that leaves a
lab and joins again cannot upload its earlier takes.
While a recording waits, the computer is held awake (not the display) until 15 minutes pass with nothing moving
(`PROTOCOL.md` 7a).

The download does not carry the Mac app's `Take N layers` or `lab-session.json`, so its player does not open it.
Windows records the raw files, but its helper does not convert yet, so takes stay unfinished there, and none of the
Windows side of recording has been run.

## The other pieces in this folder

| Folder | What | Read |
|---|---|---|
| `helper/` | The macOS **session helper** (Swift app bundle, LaunchAgent): screen, camera, mic capture; H.264 + Opus encoding; the marks overlay; input log and injection; talk-back playback. Reuses Greenroom's own Swift. | [helper/README.md](helper/README.md) |
| `pairing-ffi/` | The pairing exchange as a **C ABI static library** (`labpairing.h`, universal `liblabpairing.a`) plus a Swift wrapper, for the Swift host. | below |

### Pairing library for the Swift host (`pairing-ffi/`)

SPAKE2 over Ed25519 is not in CryptoKit, so the host links the same Rust code the agent runs.

```sh
Lab/Agent/pairing-ffi/build-universal.sh       # -> Lab/Agent/target/universal/liblabpairing.a  (arm64 + x86_64, ~60 MB, dead-stripped when linked)
```

* Header: `Lab/Agent/pairing-ffi/include/labpairing.h` (hand-written, matches `pairing-ffi/src/lib.rs`).
* Library: `Lab/Agent/target/universal/liblabpairing.a`.
* Swift: compile in `Lab/Agent/pairing-ffi/swift/LabPairingFFI.swift`, add `#include "labpairing.h"` to the target's bridging header,
  add `Lab/Agent/pairing-ffi/include` to Header Search Paths and the `.a` to Link Binary (or `OTHER_LDFLAGS`).
* API (`LabPairingSession`): `init?(role: .host, code:)` (nil unless six digits), `.message` (33 bytes for `pair.spake`),
  `finish(agentMessage:hostFingerprint:agentFingerprint:)` (fingerprints as the host OBSERVED them in TLS),
  `mac()` (for `pair.confirm`), `verifyPeerMAC(_:)` (the agent's `pair.confirm`; send `pair.done` only if true).
* Tested: Rust drives the FFI host against the agent's `PairingWindow` + `Spake` + `verify_confirm` (`pairing-ffi/tests/ffi.rs`);
  Swift drives the FFI host against `pairing-ffi/examples/agent_oracle.rs`, which is the agent side built from `labagent::pairing`
  (`helper/Tests/LabPairingFFITests.swift`).

## Live web sessions

A host runs a test from a browser (`PROTOCOL-live.md`; the server's half `server/lab/API-live.md`). A laptop in a lab says `"live": 1`, keeps the first
`permit_key` the server names, and asks `POST /api/labs/agent/live` every 5 s (every second in a session, slower after errors). Browsers on the same
network then connect straight to it over WebRTC, on **UDP 8771**: screen, camera and sound out; input, marks and talk in; takes recorded to the
laptop's disk as `grlab record` does. `grlab status` says whether a session is on and which server key is kept. A release build refuses every
permit and order not signed with that key. `grlab leave` and joining again is the way to take a new one. Windows: `grlab install` opens the port.
On a Mac with the application firewall on, it may have to be allowed.

```sh
cargo test --test live_engine                        # the connection, on loopback
LABHELPER_BIN=… cargo test --test live -- --ignored   # server/lab, agent, synthetic helper, the real page in headless Chrome (needs Node, Chrome)
```

`tests/live.rs` captures and types nothing on the machine: the helper runs `--selftest`.

## Updates

A host updates an installed agent from Greenroom Lab (a machine's ⋯ menu > Agent > Update, or its window's inspector), or an admin runs `sudo grlab update`. Both use
`src/update.rs` and the installer's file steps (`service::place_files`); PROTOCOL.md 6.11 has the checks and the rollback.
`tests/update.rs` runs the whole path without root: a temp install root, a `file://` release folder and a stubbed `launchctl`
(`UpdateEnv::for_tests`, which release builds do not contain).

## What is NOT tested without root (or without a real session)

* The real machine controls (`helper/Sources/Platform/RealMachine.swift`, 0.1.4): lock, sleep, restart, log out, app quitting and unsaved
  detection, Night Shift, appearance, Do Not Disturb, Downloads, clipboard, typing, choosing a display, Wake-on-LAN. Tests use
  `SyntheticMachine` and a recording command runner.

* What a lab asks of a laptop, for real (PROTOCOL.md 14): restart, sleep and lock; `restart_agent` under launchd and the
  Windows `restart-service`; `done` after a real reboot; an update and a rollback asked for by the lab; a reset quitting
  real apps with unsaved work and emptying the real clipboard. `tests/care.rs` uses stand-ins for `launchctl`, the power
  commands and the machine.
* Live sessions on real machines: a browser on another computer over Wi-Fi (only loopback was tried, with 10 % loss, 60 ms delay and two seconds of
  nothing made inside the agent), real capture and a real H.264 encoder changing its rate, real injected input and held keys, the talk path through a
  speaker, several viewers at once, a slow viewer while recording, firewalls, Safari and Firefox, and any of it on Windows (it only compiles).
* The round trip with the **deployed** lab server. Its `LAB_ORIGIN` must name the same host as `lab::SERVER`, or every
  signature is refused; the gateway must pass the `x-lab-*` headers and the body's bytes unchanged; the real Data Store
  needs the `LabCare` table and `LabLaptop`'s two health columns. The server keeps used nonces, rate counts and the names
  a reset left open in one instance's memory. It reads the newest version from the published `docs/lab/latest` while the
  agent asks GitHub, so the two can differ for a moment around a release.
* A real update: replacing the installed files as root, `launchctl kickstart`, the watchdog LaunchDaemon and a rollback
  under launchd, and whether macOS keeps the helper's privacy permissions across the swap.
* Recording: a real screen, camera or microphone (tests use the helper's synthetic devices and ffmpeg's pictures),
  a really full or slow disk (a stand-in), a real power cut (a killed process and a cut file), the card on a real
  display, Safari, and any of it on Windows.
* `grlab install` / `uninstall` for real, `launchctl bootstrap/bootout`, the service starting at boot.
* Bonjour between real Macs on one Wi-Fi (the pure TXT/name logic is tested; `mdns-sd` is not started in tests).
* The pairing card on a real display: the real overlay is untested here; the synthetic helper reports what it would draw.
* Handing the helper socket to the console user (`chown`) and the peer-uid check with a different uid.
* The helper's real devices: ScreenCaptureKit capture, the camera, `MicrophoneTap`, the overlay window, the event tap, `CGEvent`
  posting, speaker playback and voice processing. They need a window server and macOS permissions (Screen Recording, Camera,
  Microphone, Input Monitoring, Accessibility). Everything else of the helper runs headless: its real encoders (VideoToolbox H.264,
  system Opus), framing, clock stamping and controller, in its unit tests and in `tests/swift_helper.rs` (see `helper/README.md`).
* The helper as a LaunchAgent (`launchctl`), and its permission prompts attaching to the app bundle.
* The host linking `liblabpairing.a` into the real Swift host app (only the library and a Swift test target link it so far).
* The 10-second link-loss rule is covered by the pure `LinkWatch` state machine and the silent-link watchdog
  (400 ms in the test), but not end to end over real time.
* Windows and Linux agents (systemd, the capture helper): not written.

Network shaping (pf + dnctl, the safety state machine, `profile.*` messages) was removed for now; it is in commit 788c6188 (agent) and 4f10a3b7 (host).

## Decided: SPAKE2 for the Swift host

Linked as a static library with a C ABI (`pairing-ffi/`, above); PROTOCOL.md section 5 is unchanged.

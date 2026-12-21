# labagent

The tester-device agent for Greenroom Lab: a background service that waits to be paired, talks to the host over
mutual TLS 1.3, relays screen/camera/mic from a session helper, takes marks and talk-back from the control room,
and shapes the Wi-Fi interface. Rust core, macOS first (OS-specific code is behind `cfg` / modules so Windows and
Linux can be added). The wire contract for the Swift host is **[PROTOCOL.md](PROTOCOL.md)**.

```
host (Swift) ──mTLS 1.3, wired lab LAN──▶ labagent service (root) ──Unix socket──▶ session helper (Swift, user session, helper/)
                                              │ pairing, trust, shaping            screen, camera, mic, speaker,
                                              ▼ pf + dnctl on Wi-Fi                overlay, input log/inject
```

## Build and test

```sh
source "$HOME/.cargo/env"
cd Lab/Agent
cargo build
cargo test                       # unit tests + tests/loopback.rs (pairing, mTLS, hello, clock, profile, marks, media, take control)
cargo clippy --all-targets -- -D warnings
```

Everything runs as a normal user. No test installs anything, listens beyond loopback, runs `pfctl`/`dnctl`/`launchctl`, or needs root.

The workspace has two crates: `labagent` (this folder) and `labpairing` (`pairing-ffi/`, the C ABI for the Swift host).
`tests/swift_helper.rs` runs the **real Swift helper** against the real agent; it skips unless `LABHELPER_BIN` is set.

```sh
Lab/Agent/helper/build.sh          # pairing-ffi (universal .a + test oracle), helper build, helper tests, then swift_helper.rs
```

## Modules (`src/`)

| Module | What it is |
|---|---|
| `protocol` | serde types for every control message; version field; range checks |
| `pairing` | 6-digit code, 5-minute window, 3-try limit (pure state machine); SPAKE2 + channel-bound confirmation MACs |
| `identity`, `trust` | self-signed P-256 identity (rcgen), SHA-256 fingerprint; trust store file (owner-only, atomic) |
| `transport` | mutual TLS 1.3 (rustls, ring) with fingerprint-pinning verifiers on both ends; interface-pinned listener (`IP_BOUND_IF`); interface state |
| `framing` | `u32 length + u8 kind + body` messages inside TLS |
| `media` | WifiCamWire frame header/avcC/text messages, copied from `App/WifiCam/WifiCamWire.swift` |
| `clock` | monotonic stamps; ping/pong offset estimation (min-RTT sample) |
| `discovery` | Bonjour `_greenroomlab._tcp` advert (opaque id + name only) on the wired interface |
| `shaping` | profiles → pf + dnctl rule text (pure); apply/clear command plans; runners (dry-run, recording, system); safety state machine |
| `helper_ipc` | Unix-socket protocol to the session helper (the Swift side is `helper/`; `tests/fixtures/helper_ipc.json` keeps them in step) |
| `service` | LaunchDaemon / LaunchAgent plists, install and uninstall plans |
| `agent` | the running service that wires the above to sockets |
| `client` | a reference *host* (used by tests; handy for poking a real agent) |
| `config` | state folders, ports, labels |

## Command line

```sh
labagent install   --wired en5 --wifi en0 --name "Lab Mac 1" [--dry-run]   # sudo; LaunchDaemon + LaunchAgent
labagent pair                                                             # prints a 6-digit code, 5-minute window
labagent status
labagent unpair "Control room A"                                          # by name, id or fingerprint
labagent profile clear                                                    # remove all shaping now
labagent logs [-n 100]
labagent uninstall [--dry-run] [--purge]                                  # sudo; removes every rule first
labagent run --loopback --user                                            # dev: the service in this process, 127.0.0.1, no Bonjour, shaping printed not applied
```

`--user` (or `--state-dir DIR`) makes every command use `~/Library/Application Support/Greenroom Lab Agent/` (or DIR)
instead of the root-only service folder, so the whole thing can be driven without sudo:

```sh
labagent --user run --loopback &          # prints the fingerprint, listens on 127.0.0.1:8770
labagent --user pair                      # code for the host's "Pair a device" sheet
labagent --user status
```

`install --dry-run` and `uninstall --dry-run` print both plists and every command and change nothing.
`--name` is advertised in Bonjour: set it to something you are happy to broadcast on the lab LAN (the default is the Mac's name).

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

## What is NOT tested without root (or without a real session)

* `labagent install` / `uninstall` for real, `launchctl bootstrap/bootout`, the service starting at boot.
* `pfctl` / `dnctl` actually shaping traffic. The rule text is generated by pure functions and unit-tested, and its
  `dummynet` syntax was parse-checked once with `pfctl -n -f` (parse only, loads nothing); the `dnctl pipe ... config` lines
  have not been run. dummynet has no jitter, so jitter is two pipes split 50/50 (packets can reorder). Verify bandwidth, delay, loss and the `com.apple/250.GreenroomLab`
  anchor on a real Mac before trusting a result.
* Joining pf's reference count: `pfctl -E` / `-X token` handling is untested against real output.
* Bonjour advertisement on a real wired interface (the pure TXT/name logic is tested; `mdns-sd` is not started in tests).
* `IP_BOUND_IF` on a real Ethernet interface (tested only on `lo0`).
* Handing the helper socket to the console user (`chown`) and the peer-uid check with a different uid.
* The helper's real devices: ScreenCaptureKit capture, the camera, `MicrophoneTap`, the overlay window, the event tap, `CGEvent`
  posting, speaker playback and voice processing. They need a window server and macOS permissions (Screen Recording, Camera,
  Microphone, Input Monitoring, Accessibility). Everything else of the helper runs headless: its real encoders (VideoToolbox H.264,
  system Opus), framing, clock stamping and controller, in its unit tests and in `tests/swift_helper.rs` (see `helper/README.md`).
* The helper as a LaunchAgent (`launchctl`), and its permission prompts attaching to the app bundle.
* The host linking `liblabpairing.a` into the real Swift host app (only the library and a Swift test target link it so far).
* The 10-second link-loss clearing is covered by the pure state machine (`shaping::SafetyGuard`) and the silent-link watchdog
  (400 ms in the test), but not end to end over real time.
* Windows and Linux (`SO_BINDTODEVICE`, `IP_UNICAST_IF`, WinDivert, `tc`/netem, systemd): not written; `transport::bind_to_interface` returns `Unsupported` off macOS.

## Decided: SPAKE2 for the Swift host

Linked as a static library with a C ABI (`pairing-ffi/`, above); PROTOCOL.md section 5 is unchanged.

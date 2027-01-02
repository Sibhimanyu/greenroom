# Greenroom Lab on Windows (tester agent)

Goal: a Windows PC joins the lab like a Mac does. Same host app, same protocol, same pairing, same features where
Windows allows. Nothing about the macOS agent, the host app's Mac behaviour, Greenroom or the website changes.

## Pieces

| Mac today | Windows |
|---|---|
| `grlab` (Rust) as a LaunchDaemon | `grlab.exe` (same crate) as a Windows service (LocalSystem), via the `windows-service` crate |
| Unix socket to the helper, peer uid check | Named pipe `\\.\pipe\greenroomlab-helper`, ACL for the signed-in user only |
| Unix socket for `grlab pair/status` | Named pipe `\\.\pipe\greenroomlab-admin`, ACL Administrators + SYSTEM |
| `GreenroomLabHelper.app` (Swift) as a LaunchAgent | `grlab-helper.exe` (Rust, `Lab/Agent/win-helper`), started by the service in the active user session (`WTSQueryUserToken` + `CreateProcessAsUserW`, restarted on logon/session change and if it dies) |
| `/Library/Application Support/Greenroom Lab` | `C:\ProgramData\Greenroom Lab` (ACL: SYSTEM + Administrators) |
| `/usr/local/bin/grlab` | `C:\Program Files\Greenroom Lab\grlab.exe`, added to the system PATH |
| `networksetup` keeper (6.21) | `netsh interface set interface ... enable`, `netsh wlan connect name=<profile>`; Windows shows profile names, so the last network is known |
| Update: tarball + launchd swap | Update: zip, stage beside, service restarts into the new exe, rollback on failed confirm (same rules as update.rs) |
| `install.sh` via curl | `install.ps1` via `irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 \| iex` in an admin PowerShell |
| ScreenCaptureKit + VideoToolbox | Windows.Graphics.Capture (or DXGI duplication) + Media Foundation H.264 (hardware first) |
| AVFoundation camera/mic, SCK sound | Media Foundation camera; WASAPI mic and loopback (`sound`); WASAPI render for talk |
| Overlay NSPanel excluded from capture | Layered topmost click-through window, `WDA_EXCLUDEFROMCAPTURE` |
| CGEvent inject + event tap | `SendInput` + `WH_MOUSE_LL`/`WH_KEYBOARD_LL`; `command` maps to Ctrl |
| TCC permissions | Only the camera/microphone privacy switches; screen and input need nothing |
| DisplayServices brightness | WMI `WmiMonitorBrightnessMethods` (laptops); desktops report no brightness |

`hello.os` is `windows`; `device.info` fills `model_name` (Win32_ComputerSystem), `chip` (the CPU name), `os_version`
("Windows 11 23H2"). The host already labels cards from these.

## Rules

* Every Windows-only line is behind `cfg(windows)` or in `win-helper`. The macOS build, its tests and the Swift helper
  stay byte-for-byte the same in behaviour; `cargo test`, `helper/build.sh` and `Lab/scripts/check.sh` stay green.
* `win-helper` is its own Cargo root (not part of the macOS build). Pure logic is tested on any OS; Windows code is
  compiled here with llvm-mingw (`.context/night/win-env.sh`, target `x86_64-pc-windows-gnullvm`) and built and tested
  on a real Windows runner by `.github/workflows/lab-agent-windows.yml` (path-filtered to `Lab/Agent/**`).
* The helper IPC fixture (`tests/fixtures/helper_ipc.json`) is the contract: `win-helper` parses and writes every
  message in it back unchanged, like the Rust service and the Swift helper do.
* Release: CI, run by hand with "release" ticked, builds `grlab-windows-x86_64-<v>.zip` and
  `grlab-windows-arm64-<v>.zip` (both exes + sha256; signed afterwards, lab-admin.md LA16). A push builds
  `grlab-dev-*` zips, which are never a release. Publishing
  stays a manual step with its own go-ahead.

## The host app

`Lab/App/LabPlatformCopy.swift` holds everything that depends on the tester's OS: only camera and microphone can be off
on a PC, "PC sound", the Windows key chords, the one-time "⌘ works as Ctrl on this PC", and menus that show only what
`helper.controls` advertises (a Mac keeps every item, faded).

`agent.update` is the same for every OS: its `url` and `sha256` are the **macOS** archive's. The Windows agent must take
only `version` from it and fetch its own zip and `.sha256`.

## Not in the first build

Linux. Gaze on Windows is the same host-side camera path, so it should work but is untested. The set-up window is a
plain card on the overlay, not a full app window.

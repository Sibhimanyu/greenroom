# Greenroom Lab (`Lab/`)

A second macOS app in the same repo, separate from Greenroom: the host (control room) for UX-testing lab devices. Spec: `docs/specs/lab.md`. Nothing under `App/`, `Tests/`, `server/` or the root project changes for Lab.

## Build

- `Lab/project.yml` → generates `Lab/GreenroomLab.xcodeproj` (gitignored). Own targets `GreenroomLab` and `GreenroomLabTests`, bundle id `com.sibhimanyu.greenroom.lab`, no Swift packages.
- `Lab/scripts/check.sh`: generate, build, test; derived data in `.build/LabDerivedData`. Greenroom's own check is `scripts/check.sh`.
- The shared files are listed in `Lab/project.yml`, grouped by area, as `../App/...` paths (compiled in place, never copied). To add one: add its path under the right group, build with `Lab/scripts/check.sh`, and if it drags in Zoom, WebRTC, Sparkle or the coordinator, write a shim instead.
- Not compiled into Lab: `App/Zoom`, `App/Presentation`, `App/Questions`, `App/Cues`, `CoordinatorController`, `GreenroomApp`, `SessionRecorder`.

## Files (`Lab/App/`)

| File | Role |
|---|---|
| `GreenroomLabApp.swift` | `@main`, one window |
| `LabRootView.swift` | sidebar (Devices, Sessions), shared page header, list box, link chip |
| `LabDevicesView.swift`, `LabPairSheet.swift` | Devices screen, "Pair a device" code sheet |
| `LabSessionsView.swift`, `LabSessionSetupSheet.swift` | Sessions list, New session sheet |
| `ControlRoomView.swift` | placeholder; M2's control room goes here |
| `LabModel.swift`, `LabDeviceHub.swift` | window state; every agent, paired devices, pairing |
| `FakeAgent.swift` | the in-host demo agent behind the `LabAgent` protocol |
| `LabStores.swift` | `devices.json` and the session folders on disk |
| `LabIdentity.swift` | names and folders (R4) |
| `LabPairingRules.swift`, `LabDeviceRules.swift`, `NetworkProfileRules.swift`, `LabSessionRules.swift` | pure decisions, tested in `Lab/Tests/` |
| `Shims/` | `Brand`, `SecretStore`, `MeetingAudioClock`: Greenroom types Lab cannot link (each file says why) |
| `Assets.xcassets` | Lab's own `AccentColor` (copy of Greenroom's) |

## Data flow (M1)

`LabModel` → `LabDeviceHub` (paired devices from `LabDeviceStore`, status from each `LabAgent`) → rows from `LabDeviceRules.rows`. Create session: `LabSessionDraft` → `LabSessionRules.createBlockReason` → `LabSessionStore.create` → folder with `session.json` + `lab-session.json` → `LabModel.openSession` → `ControlRoomView`.

## Where M2 slots in

- `ControlRoomView`: tiles, record console, notes, pen tools.
- `LabDeviceHub`: real device connections (frames and audio) behind `LabAgent`; `FakeAgent` starts streaming this Mac.
- `LabRecorder` (new): composes the shared `TakeLayers`, `TakeVoices`, `PauseClock`, `RecordingEvents`, `CrashRecovery`. Build a `StageLayerFrame` from each pixel buffer; do not edit `TakeLayers`.
- Check `docs/specs/lab.md`, "M2 concerns", before calling any shared code that names a Greenroom path.

## Reuse (copied structure, with the source named in each file)

Device rows and "..." menu from `App/UI/DevicesCameraSection.swift`; the three words from `WifiLink`; sessions tile from `App/UI/SessionsRow.swift`; pairing sheet shape from `App/UI/PhonePairingSheet.swift`. Compiled in directly: `Fields.swift`, `Tiles.swift`, `Glass.swift`, `Unavailable.swift`, `GreenroomPopover.swift`.

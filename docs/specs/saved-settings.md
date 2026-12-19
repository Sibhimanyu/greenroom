# Saved settings: one owner for every setting the app keeps in UserDefaults

Branch: sibhimanyu/saved-settings-store. Style models: [camera-look.md](camera-look.md) (same refactor for four settings), [session-phase.md](session-phase.md). This is a refactor: no behaviour changes, no stored value is migrated.

## Terms

**Saved setting** (new, GLOSSARY.md): one value the app remembers between launches in UserDefaults, declared once with its key, its type and its default.

## Problem

Survey of a5027cf, 2026-11-28. `CoordinatorController` holds about thirty `@Published var x { didSet { defaults.set(x, forKey: "someKey") } }` properties. Each setting's key, type and default sit in two to four places:

- the property and its `didSet` (the key, as a string literal),
- the load in `init()` (the key again, and the default, in one of four spellings: `?? ""`, `?? true`, `defaults.bool(forKey:)`, `YouTubeUploadMode(rawValue: ... ?? "") ?? .off`),
- `SettingsCatalog` (the key and the default again, for the settings file),
- `SettingsKeys` and `SettingsDefaultsBridge` (the key and the default a third time, for the settings kept only in UserDefaults), and the views' own constants (`copyInviteOnStartKey`, `SessionNotesBar.enabledKey`, `MeetingViewPieces.defaultsKey`).

Nothing makes the four agree. `autoRecordOnStart` shows the cost: a comment in `init` says "On unless the teacher turned it off" while the line under it loads `false`.

## Decisions

- D1. One value type, `SavedSetting<Value>`, holds a setting's key, default and how it is read and written. It is Foundation only and compiled by the test target.
- D2. One list, `SavedSettings` (`App/Settings/SavedSettings.swift`), declares every saved setting once. Its `all` lists each one for the tests.
- D3. The `UserDefaults` is passed in (`load(from:)`, `save(_:to:)`), so a test uses an in-memory suite and never touches the real one.
- D4. Persistence does not change. Same keys, same stored types (Bool, Int, String, raw string of an enum, JSON `Data`), same defaults. A missing key or a value of the wrong type reads as the default, as before.
- D5. `@Published` and every `didSet` side effect stay on the coordinator. Only the line that wrote the key and the line that read it move. Views keep binding `$coordinator.x`.
- D6. No property wrapper. A wrapper would fight `@Published`; a plain value with `load` and `save` does not.
- D7. `MeetingMode` moves to its own file (`App/Settings/MeetingMode.swift`, same code) so the test target can compile it. Nothing else about it changes.
- D8. The settings file keeps its field names and its catalog. Keys the file's `SettingsKeys` and `SettingsDefaultsBridge` used are read from `SavedSettings`.

## What is in

34 settings. Key, type, default as the old `init` loaded it, and what the `didSet` does besides saving (all of it stays).

| Setting (coordinator name) | Key | Type | Default | `didSet` does besides saving |
| --- | --- | --- | --- | --- |
| `meetingMode` | `meetingMode` | `MeetingMode` raw String | `create` | nothing |
| `meetingPresets` | `meetingPresets` | JSON `[MeetingPreset]` | `[]` | nothing (an encode failure writes nothing) |
| `sdkClientID` | `zoomSDKClientID` | String | `""` | nothing |
| `s2sAccountID` | `zoomS2SAccountID` | String | `""` | nothing |
| `s2sClientID` | `zoomS2SClientID` | String | `""` | nothing |
| `userDisplayName` | `userDisplayName` | String | `NSFullUserName()` | nothing |
| `cameraShownOnMyScreen` | `cameraShownOnMyScreen` | Bool | `true` | nothing (import-only) |
| `hideSelfView` | `hideSelfView` | Bool | `false` | `zoomChatClient.setHideSelfView` |
| `speakerTileShortcutEnabled` | `speakerTileShortcutEnabled` | Bool | `true` | nothing (import-only) |
| `micDeviceUID` | `micDeviceUID` | String | `""` | `applyMeetingMicrophone()` while running |
| `browserRestoresTabs` | `browserRestoresTabs` | Bool | `true` | pushes to `BrowserWindowController` |
| `browserSearchSuggestions` | `browserSearchSuggestions` | Bool | `true` | pushes to `BrowserWindowController` |
| `cuesEnabled` | `prompterEnabled` | Bool | `false` | nothing |
| `cuesVideoSearch` | `prompterVideoSearch` | Bool | `true` | nothing |
| `cuesUseModel` | `prompterUseModel` | Bool | `false` | nothing |
| `cuesSaveTranscript` | `prompterSaveTranscript` | Bool | `true` | nothing |
| `cuesUseWhisper` | `cuesUseWhisper` | Bool | `false` | nothing |
| `cuesLocaleIdentifier` | `prompterLocaleIdentifier` | String | `""` | nothing |
| `youtubeUploadMode` | `youtubeUploadMode` | `YouTubeUploadMode` raw String | `off` | nothing |
| `youtubePrivacy` | `youtubePrivacy` | String | `unlisted` | nothing |
| `youtubeClientID` | `youtubeClientID` | String | `""` | nothing |
| `youtubeUsesOwnApp` | `youtubeUsesOwnApp` | Bool, may be absent | absent (`YouTubeRouteRules.initialPrefersOwnApp` decides at launch) | nothing |
| `youtubeMadeForKids` | `youtubeMadeForKids` | Bool, may be absent | absent; setting nil removes the key | nothing |
| `youtubeChannel` | `youtubeChannel` | JSON `YouTubeChannel`, may be absent | absent; setting nil removes the key | nothing |
| `youtubeChannels` | `youtubeChannels` | JSON `[YouTubeConnectedChannel]` | `[]` | nothing |
| `youtubeDefaultChannelID` | `youtubeDefaultChannelID` | String | `""` | nothing |
| `screenCaptureDisplayUUID` | `screenCaptureDisplayUUID` | String | `""` | nothing |
| `autoRecordOnStart` | `autoRecordOnStart` | Bool | `false` | nothing |
| `recordingCountdownSeconds` | `recordingCountdownSeconds` | Int | `3` | nothing |
| `recordSystemAudio` | `recordSystemAudio` | Bool | `false` | recorder flag, rebuilds a running capture |
| `className` | `className` | String | `""` | nothing |
| `includeMeetingAudio` | `includeMeetingAudio` | Bool | `true` | (added by [meeting-audio.md](meeting-audio.md)) |
| `clipBufferEnabled` | `clipBufferEnabled` | Bool | `true` | nothing |
| `copyInviteOnStart` | `copyInviteOnStart` | Bool | `true` | no property: a view's `@AppStorage`, read by `copyInviteWhenReady` |
| `sessionNotesEnabled` | `sessionNotesEnabled` | Bool | `false` | no property: a view's `@AppStorage` |
| `meetingViewsEnabled` | `meetingViews.enabled` | Bool | `true` | no property: read by `MeetingViewPieces` |

## What stays out, and why

- **Secrets.** `zoomSDKClientSecret`, `zoomS2SClientSecret`, `youtubeClientSecret` are in the Keychain through `SecretStore`. Not touched.
- **Camera look** (`backgroundRemoval`, `cameraBackground`, `cameraBackgroundImage`, `camera.mirrorSelfView`). Done by [camera-look.md](camera-look.md); `CameraLook` is their owner. `SettingsKeys` now reads their keys from it, so the key is still spelled once.
- **Meeting setup and layouts** (`layoutLibrary`, the camera piece, the share). Own module ([meeting-setup.md](meeting-setup.md)).
- **The meeting window's choices** (`meetingWindow.*`). `MeetingViewPrefs` is their owner and already takes an injected `UserDefaults`.
- **`zoomPrefersSignIn`.** Its first value depends on sign-in state and the stored secrets, and `init` saves it once when missing. `ZoomRouteChoiceRules` owns that.
- **`zoomRefusedAccountIDs`.** Encoded and decoded by `ZoomRefusalRules`.
- **`hasCompletedOnboarding`.** A one-shot flag written once; converting it adds nothing.
- **Settings with their own owner elsewhere** (shortcuts, Screenroom, camera director, stage fractions, window frames, one-time migration markers, tokens). Not in `CoordinatorController`, and each has its own loader.
- **The Debug-only switch** `ZoomSignInAvailability.debugSignInOnKey`.

## Requirements

**R1. Every saved setting is declared once.** (D1, D2) built
- R1.1 `SavedSettings.all` lists 34 settings, one per row of the table above. A test reads `SavedSettings.swift` and fails when a `SavedSetting` is declared there and missing from `all`.
- R1.2 No two settings share a key. No setting shares a key with `CameraLook`.
- R1.3 A setting is declared with its key, its type and its default only here. Nothing else under `App/` spells these keys as a string literal for reading or writing (the guard in `SettingsCatalogTests` still finds every key in the sources).

**R2. They load under the old keys with the old defaults.** (D4) built
- R2.1 Given an empty store, each setting loads the default in the table. A table of the old `init` defaults is written out in the test, apart from the module.
- R2.2 Given a store written the old way (the same key, the same stored type), each setting loads that value.
- R2.3 Given a key holding a value of another type, or a string that is not one of an enum's cases, or JSON that does not decode, the setting loads its default and nothing is written.
- R2.4 `autoRecordOnStart`, `cuesEnabled`, `cuesUseModel`, `cuesUseWhisper`, `recordSystemAudio` (default `false`) read like `bool(forKey:)` did. The ones with default `true` read like `(object(forKey:) as? Bool) ?? true` did.
- R2.5 The three optional settings (`youtubeUsesOwnApp`, `youtubeMadeForKids`, `youtubeChannel`) give nil when the key is absent, through `stored(in:)`. `cameraShownOnMyScreen` gives nil the same way for the layout fallbacks that need "never saved".

**R3. They save under the same keys.** (D4) built
- R3.1 `save` writes the same key with the same stored type as the old `didSet`. A saved value loads back equal, for every setting.
- R3.2 Saving nil to an optional setting removes the key.
- R3.3 A value that cannot be encoded writes nothing for `meetingPresets`, and removes the key for `youtubeChannel`, as before.

**R4. The coordinator goes through it.** (D5) built
- R4.1 Each property in the table (the ones that have one) saves with `SavedSettings.x.save(...)` and loads with `SavedSettings.x.load(from:)`. `CoordinatorController.swift` has no `forKey:` string literal left for them.
- R4.2 Every `didSet` side effect is as it was, in the same order, after the save.
- R4.3 `init` loads each setting exactly once, with the same default, and `autoRecordOnStart` still loads `false` when never saved.

**R5. The settings file reads the same declaration.** (D8) built
- R5.1 `SettingsKeys` is built from `SavedSettings` keys (and `CameraLook` keys), so a key changed in one place changes everywhere.
- R5.2 `SettingsDefaultsBridge` reads its three toggles through `SavedSettings` (`copyInviteOnStart`, `sessionNotesEnabled`, `meetingViewsEnabled`) and writes them the same way. Export and import give what they gave before.
- R5.3 Where `SettingsCatalog` states a plain default (bool, int, string) for a key, it equals the `SavedSettings` default.
- R5.4 The settings-transfer requirements ([settings-transfer.md](settings-transfer.md) R1 to R9) still hold; its tests pass unchanged.

**R6. The other readers agree.** (D2) built
- R6.1 `CoordinatorController.copyInviteOnStartKey`, `SessionNotesBar.enabledKey` take their key from `SavedSettings`.
- R6.2 `MeetingViewPieces.defaultsKey` and the legacy layout read of `speakerTileShortcutEnabled` (both in `LayoutTemplate.swift`) keep their own spelling, because `scripts/render` compiles that file alone. A test pins each to the declared key.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec, the glossary entry and the index | built | fcb637b |
| P2 | Failing tests: R1 to R3, R5.3 | built | 9653672 |
| P3 | `SavedSetting`, `SavedSettings`, `MeetingMode` moved: R1 to R3 pass | built | 7a7a687 |
| P4 | Wire the coordinator (batch by batch), the bridge, the key constants: R4, R5, R6 | built | 27d91dc |
| P5 | Codemaps, statuses, `scripts/check.sh` green | built | e3f0aab |

## Needs a live check

Nothing new is expected to differ. Worth a glance with a real settings store: launch with an existing install and see Settings, Home and the meeting mode as they were; flip a toggle, quit, relaunch; export then import a settings file.

Removed: `analyticsEnabled` (usage analytics were taken out of Greenroom). An old settings file that still carries the key imports fine; the key is ignored, and no code reads or writes it.

## One declaration per setting (branch sibhimanyu/settings-once, 2026-12-14)

### Problem

`SavedSettings` made the key, type and default one place. A setting still cost six edits: its declaration; a hand-typed twin in `SettingsCatalog` (key, default and disposition typed again); a field in `SettingsTransfer`; an argument in `exportSettingsData`; a line in `importSettings` (or a line in `SettingsDefaultsBridge`); a `@Published` property whose `didSet` saves, plus its load in `init`. And `SavedSettingsTests` pinned the number of settings (`53`), so every merge that added one broke it.

### Decisions

- D9. The declaration carries everything about the setting except what is Combine or UI: key, default, codec (as before), plus its **file role** (`file:`): `.travels("field", \.field)` (written by export, read by import), `.importOnly("field", \.field)`, or `.excluded("reason")`. A travelling setting names its `SettingsTransfer` field and the key path to it, so one declaration also says how its value is put into the file and read back. A choice (enum) setting uses `.travels("field", raw: \.field)`. A few settings keep hand-written file code because import has real logic for them (the chat overlay, shot designs): they say `.travelsByHand("field")`.
- D10. `SettingsCatalog.entries` is the declared settings' catalog entries plus `SettingsCatalog.otherEntries`: only keys that are not saved settings (secrets, the camera look, the meeting window's choices, layouts, view state, tokens). A key is spelled in one of the two, never both.
- D11. The shape with the smallest interface is the plain declaration plus one `BoundSetting` line per coordinator property, not a property wrapper. Why not a wrapper: D6 still holds (a wrapper cannot sit under `@Published`, and the views bind `$coordinator.x` and the code subscribes to `$x`). Why not a generic `SettingsStore` with typed keys: it would replace every `coordinator.x` the views touch. A `BoundSetting` is `bind(SavedSettings.x, \.x, \.$x)`: it ties a `@Published` property to its declaration and, from that one line, saves the property whenever it changes, exports it into the file and imports it from the file (the assignment goes through the property, so every real `didSet` side effect still runs). The property itself loads with `= SavedSettings.x.load(from: .standard)` as its initial value.
- D12. A `didSet` stays only where it does real work (`direct(...)`, `applyProgramConfiguration()`, a push to the browser). Persistence is no longer a `didSet`'s job. Saving happens in the property's `willSet` publisher, so it still runs before the `didSet` body, as before.
- D13. Settings with no coordinator property (copy invite, notes, meeting views) say `home: .defaults`: `SettingsDefaultsBridge` exports and imports whatever is declared that way, so it no longer names them.
- D14. Keys, stored types, JSON keys and defaults do not change. The catalog derived from the declarations equals the old hand-written one (a golden file pins it).
- D15. No number is pinned. Tests walk the declarations: every one round-trips; every declared key is in the catalog exactly once; every travelling declaration exports to, and imports from, the field it names.

### Requirements

**R7. The old world still loads.** (D14) 
- R7.1 A fixture of UserDefaults values as today's builds write them (every saved setting, with the stored types: Bool, Int, String, JSON `Data`) loads each setting to the expected value, and saving what was loaded writes the same stored value back.
- R7.2 A settings file as today's export writes it decodes, imports into a store, and the same store exports to a file with the same fields (JSON equal).
- R7.3 An old file with fields no setting stands behind (retired, import-only) still imports; keys of excluded settings in a file are ignored.
- R7.4 The catalog before this change, as a golden file, equals the catalog after (key, default, disposition, note; order aside).

**R8. One declaration is enough.** (D9, D10, D13)
- R8.1 `SettingsCatalog.entries` contains one entry per declared saved setting, built from its file role, and `SettingsCatalog.otherEntries` holds no key that is declared.
- R8.2 Every declared key is in the catalog exactly once.
- R8.3 For every travelling or import-only declaration with a wire, exporting its non-default value into a blank file sets exactly the field it names; importing a file with that field gives the value back.
- R8.4 `SettingsDefaultsBridge` exports and imports every `home: .defaults` declaration that travels, and nothing it does not declare.
- R8.5 No test, and no file under `App/`, states how many settings there are.

**R9. The coordinator goes through the declaration.** (D11, D12)
- R9.1 `BoundSetting.bind` saves a property to its declared key when it changes, before the `didSet` body.
- R9.2 Export and import for every bound property come from its declaration; `exportSettingsData` and `importSettings` hold no line for them.
- R9.3 Every `didSet` with real side effects keeps them, in the same order.
- R9.4 A bound property loads at its declaration. Where `init` does more than load (the browser's static flag, auto-record's launch default), it stays in `init`.

### Phases

| Phase | Delivers | Status |
| --- | --- | --- |
| Q1 | This section; golden catalog, UserDefaults and settings-file fixtures; tests R7 against today's code | built |
| Q2 | File roles on the declarations; catalog and bridge derived; hand mirrors deleted (R8) | built |
| Q3 | `BoundSetting`; 35 coordinator properties moved (R9). Left by hand: `youtubeUsesOwnApp`, `speakerTileShortcutEnabled`, `cameraArrangement`, `shotLibrary`, the overlay settings | built |
| Q4 | The count test replaced (R8.5); codemaps | built |

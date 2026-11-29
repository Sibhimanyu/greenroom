# Zoom recording settings inside Greenroom

Branch: sibhimanyu/zoom-recording-settings. Owner approved 2026-11-29. Related: [meeting-audio.md](meeting-audio.md) (needs Record to computer files), [zoom-setup-assist.md](zoom-setup-assist.md) (adds scopes), [personal-room-settings.md](personal-room-settings.md) (the read-back pattern).

## Problem

"Include the meeting's audio" only works when the Zoom account has Record to computer files on. Today the owner has to leave Greenroom, open zoom.us, find Settings, Recording. Greenroom can change the same two account settings through Zoom's own API, so it should.

## What Zoom does (the rules this is built to)

Confirmed from Zoom's API reference for "Get user settings" and "Update user settings" (`GET` and `PATCH /v2/users/{userId}/settings`; user-level apps pass `me`):

- Record to computer files is `recording.local_recording`, a boolean. Same key on read and write.
- "Play voice prompt for" is `recording.recording_notification_for_zoom_client.play_voice_prompt`, a string. On write the values are `"All participants"`, `"Guest only"`, `"No one"`. The reference documents the read value only as "the option name you selected", so Greenroom reads the same three strings and treats anything else as unknown.
- A PATCH answers 204 with no body. A forum thread reports 204 with the old value still in place, so the account is read again after saving.
- No official endpoint tells a user-level or Server-to-Server app that an admin locked a setting. The lock endpoints are group lock settings (`GET /v2/groups/{groupId}/lock_settings`, scope `group:read:lock_settings:admin`), which need an admin app and a group. So Greenroom does not show a separate "locked" state. A locked setting shows up as "Zoom kept the old value" after the read back, and the sentence names the admin lock as the likely cause.
- Scopes. Granular, Server-to-Server (own apps): `user:read:settings:admin` to read, `user:update:settings:admin` to write. Granular, user-level (Sign in with Zoom): `user:read:settings` and `user:update:settings`. Classic names, accepted when granted: `user:read:admin` (read) and `user:write:admin` (write); user-level classic `user:read` and `user:write`.
- A call without the scope fails with Zoom error code 4711, message "Invalid access token, does not contain scopes:[...]" (the same shape as the other scope errors in this app).

Sources (read 2026-11-29):

- https://developers.zoom.us/docs/api/users/ (Get user settings, Update user settings: fields, possible values, scopes; Get and Update locked settings of a group)
- https://developers.zoom.us/changelog/users/june-29-2026.md (`local_recording_options` also exists; not used here)
- https://devforum.zoom.us/t/changing-record-settings-using-zoom-api/10970 and https://devforum.zoom.us/t/update-user-setting-response-returned-empty/19731 (204 and the value unchanged)

## Terms

**Zoom recording** (new): the small group in Settings, Devices, Recording that edits the signed-in Zoom account's two recording settings.

## Requirements

### R1. Reading

- R1.1 The group loads when the Devices tab appears and when "Try again" is pressed, with `GET /users/me/settings` on both routes (signed in, own apps).
- R1.2 `recording.local_recording` reads as a Bool, and the voice prompt reads from the `play_voice_prompt` path. A missing field reads as unknown (nil), never as off.
- R1.3 While loading the group shows a spinner and its controls are disabled.

### R2. Permission

- R2.1 A scope error (code 4711, or a message that names "scopes") on read or write shows one line, "Greenroom needs permission to read and change your Zoom settings.", and a button.
- R2.2 On the own-apps route the button is "Add permission" and opens Zoom setup at the permissions step. On the signed-in route it is "Open Zoom settings" and opens Settings, Zoom, where signing in again picks up new permissions.
- R2.3 With no Zoom connection at all the group shows "Connect Zoom to change these here." and a button "Open Zoom settings".

### R3. The two controls

- R3.1 "Record to computer files" is a toggle with the caption "Needed to record the meeting's audio."
- R3.2 "Play voice prompt for" is a picker: All participants, Guest only, No one.
- R3.3 The group is titled "Zoom recording" with the caption "Your Zoom account's settings, the same as on zoom.us." It sits directly under "Include the meeting's audio" and stays visible whether that toggle is on or off.
- R3.4 A control whose value Zoom did not report is disabled until a read succeeds, and shows no guess.

### R4. Saving

- R4.1 Changing a control sends `PATCH /users/me/settings` with only the changed field, nested as Zoom expects (`{"recording": {"local_recording": true}}`, or `{"recording": {"recording_notification_for_zoom_client": {"play_voice_prompt": "Guest only"}}}`).
- R4.2 Then the settings are read again. If the asked value is there, the state is ready with the new value.
- R4.3 If Zoom kept the old value, the control shows what Zoom says and a sentence appears: "Zoom kept this setting as it was. Your Zoom admin may have locked it; you can change it on zoom.us."
- R4.4 If the PATCH works but the read back fails, the sentence is "Zoom took the change, but Greenroom couldn't read it back to confirm it. Press Try again." and Try again is shown.
- R4.5 While saving, both controls are disabled and the spinner shows.
- R4.6 A save that fails shows Zoom's message in a sentence, and "Try again" re-reads.

### R5. States

The group is always in exactly one of: loading, ready, notConnected, missingPermission, failed, saving, kept. They are a pure state machine (`ZoomRecordingSettingsModel`) so tests pin every move.

### R6. Scopes in the lists

- R6.1 `ZoomScopes.all` has `user:read:settings:admin` ("Read your Zoom settings", legacy `user:read:admin`) and `user:update:settings:admin` ("Change your Zoom settings", legacy `user:write:admin`). So Check Zoom setup lists them, "Copy all scopes" copies them, and the setup assist ("Set up for me") adds them to new Server-to-Server apps with the rest, with no other change.
- R6.2 The count word in the setup copy follows the list ("ten").
- R6.3 `ZoomOAuth.requiredScopes` (signed-in) does NOT gain the two, so people already signed in are not stopped at Start. `ZoomOAuth.settingsScopes` records the two names for the Marketplace app and the notes.

### R7. The meeting-audio refusal

- R7.1 When Zoom refuses the raw recording while hosting, the sentence reads "Recording without the meeting's audio: Zoom didn't allow it. Turn on Record to computer files in Settings, Devices, Recording." (supersedes meeting-audio R8.2's zoom.us wording).

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | spec commit |
| P2 | Pure rules, scopes, refusal sentence, with tests (R1.2, R4.1 to R4.4, R5, R6, R7) | built | rules commit |
| P3 | Both routes' GET and PATCH, store, Devices group, render (R1 to R4) | built, needs the owner's scopes | feature commit |

## What only the owner can confirm

Add the two scopes to the Zoom app first (see the report). Then: the toggle really changes zoom.us Settings, Recording; a change the account admin locked shows the kept sentence.

## R8. Record to computer files is kept on, not shown (owner, 2026-11-29)

The owner: on is always better for Greenroom, and off gives nothing back, so the switch goes.

- R8.1 There is no "Record to computer files" switch in the group. While "Include the meeting's audio" is on, Greenroom reads the account's `recording.local_recording` and, only when Zoom says false, sends `{"recording":{"local_recording":true}}` and reads it back. Never on a guess (a missing value is left alone). Status: built.
- R8.2 It runs when the group loads, and as Start is pressed for every kind of start, before the meeting begins, waiting at most 4 seconds so Start is never held up. One log line says it was turned on. The person is never asked. Status: built.
- R8.3 When Zoom keeps it off after the change, the group shows one line: "Zoom keeps Record to computer files off, so recordings can't include the meeting's audio. Your Zoom admin may have locked it." Status: built.
- R8.4 "Play voice prompt for" stays: it is a real preference. Status: built.

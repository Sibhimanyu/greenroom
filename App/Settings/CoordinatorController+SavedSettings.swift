//
//  CoordinatorController+SavedSettings.swift
//  Greenroom
//
//  The coordinator's `@Published` properties that are saved settings, each tied to its declaration in
//  `SavedSettings` by one line (docs/specs/saved-settings.md D11). From that line a property is saved when it
//  changes, exported into the settings file and imported from it; nothing else names it.
//
//  Adding a setting: declare it in SavedSettings (key, default, file role), add
//  `@Published var x = SavedSettings.x.load(from: .standard)` to the coordinator, and one line here.
//
//  Not bound, and why: `youtubeUsesOwnApp` (a Bool property over a setting that may be absent),
//  `speakerTileShortcutEnabled` (not published), `camera2UID`, `cameraArrangement` (both saved by `CameraSetup`) and `shotLibrary`
//  (saved in another shape than they are held), the three Keychain secrets and the camera look.
//
import Foundation

extension CoordinatorController {

    static let boundSettings: [BoundSetting<CoordinatorController>] = [
        .bind(SavedSettings.meetingMode, \.meetingMode, \.$meetingMode),
        .bind(SavedSettings.meetingPresets, \.meetingPresets, \.$meetingPresets),
        .bind(SavedSettings.sdkClientID, \.sdkClientID, \.$sdkClientID),
        .bind(SavedSettings.s2sAccountID, \.s2sAccountID, \.$s2sAccountID),
        .bind(SavedSettings.s2sClientID, \.s2sClientID, \.$s2sClientID),
        .bind(SavedSettings.userDisplayName, \.userDisplayName, \.$userDisplayName),
        .bind(SavedSettings.cameraShownOnMyScreen, \.cameraShownOnMyScreen, \.$cameraShownOnMyScreen),
        .bind(SavedSettings.hideSelfView, \.hideSelfView, \.$hideSelfView),
        .bind(SavedSettings.micDeviceUID, \.micDeviceUID, \.$micDeviceUID),
        .bind(SavedSettings.browserRestoresTabs, \.browserRestoresTabs, \.$browserRestoresTabs),
        .bind(SavedSettings.browserSearchSuggestions, \.browserSearchSuggestions, \.$browserSearchSuggestions),
        .bind(SavedSettings.cuesEnabled, \.cuesEnabled, \.$cuesEnabled),
        .bind(SavedSettings.cuesVideoSearch, \.cuesVideoSearch, \.$cuesVideoSearch),
        .bind(SavedSettings.cuesUseModel, \.cuesUseModel, \.$cuesUseModel),
        .bind(SavedSettings.cuesSaveTranscript, \.cuesSaveTranscript, \.$cuesSaveTranscript),
        .bind(SavedSettings.cuesUseWhisper, \.cuesUseWhisper, \.$cuesUseWhisper),
        .bind(SavedSettings.cuesLocaleIdentifier, \.cuesLocaleIdentifier, \.$cuesLocaleIdentifier),
        .bind(SavedSettings.youtubeUploadMode, \.youtubeUploadMode, \.$youtubeUploadMode),
        .bind(SavedSettings.youtubePrivacy, \.youtubePrivacy, \.$youtubePrivacy),
        .bind(SavedSettings.youtubeClientID, \.youtubeClientID, \.$youtubeClientID),
        .bind(SavedSettings.youtubeMadeForKids, \.youtubeMadeForKids, \.$youtubeMadeForKids),
        .bind(SavedSettings.youtubeChannel, \.youtubeChannel, \.$youtubeChannel),
        .bind(SavedSettings.youtubeChannels, \.youtubeChannels, \.$youtubeChannels),
        .bind(SavedSettings.youtubeDefaultChannelID, \.youtubeDefaultChannelID, \.$youtubeDefaultChannelID),
        .bind(SavedSettings.screenCaptureDisplayUUID, \.screenCaptureDisplayUUID, \.$screenCaptureDisplayUUID),
        .bind(SavedSettings.autoRecordOnStart, \.autoRecordOnStart, \.$autoRecordOnStart),
        .bind(SavedSettings.recordingCountdownSeconds, \.recordingCountdownSeconds, \.$recordingCountdownSeconds),
        // Shelved (docs/specs/shelved.md): the value is kept, but a Release build never turns it on.
        .bind(SavedSettings.recordSystemAudio, \.recordSystemAudio, \.$recordSystemAudio,
              importing: { Shelved.effectiveMacSound(stored: $0, macSoundAvailable: Shelved.macSound) }),
        .bind(SavedSettings.includeMeetingAudio, \.includeMeetingAudio, \.$includeMeetingAudio),
        .bind(SavedSettings.saveEachVoice, \.saveEachVoice, \.$saveEachVoice),
        .bind(SavedSettings.recordingCameraShape, \.recordingCameraShape, \.$recordingCameraShape),
        .bind(SavedSettings.shareDelivery, \.shareDelivery, \.$shareDelivery),
        .bind(SavedSettings.startingSceneID, \.startingSceneID, \.$startingSceneID),
        .bind(SavedSettings.studioOn, \.studioOn, \.$studioOn),
        .bind(SavedSettings.recordArrangement, \.recordArrangement, \.$recordArrangement),
        .bind(SavedSettings.stageLayoutState, \.stageLayoutState, \.$stageLayoutState),
        .bind(SavedSettings.className, \.className, \.$className),
    ]
}

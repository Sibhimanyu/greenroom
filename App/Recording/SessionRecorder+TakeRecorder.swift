import Foundation

/// `SessionRecorder` as the film-maker `SessionRun` drives. `configure` sets the flags in the order the coordinator
/// always did (the microphone first: changing it can restart the tap).
extension SessionRecorder: TakeRecorder {
    func configure(_ settings: TakeSettings) {
        microphoneUID = settings.microphoneUID
        recordsSystemAudio = settings.recordsSystemAudio
        recordsMeetingAudio = settings.recordsMeetingAudio
        recordsShareSound = settings.recordsShareSound
        recordsVoices = settings.recordsVoices
        recordsOwnerFromStart = settings.ownerVoiceFromStart
        recordsOwnShareTrack = settings.recordsOwnShareTrack
        recordsPhoneMic = settings.recordsPhoneMic
        extraMics = settings.extraMics
        voiceOwnerName = settings.voiceOwnerName
        voiceOwnerUserID = settings.voiceOwnerUserID
        voiceNameLookup = settings.voiceNameLookup
        recordsChat = settings.recordsChat
        recordsReactions = settings.recordsReactions
        questionSeed = settings.questionSeed
        recordsLayers = settings.recordsLayers
        firstFramePieces = settings.firstFramePieces
    }
}

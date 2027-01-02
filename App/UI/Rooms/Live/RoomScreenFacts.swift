//
//  RoomScreenFacts.swift
//  Greenroom Rooms
//
//  Everything the open room's screen is made from that is not the room itself or the visit: one read of the engine
//  and the services (`RoomFactsReading.swift`), as plain values. `RoomModel.make` sees nothing else, so a test can
//  say what is on screen in a situation by filling this in.
//

import Foundation

/// What macOS says about the camera and the microphone.
struct RoomAccessAnswers: Equatable {
    var cameraAsked = true
    var cameraAllowed = true
    var micAsked = true
    var micBlocked = false
    /// Something is left to ask before a room can open.
    var undetermined: Bool {
        RoomAccessAsk.undetermined(cameraAsked: cameraAsked, cameraAllowed: cameraAllowed, micAsked: micAsked)
    }
}

/// The answers, kept: each asking costs milliseconds and a room is read many times a second. Read again when a room
/// opens, when the app comes forward and after asking.
@MainActor final class RoomAccessKept {
    private let ask: () -> RoomAccessAnswers
    private var kept: RoomAccessAnswers?
    init(_ ask: @escaping () -> RoomAccessAnswers) { self.ask = ask }

    var answers: RoomAccessAnswers {
        if let kept { return kept }
        let asked = ask()
        kept = asked
        return asked
    }

    func readAgain() { kept = nil }
}

struct RoomNoKey: Equatable {}

/// An answer macOS is slow to give, for a question the beat asks many times a second: asked again once it is
/// `seconds` old, so a change from outside arrives with nothing having to say so.
@MainActor final class RoomAnswerKept<Key: Equatable, Value> {
    private let seconds: TimeInterval
    private let now: () -> TimeInterval
    private let ask: (Key) -> Value
    private var kept: (key: Key, value: Value, at: TimeInterval)?

    init(for seconds: TimeInterval, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         ask: @escaping (Key) -> Value) {
        (self.seconds, self.now, self.ask) = (seconds, now, ask)
    }

    func of(_ key: Key) -> Value {
        let time = now()
        if let kept, kept.key == key, time - kept.at < seconds { return kept.value }
        let value = ask(key)
        kept = (key, value, time)
        return value
    }

    func readAgain() { kept = nil }
}

extension RoomAnswerKept where Key == RoomNoKey {
    var answer: Value { of(RoomNoKey()) }
}

struct RoomScreenFacts: Equatable {
    /// Whether the second camera that counts has a picture (`RoomSecondWatch`).
    var secondPicture = RoomSecondPicture.there
    /// Your phone by the code here: a second camera only.
    var herePhones: [RoomDeviceChoice] = []
    /// What a room without its own countdown or background uses. Read for Room settings alone.
    var appLook = RoomAppLook()
    /// Someone in the call but you.
    struct Guest: Equatable {
        var id: UInt32
        var name: String
        var isMuted = false
        var hasJoinedAudio = true
        var videoOn = true
        /// Zoom\u{2019}s id that lasts the meeting, across a rejoin.
        var persistentID: String? = nil
        var handUp = false
    }
    /// Someone at the call's door.
    struct Waiting: Equatable { var id: UInt32; var name: String }
    struct Phone: Equatable {
        var uid: String
        var name: String
        var connected = true
        /// Its camera is in the picture.
        var onStage = false
        var micTurnedOn = false
    }

    var isCall = false
    /// Why the call that last ended did, and whether the call takes no chat to everyone.
    var callEnd = RoomCallEnd.other
    var callChatOff = false
    /// When the call software says the call ends, and the account that hosts it where that is known.
    var callEndsAt: Date?
    var callAccount: String?
    /// Someone in the call is sharing their screen.
    var someoneShares = false
    var cameraIsOff = false
    /// This Mac's screen or the whiteboard is shared.
    var sharing = false
    var shareKind = ShareTarget.Kind.display
    var micIsOn = true
    var micBlocked = false

    var devicesAsked = false
    var phones: [Phone] = []
    /// The voice the phone whose sound is arriving goes by.
    var phoneVoice: String?
    /// Phones only waited for (a short drop, a locked screen): nothing is said of them.
    var phonesWaited: [String] = []
    var laptopAsked = false
    var laptops: [HotSwitchRules.Presenter] = []
    /// Presenters let in whose page has left.
    var laptopsAway: [HotSwitchRules.Presenter] = []
    /// Day 27: those whose page can chat.
    var chatSlots: Set<Int> = []
    var picturedSlots: Set<Int> = []
    var onAirSlot: Int?
    var laptopKnocks: [Knock] = []

    var callGuests: [Guest] = []
    /// You host the call, so its people can be muted.
    var canMuteCall = false
    /// You host the call, what it says of its lock, and whether only the host may share there.
    var hostsCall = false, callLocked = false, callOnlyHostShares = false
    var callWaiting: [Waiting] = []
    var crewAsked = false
    var crew: [CoHostRules.Person] = []
    var crewRequests: [CoHostRules.Request] = []
    /// The shots the picture can be put on, by id.
    var shots: Set<String> = []

    var peopleHere = RoomPeopleHere()

    // The recording and what can be wrong.
    var isOpen = false
    var isUp = false
    var isRecording = false
    /// The room keeps its last five minutes.
    var keepsClips = false
    var onCallAndJoined = false
    var directNames: [String] = []
    var directMovingNames: [String] = []
    var directCount = 0
    /// Said while a guest's sound or picture has stopped arriving.
    var guestStoppedWords: String?
    /// Presenters sending computer sound, by slot, and whose was muted for having the call in it.
    var laptopSound: [Int: RoomPersonSound] = [:]
    var echoedPresenter: String?
    var online = true
    var reconnecting = false
    /// The clock: when this was read.
    var now: TimeInterval = 0
    var sound = SoundRoutes.Facts()
    /// Whose screen the call is showing, with its sound.
    var othersShareName: String?
    /// What the room's picture says of why it is as it is.
    var recordingSentence = ""
    var soundVerdict = SoundVerdict.ready
    var micFlow: MicFlow?
    var phoneLevel: Double?
    var guestSoundRefused = false
    var sharedSoundOut = false
    /// Its tries are used up.
    var sharedSoundStopped = false
    var guestsCannotHear = false
    /// Microphones plugged into this Mac.
    var microphones: [RoomDeviceChoice] = []
    var chosenMicUID = ""
    var speakers: [RoomDeviceChoice] = []
    var chosenSpeakerUID = ""
    var systemMicUID: String?
    var systemMicName: String?
    var cameras: [RoomDeviceChoice] = []
    /// Every camera this Mac knows, a paired phone that is away too: the chosen one is only gone when it left this.
    var knownCameras: [RoomDeviceChoice] = []
    /// What the engine would use with no camera chosen for the room.
    var engineCameraUID: String?

    var micOff = RoomOffState.settled
    var cameraOff = RoomOffState.settled
    var micReturn = RoomOffState.settled
    var takeFailure: String?
    var wakeWords: String?
    /// The main microphone that went away in this recording, and the one being heard now (nil: none).
    var micLost: String?
    var micNow: String?
    var stoppedWords: String?
    var stoppedForSpace = false
    var stoppedOffersDocuments = false
    var folderWords: String?
    var spaceMinutes: Int?
    /// Put away by the host and still so.
    var micLostPutAway = false
    var folderPutAway = false
    var spacePutAway = false
    var onBattery = false
    var batteryPercent: Int?

    var signedIn = false
    var accountReady = false
    var directGaveUp = false

    // The bar, the panels and the questions.
    var countdown: Int?
    var countdownSeconds = 0
    /// The call takes your video under 720 lines now.
    var callVideoSmall = false
    var paused = false
    var saving = false
    var takeBusy = false
    var lastRoomBusy = false
    var keepsSeparately = false
    /// The camera on air of those to pick from.
    var mainCameraID: String?
    /// The other microphones being recorded, each with what it hears now; only while their card is up.
    var extraSounds: [RoomSoundLine] = []
    /// The call's own link, once its meeting is up.
    var meetingLink: String?
    var directInUse = false
    var accountNeedsPermission = false
    var signedInBefore = false
    var addsGuestWhileRecording = false
    var presenterCode: String?
    var presenterProblem: String?
    /// The presenter on air whose connection dropped and is not back.
    var reconnectingSlot: Int?
    /// Read only while Add people is open.
    var helperPage = RoomHelperPage()
    /// The helper code and who came with it; nil while it can’t be fetched.
    var helperCode: RoomHelperCode? = nil
    var helperCodeMissing: String? = nil
    var helperRows: [RoomInvitedRow] = []
    /// Why nobody else can be an operator.
    var runTaken: String?
    var crewNotes: [CrewRules.Note] = []
    /// This room's recordings.
    var recordings: [RoomRecording] = []
    var recordingsOpen = false
    var savedFileExists = false
    /// This app has the editor.
    var hasEditor = false
    var questions = Questions()
    /// What closing would lose of the audience's questions.
    var waitingQuestions = ""
    var exitAsk: ExitAsk?
    /// `CoordinatorController.roomMeetingIsOpen`, and the room\u{2019}s link without a call.
    var meetingOpen = false

    struct Questions: Equatable {
        var takesAnytime = false
        var serviceTakesAnytime: Bool?
        var sessionStarted = false
        /// The room's services are running, so what went wrong with them is worth saying.
        var servicesUp = false
        var audienceHadCode = false
        var code: String?
        var joinAddress: String?
        var joinLink: String?
        var problem: String?
        var shownID: String?
        var slotNote: String?
        var list: [AudienceQuestion] = []
    }

    struct MicFlow: Equatable {
        var secondsWithoutSamples: TimeInterval
        var levelDB: Double?
        var gotSamples: Bool
    }
}

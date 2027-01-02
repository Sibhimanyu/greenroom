//
//  RoomModel.swift
//  Greenroom Rooms
//
//  Everything the screens draw. No engine types, Foundation only. The words worked out from the values (bar
//  lines, sheet titles) live with them, so the two bars and every screen say the same thing. The values it is made
//  of are in Room…Values.swift; panels and the toolbar in RoomModelPanels.swift and RoomModelToolbar.swift.
//
import Foundation

struct RoomModel: Equatable {
    var room: SavedRoom
    /// Room settings, with the devices there are. Nil: only what the room itself says.
    var setupPage: RoomSetupPage? = nil
    /// Room settings of the open room, with what only the open room knows: its guest link.
    var settingsPage: RoomSetupPage {
        var page = setupPage ?? RoomSetupPage(room: room)
        // The full page is made for Room settings alone. Displays and Recording read this one too: without the room\u{2019}s
        // pictures they listed no Picture, and a copy of one lost it.
        if setupPage == nil {
            page.pictures = audience?.pictures ?? []
            page.secondCamera = secondCamera
        }
        page.guestsCanWork = guestsCanWork
        // "Works every time" is said only while it would.
        let lasting = room.linkGiven != nil && guestsCanWork
        if room.ownLink == nil && (joinLink != nil || lasting) {
            page.linkLine = lasting ? "Works every time you open this room" : "For the call that is open now"
            page.canCopyLink = joinLink != nil
            page.linkCopied = linkCopied
        }
        return page
    }
    var phase: RoomPhase = .open
    /// nil when not recording.
    var recording: RoomTake? = nil
    /// The room keeps its last five minutes, so a clip can be saved with nothing recording.
    var keepsClips = false
    var people: [RoomPerson] = []
    /// The call lets you mute its people: you host it.
    var callMutable = false
    /// "Mute everyone" was pressed and somebody heard then is still heard.
    var mutingEveryone: RoomWaitSign? = nil
    /// You host the people here: the room can be locked, and who may share chosen.
    var offersSecurity = false
    var locked = false, onlyYouShare = false
    /// Those at a locked door, who are not asked about until it is unlocked.
    var waitingOutside = 0
    var audienceCount = 0
    /// Set by samples only (SamplePictures).
    var sample = SampleLook()
    var questions: [RoomQuestionLine] = []
    /// The room has "Past questions" to show.
    var hasPastQuestions = false
    var feedback: [RoomFeedbackLine] = []
    /// The lines the Feedback panel has shown.
    var seenFeedback: Set<String> = []
    /// Something was recorded since the room opened.
    var recordedThisVisit = false
    var chat: [RoomChatLine] = []
    /// The people are in their own window.
    var peopleIsOut = false
    /// The recording has a layout of its own; nil records your view.
    var separate: RoomRecordingView? = nil
    var chatPanel = RoomChatPanel()
    var problem: RoomProblem? = nil
    var justSaved: RoomSavedTake? = nil
    /// The last recording could not be saved.
    var notSaved = false
    var knocks: [RoomKnock] = []

    // The bar.
    var micOn = true
    var cameraOn = true
    var micName = "MacBook"
    var cameraName = "MacBook"
    /// The mics and cameras to pick from (`actions.chooseMic`, `actions.chooseCamera`).
    var micChoices: [RoomDeviceChoice] = []
    /// "Same as the Mac" and this Mac\u{2019}s outputs; empty where there is only one, which is no question.
    var speakerChoices: [RoomDeviceChoice] = []
    var cameraChoices: [RoomDeviceChoice] = []
    var secondCamera = RoomSecondCamera()
    /// Seconds left before recording starts, else nil (`actions.cancelCountdown`).
    var countdown: Int? = nil
    /// Why Record and Stop must wait, such as a take starting or being saved; nil when they can be pressed.
    var isBusy: String? = nil
    /// You are sharing this Mac's screen.
    var iAmSharing = false
    /// You share and nobody but you can see it: it is only kept for the recording (`RoomScreenViewers`).
    var screenUnseen = false
    /// The warning before the call\u{2019}s time limit, on your screen only.
    var callEnding: RoomCallEnding?
    /// The call is on again and nobody has opened the link yet.
    var callOnAgain = false
    /// Is the call on: the chip beside the room\u{2019}s name. Nil where there is no call to speak of.
    var callStatus: RoomCallStatus?

    // MARK: Drawing (bar)
    /// The pen button is offered; `drawing` is set while the tools are up.
    var canDraw = false
    var drawing: RoomDrawing? = nil

    // The panel and what floats.
    var tab: RoomTab = .people
    /// The card beside the picture was asked for, showing `tab`.
    var cardOpen = false
    /// The page of Room settings a press asked for, until the page takes it.
    var setupAsk: RoomSetupPart? = nil
    var add: RoomAddState? = nil
    /// Invited and not in yet. Not people here: never counted.
    var invited: [RoomInvitedRow] = []
    var notice: RoomPictureNotice? = nil
    var menuOpen = false
    var keyAsks = RoomKeyAsks()
    var sheet: RoomSheet? = nil
    /// The question a row asks where it was pressed (`RoomConfirmKeeper`); `closeFromBack`: Back asked it.
    var confirm: RoomConfirm? = nil
    var closeFromBack = false
    var toast: RoomToast? = nil
    /// Every short message as it was said, shown or not: how a web press hears what the Mac said of it.
    var toastsSaid = 0
    var lastToast: RoomToast? = nil
    /// From the people helping, to you alone. Never part of a picture.
    var helperNotes: [RoomHelperNote] = []

    /// The six digits.
    var code = ""
    /// The room was just made: its name is selected in the title bar.
    /// Record counts down first; the Record menu ticks it.
    var countdownIsOn = false
    /// What it counts down, 0 for none: the Record menu\u{2019}s segments.
    var countdownSeconds = 0
    /// The room is a call: the camera menu\u{2019}s "People on the call see" is there.
    var onCall = false
    /// The real link to join in this room, when there is one.
    var joinLink: String? = nil
    var hides: Set<RoomExtra> = []
    /// "Participants see" (`RoomPictureMenu`). Nil while nobody can see what you share.
    var peopleSee: RoomPeopleSeeShown? = nil

    // MARK: Only what is there (day 19)
    /// Facts that have just gone, still counted (`RoomShownHold`).
    var lingering: Set<RoomShownFact> = []
    var noRecordings = false
    var guestsCanWork = true
    var sharedKind: RoomShownShare? = nil

    /// Said where the questions would be, with a Sign in button.
    var questionsSignIn: String? = nil
    /// Where the audience asks, or what they wait for.
    var questionsNote: String? = nil
    /// The link the audience scans to ask. Set only while they can ask.
    var questionsLink: String? = nil
    var questionsProblem: String? = nil
    /// A helper put another question up first, so your Show was undone: said until it goes by itself.
    var questionsClash: String? = nil
    /// The service takes this room's questions whether or not it records; and it is doing so now (day 16).
    var questionsAnytime = false
    var questionsTaken = false
    /// What is being typed into "Add a question".
    var askDraft = RoomAskDraft()
    /// What closing the room would lose of the audience's questions, in words; empty when nothing waits.
    var waitingQuestions = ""
    /// Closing disconnects remote people; said in the sheet's words.
    var disconnectsRemote = false
    /// Closing ends a meeting (`RoomSessionRules.meetingIsOpen`), whose link the room keeps for next time.
    var meetingOpen = false, linkKept = true, linkSent = false
    /// The editor or "Describe changes" has changes that closing the room would lose.
    var unsaved = false
    /// People at the door who were told "Not now": listed quietly, still with Let in.
    var waiting: [RoomKnock] = []
    /// The room is a call that is open: said in People while nobody has joined.
    var callIsOpen = false
    /// A guest's video has not reached the picture, so the call's own video is shown in its place; with its shares.
    var callVideo = false, someoneShares = false
    /// This copy of the room is for the Recording panel: its picture is the recorded one, not your view.
    var recordedPicture = false
    /// What is going into the take, while one runs.
    var recordingInfo: RoomRecordingInfo? = nil
    var recordingCardOpen = false
    var linkCopied = false
    /// The audience screen: nil where there is none to offer.
    var audience: RoomAudience? = nil

    // MARK: Watch and recordings (W-watch)
    /// This room's recordings are up in the card beside the picture.
    var recordingsOpen = false

    // MARK: Joining
    /// Who closing would put out, by name.
    var disconnectsNames: [String] = []
    /// macOS refused the microphone: it shows as off.
    var micBlocked = false
    /// Whose card is up.
    var personOpen: String? = nil
    var openPerson: RoomPerson? { people.first { $0.id == personOpen } }

    // MARK: Reactions (day 28, `RoomReactions`)
    /// The questions page\u{2019}s emoji now up.
    var crowd: [RoomReactionGroup] = []
    /// Who has a tile on a screen of this Mac: everyone else\u{2019}s emoji is on their row.
    var inSight: Set<String> = []
    /// The two "Reactions" switches. Nil: not offered.
    var audienceReactions: Bool? = nil
    var recordingReactions: Bool? = nil
    /// Which of them the audience screen and the recording draw (`RoomShownReactions`).
    var shownReactions = RoomShownReactions.standard
    /// What came since the room opened, most first; newest first, the last 50; this recording\u{2019}s number.
    var reactionsCame: [RoomReactionCount] = []
    var reactionsIn: [RoomReactionRow] = []
    var recordingReactionCount: Int? = nil
    /// The card of the host\u{2019}s own six is up.
    var reactCardOpen = false
    /// The Reactions panel was asked for beside the picture.
    var reactionsCardOpen = false
    /// The toolbar\u{2019}s smile: somebody else is here, or Questions is on.
    var offersReact: Bool { hasSomebodyElse || room.questionsOn }

    /// Who "Mute everyone" mutes: the others who can be heard. None while one of the call\u{2019}s would stay heard.
    var mutable: [String] {
        // Heard: their sound is connected and on. Not muted is not enough for one who never connected it.
        let heard = participants.filter { $0.isRemote && $0.micOn && $0.menu?.contains(.mute) == true }.map(\.id)
        return !callMutable && heard.contains { $0.hasPrefix("zoom:") } ? [] : heard
    }
    var offersMuteEveryone: Bool { mutable.count >= 2 }

    // MARK: Controls (night 2)
    /// "Which window?" is up.
    var windowChooser: RoomWindowChooser? = nil
    /// This Mac's other microphones, to record beside the chosen one.
    var extraMics: [RoomDeviceChoice] = []
    /// A slide show opened in another window than the shared one: asked in the room and the sharing bar only.
    var slideShowOffer = false
    /// The laptop whose screen waits while something else is shared: "Maya is sharing. Show it?"
    var laptopAsking: String?
    /// Day 13: "Maya's laptop has a second display. Show the audience screen on it?"
    var cableAsking: String? = nil
    /// Off here, not yet confirmed off in the call: the button is the off one, with a ring once that takes long.
    var micTurningOff = false
    var cameraTurningOff = false

    // MARK: Panels (day 11)
    /// Questions, Feedback and the audience screen in windows of their own.
    var windowsOut: Set<RoomPanel> = []
    /// The Faces window is up.
    var facesIsOut = false
    /// The Gallery window is up.
    var galleryIsOut = false

    // MARK: Recording layout (day 17)
    /// The panel is open with "Same as my view" chosen: nothing is recorded differently, so `separate` is nil.
    var layoutPanel: RoomRecordingView? = nil
    /// "Share your screen?", as the room opens.
    var shareAsk: RoomShareCard? = nil
    /// Which question is up on the island, for the whole room (`RoomAskingQueue`); nil before the store has asked.
    var turn: RoomTurn? = nil
    /// Warnings still true that `problem` does not show: put away by the room, or behind the line it shows.
    var otherWarnings: [RoomProblem] = []
    /// The island\u{2019}s desk says it; the store puts it here as it does `turn`.
    var closedWarning: RoomClosedWarning? = nil
    /// The call\u{2019}s video is small and One picture is on: said on the island after every question.
    var pictureBlurry = false
    /// This window fills the shared screen: the screen's place in your view, as shares of the picture.
    var screenFilled: CGRect? = nil
}

/// What the card beside the picture holds.
enum RoomCard: Equatable { case add, audience, people, questions, recording, recordings, saved, person, recordingView, reactions }

// MARK: Worked out

extension RoomModel {
    /// Counted on the People tab and button.
    var waitingCount: Int { knocks.count }
    var onStage: [RoomPerson] { people.filter { !$0.isCrew && !$0.isAway } }
    var crew: [RoomPerson] { people.filter(\.isCrew) }
    /// The Participants list (`RoomPerson.tier`).
    var participants: [RoomPerson] { people.filter { $0.tier == .participant && !$0.isAway } }
    /// The Team, those joining, away and reconnecting included.
    var team: [RoomPerson] {
        people.filter { $0.tier == .team }.enumerated()
            .sorted { ($0.element.teamRank, $0.offset) < ($1.element.teamRank, $1.offset) }.map(\.element)
    }
    /// Everybody who is here, wherever they are counted or listed by name: the participants, never the team.
    var counted: [RoomPerson] { participants }
    /// Only you on stage.
    var isSolo: Bool { onStage.count < 2 }
    var hasRemote: Bool { participants.contains(where: \.isRemote) }
    /// Who shares a screen: you, else someone in the room.
    var sharer: RoomPerson? {
        iAmSharing ? onStage.first(where: \.isYou) : onStage.first(where: \.isSharing)
    }
    var isRecording: Bool { recording != nil }
    /// What was asked for last (the store puts the others away when one is asked for). Someone at the door and a
    /// new display are not cards here: the island at the top of the screen says them.
    var card: RoomCard? {
        if add != nil { return .add }
        // A panel in a window of its own is never beside the picture too: the next thing takes the place.
        if audience?.asked == true && !isOut(.audience) { return .audience }
        if openPerson != nil { return .person }
        if cardOpen && !isOut(shownTab.panel) { return shownTab == .questions ? .questions : .people }
        if reactionsCardOpen && !isOut(.reactions) { return .reactions }
        if recordingCardOpen && isRecording { return .recording }
        if recordingsOpen { return .recordings }
        if audience?.isCardOpen == true && !isOut(.audience) { return .audience }
        if justSaved != nil && !isRecording { return .saved }
        // The recording layout's panel stays beside the picture whenever nothing else was asked for.
        return recordingLayoutPanel.map { !$0.isOut && !$0.isHidden } == true ? .recordingView : nil
    }
    var hasSomeoneAtTheDoor: Bool { !knocks.isEmpty }
    /// The whiteboard is in the room's picture, and its tools on the toolbar.
    var stopShareWords: String { screenUnseen ? RoomShareStopWords.remove : RoomShareStopWords.stop }
    var stopShareTip: String {
        screenUnseen ? RoomShareStopWords.tip(recording: isRecording) : RoomShareStopWords.stop
    }
    func stopShareSpoken(_ state: String) -> String { screenUnseen ? stopShareTip : "Stop sharing your screen, \(state)" }
    var boardUp: Bool { iAmSharing && sharedKind == .whiteboard }
    /// While the camera's card is up, its two buttons are the way on: no bar and no Add people. A take that is
    /// rolling keeps its bar, so it can be stopped.
    var showsControls: Bool { notice?.kind != .cameraBlocked || isRecording || countdown != nil || confirm?.fromBack == false }
    /// The message pill over a page. In a room with its controls up, the Chat button has the count.
    func showsChatPill(inRoom: Bool) -> Bool {
        !inRoom || (!showsControls && !chatCardIsShowing)
    }
    /// The card beside the picture is showing the messages themselves.
    var chatCardIsShowing: Bool { card == .people && shownTab == .chat }
    /// The take's problem, for the pages that don't show the room.
    var recordingProblem: RoomProblem? { problem.flatMap { $0.isAboutTheRecording ? $0 : nil } }
    /// The pill's words while someone waits behind another card.
    var doorWords: String? {
        let names = knocks.map(\.name)
        guard let first = names.first else { return nil }
        return names.count == 1 ? "\(first) is waiting" : "\(names.count) are waiting"
    }
    /// Your camera alone may be cropped to fill the window; nothing else may.
    /// The whole recorded frame is shown, outlined, while recording or about to: nothing of it is cut.
    var framesRecording: Bool { isRecording || countdown != nil }
    var fillsPicture: Bool { !framesRecording && isSolo && cameraOn && sharer == nil && questionOnScreen == nil }
    /// The picture ends above the controls whenever something in it may reach the bottom: nobody's face or name is
    /// ever under the bar. Only your own camera, filling the window, and a message have the bar on them.
    var pictureClearsBar: Bool { framesRecording || (!fillsPicture && notice == nil) }
    var questionsPill: String {
        guard isRecording || questionsTaken, !questions.isEmpty else { return "Questions on" }
        return RoomsWords.count(questions.count, "question")
    }
    var questionOnScreen: RoomQuestionLine? { questions.first(where: \.isOnScreen) }
    /// The next question to take, for the folded bar.
    var nextQuestion: RoomQuestionLine? { room.questionsOn && (isRecording || questionsTaken) ? questions.first : nil }
    /// People and Chat are always there; Questions when on, or while its button has the card open.
    var tabs: [RoomTab] {
        var list: [RoomTab] = [.people, .chat]
        if room.questionsOn || tab == .questions { list.append(.questions) }
        if !crew.isEmpty || !feedback.isEmpty || tab == .feedback { list.append(.feedback) }
        return list
    }
    var shownTab: RoomTab { tabs.contains(tab) ? tab : .people }
    // MARK: Words

    /// "On"; "Ready" when the room is set up for one and no screen is there yet; else "Off".
    var audienceLine: String {
        if audience?.isOn == true || audience?.laptop?.live != nil {
            // With a layout of its own the row names it, as Recording layout does.
            if audience?.laptop?.live == nil, let layout = audience?.show.layout, layout != .room {
                return RoomAudienceLayouts.title(layout, own: room.setup?.ownLayouts ?? [])
            }
            return "On"
        }
        let setUp = room.setup?.uses?.audience == true || room.audienceScreen != nil
        return setUp && audience?.displays.isEmpty != false ? "Ready" : "Off"
    }
    /// The title bar's pill for the audience screen, when there is one to show: its words, and what is read out.
    var audiencePill: (title: String, spoken: String)? {
        guard let audience, card != .audience else { return nil }
        // Not while that display is asked about on the island: it is the same thing twice.
        if audience.hasNewScreen && audience.ask == nil && !audience.saysMirrored { return ("New display", "A new display is waiting. Open it") }
        if audience.laptop?.lost != nil { return ("Audience screen", "The audience screen came off a laptop. Open it") }
        if audience.laptop?.waiting != nil { return ("Audience screen", "The audience screen is waiting for a laptop. Open it") }
        if audience.isOn || audience.laptop?.live != nil { return ("Audience screen", "The audience screen is on. Open it") }
        // Out in its window with nothing on it yet: the pill is still its button.
        return isOut(.audience) ? ("Audience screen", "The audience screen is in its own window. Bring it forward") : nil
    }
    /// The Questions panel before anything can be asked: a service that takes them any time is being opened.
    var questionsNotYetWords: String { questionsAnytime ? "Opening questions\u{2026}" : "Questions open when you record." }
    var closeSheet: RoomCloseWords {
        var words = RoomSessionRules.closeWords(meeting: meetingOpen, linkKept: linkKept,
                                                recording: isRecording, here: disconnectsNames,
                                                unnamed: disconnectsRemote, waiting: waitingQuestions, linkSent: linkSent)
        guard unsaved else { return words }
        // One question, never two: with nothing else to lose it is about the changes.
        if !meetingOpen && !isRecording && countdown == nil && !disconnectsRemote && waitingQuestions.isEmpty {
            return RoomAskFirst.discardOnClose
        }
        words.text += " " + RoomAskFirst.unsavedLost
        return words
    }
    var closeSheetTitle: String { closeSheet.title }
    var closeSheetText: String { closeSheet.text }
}

/// The room\u{2019}s picture while it is cropped to fill: what can be seen of it.
struct RoomPictureSeen: Equatable {
    /// The frame the picture fills, centred.
    var frame: CGSize
    /// What the control bar lies over at the bottom of that frame.
    var covered: CGFloat = 0
}

/// Where something laid over a person\u{2019}s tile goes when the picture fills its frame and is cut at the sides or at
/// the top and bottom: the part of the tile that can be seen. Pure.
enum RoomMarkPlace {
    /// Kept off the frame\u{2019}s edge, so nothing sits in its rounded corners.
    static let clear: CGFloat = 8

    /// The whole picture of `shape` filling `frame`, in the frame\u{2019}s points from its top-left corner.
    static func picture(shape: CGFloat = 16.0 / 9, in frame: CGSize) -> CGRect {
        let width = max(frame.width, frame.height * shape)
        let height = width / shape
        return CGRect(x: (frame.width - width) / 2, y: (frame.height - height) / 2, width: width, height: height)
    }

    /// `tile`: shares of the picture, origin top-left. The answer is in the frame\u{2019}s points.
    static func place(tile: CGRect, shape: CGFloat = 16.0 / 9, in seen: RoomPictureSeen) -> CGRect {
        let whole = picture(shape: shape, in: seen.frame)
        let there = CGRect(x: whole.minX + tile.minX * whole.width, y: whole.minY + tile.minY * whole.height,
                           width: tile.width * whole.width, height: tile.height * whole.height)
        let open = CGRect(x: 0, y: 0, width: seen.frame.width, height: max(seen.frame.height - seen.covered, 0))
            .insetBy(dx: clear, dy: clear)
        let shown = there.intersection(open)
        return shown.isNull ? .zero : shown
    }

    /// What the program\u{2019}s own name, along the tile\u{2019}s bottom, still takes off the bottom of `place`.
    static func nameZone(tile: CGRect, shape: CGFloat = 16.0 / 9, in seen: RoomPictureSeen, place: CGRect) -> CGFloat {
        let whole = picture(shape: shape, in: seen.frame)
        let height = tile.height * whole.height
        let bottom = whole.minY + tile.maxY * whole.height
        return max(max(height * 0.16, 26) - (bottom - place.maxY), clear)
    }
}

/// Where the picture sits between the title bar and the bottom of the window: as large as fits, centred in the
/// room left by the control bar. Pure, so the tests can hold it at any window shape.
enum RoomPictureFrame {
    /// Your camera alone is cropped to fill, but never further than these shapes.
    static let tallest: CGFloat = 4.0 / 3.0
    static let widest: CGFloat = 2.2

    enum Kind { case message, camera, whole }

    /// `barRoom` is the height the control bar takes at the bottom of `space`.
    static func place(in space: CGSize, kind: Kind, barRoom: CGFloat) -> CGRect {
        var area = space
        if kind == .whole { area.height -= barRoom }
        let size: CGSize
        switch kind {
        case .message: size = area
        case .camera:
            let width = min(area.width, area.height * widest)
            size = CGSize(width: width, height: min(area.height, width / tallest))
            // The bar is on the picture only when the picture reaches it.
            if size.height <= space.height - barRoom { area.height -= barRoom }
        case .whole:
            let width = max(0, min(area.width, area.height * 16 / 9))
            size = CGSize(width: width, height: width * 9 / 16)
        }
        return CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}

//
//  RoomSetupRules.swift
//  Greenroom Rooms
//
//  Room settings: what its page shows of one room, its words and its presses. Plain values.
//

import Foundation

/// The pages of Room settings.
enum RoomSetupPart: String, CaseIterable {
    case main, displays, audience, second, recording, you, picture

    /// Where Back goes; nil on the first page, which has none.
    var back: RoomSetupPart? {
        switch self {
        case .main: return nil
        case .audience, .second: return .displays
        default: return .main
        }
    }

    var title: String {
        switch self {
        case .main: return "Room settings"
        case .displays: return "Displays"
        case .audience: return "Audience screen"
        case .second: return "My screen"
        case .recording: return "Recording layout"
        case .you: return "Camera, microphone and look"
        case .picture: return RoomArtRules.title
        }
    }
}

/// What the engine takes of a room’s choices. The test stand-ins follow these too.
enum RoomEngineRules {
    /// `listed`: the cameras attached now and every paired phone, there or away. An away phone is taken: it is
    /// filmed as soon as it connects. One that is not listed is left to the fallback.
    static func takesCamera(_ uid: String, listed: [String]) -> Bool { !uid.isEmpty && listed.contains(uid) }

    /// Whether picking it changes anything. `saved` too: while an away phone is the choice, what is filmed is the
    /// fallback, and picking the fallback must still take the phone’s place.
    static func changesCamera(_ uid: String, filmed: String?, saved: String?, off: Bool) -> Bool {
        off || uid != filmed || (saved != nil && uid != saved)
    }
}

/// An open room’s recording as it is being made now, which a press for this visit alone may have moved.
struct RoomLiveRecording: Equatable {
    var separate = false
    var mode = RoomRecordingMode.auto
    var people: [RoomRecordingView.Person] = []
}

/// What Room settings shows of one room. The room may be open or only listed.
struct RoomSetupPage: Equatable {
    /// The open room\u{2019}s displays as they are, plugged in or not; a closed room has none to tell.
    var displays: [DisplayKnown]? = nil
    var secondCamera = RoomSecondCamera()
    var room: SavedRoom
    /// The devices there are; the chosen one is the room\u{2019}s own, none while it is the same as in Settings.
    var cameras: [RoomDeviceChoice] = []
    var mics: [RoomDeviceChoice] = []
    var speakers: [RoomDeviceChoice] = []
    /// The microphones that can be recorded beside the main one, ticked as the room has them.
    var extraMics: [RoomDeviceChoice] = []
    var guestsCanWork = true
    var questionsReason: String? = nil
    /// The guest link\u{2019}s line, while there is one to speak of; only an open room has it.
    var linkLine: String? = nil
    var canCopyLink = false
    var linkCopied = false
    /// "Use my personal meeting link": nil with no account that has one.
    var personal: RoomPersonalRow? = nil
    /// What this room counts down and has behind you: its own, else the app\u{2019}s, which it starts from.
    var countdown = 0
    var background = RoomBackground()
    /// The open room\u{2019}s call takes your video small now.
    var videoSmall = false
    /// There is a picture of your own on this Mac.
    var hasOwnPicture = false
    /// The room\u{2019}s own pictures.
    var pictures: [RoomPictureItem] = []
    /// Its own picture for its card, chosen or not.
    var ownCover: RoomPictureItem? = nil
    /// Only the open room has one.
    var recording: RoomLiveRecording? = nil
    /// Paired phones that are not connected: one that is the room’s camera is waited for.
    var awayPhones: [RoomDeviceChoice] = []
    var setup: RoomSetup { room.setup ?? RoomSetup() }
}

/// The personal meeting link in Room settings.
struct RoomPersonalRow: Equatable {
    var isOn: Bool
    /// Its number, spaced.
    var number: String
    /// The link this room goes by now, nil while it has none.
    var link: String?
    var line: String?
}

/// The app\u{2019}s own countdown and background: what a room starts from.
struct RoomAppLook: Equatable {
    var countdown = 0
    var background = RoomBackground()
    var hasOwnPicture = false
    /// The folder rooms.json is in, where their pictures are.
    var appData: URL? = nil
}

/// Which of the Mac\u{2019}s sound inputs are microphones someone could pick. While a call runs, macOS lists its own
/// working devices and the speakers (it listens to them to take echo away) beside the real ones.
enum RoomMicList {
    private static let working = ["CADefaultDeviceAggregate", "VPAUAggregateAudioDevice"]
    private static let speakers: Set<String> = ["BuiltInSpeakerDevice", "BuiltInHeadphoneOutputDevice"]

    static func isListed(uid: String, name: String) -> Bool {
        !speakers.contains(uid) && !working.contains { uid.hasPrefix($0) || name.hasPrefix($0) }
    }
}

/// How many tiles go in a row, and which.
enum RoomsTileRules {
    /// Three to a row; four where that saves a row.
    static func columns(_ count: Int) -> Int { count == 4 || count > 6 ? 4 : 3 }

    static func rows(_ count: Int, columns: Int) -> [Range<Int>] {
        stride(from: 0, to: max(count, 0), by: max(columns, 1)).map { $0..<min($0 + max(columns, 1), count) }
    }
}

/// The questions on "Camera, microphone and look", in their order: one row each, and none where there is nothing
/// to choose between.
enum RoomYouRow: Equatable { case camera, secondCamera, callView, mic, speaker, alsoRecord, background }

extension RoomSetupRules {
    static func youRows(_ page: RoomSetupPage) -> [RoomYouRow] {
        var rows: [RoomYouRow] = []
        // A lone camera is no question, unless the room keeps another one that may come back.
        if page.cameras.count > 1 || isElsewhere(page.room.cameraUID, page.cameras) { rows.append(.camera) }
        // Also the way to a phone, so there with any camera at all.
        if !page.cameras.isEmpty || page.secondCamera.chosen != nil { rows.append(.secondCamera) }
        if page.secondCamera.chosen != nil { rows.append(.callView) }
        if page.mics.count > 1 || isElsewhere(page.room.micUID, page.mics) { rows.append(.mic) }
        if page.speakers.count > 1 || isElsewhere(page.room.speakerUID, page.speakers) { rows.append(.speaker) }
        if !page.extraMics.isEmpty { rows.append(.alsoRecord) }
        rows.append(.background)
        return rows
    }

    /// A device of the room\u{2019}s own that is not among those here. Empty is "Same as the Mac".
    private static func isElsewhere(_ uid: String?, _ list: [RoomDeviceChoice]) -> Bool {
        guard let uid, !uid.isEmpty else { return false }
        return !list.contains { $0.id == uid }
    }

    /// The answer a camera or microphone row shows without being opened.
    static func deviceAnswer(_ chosen: String?, _ list: [RoomDeviceChoice], away: [RoomDeviceChoice]) -> String {
        guard let chosen else { return same }
        if chosen.isEmpty { return macs }
        return list.first { $0.id == chosen }?.name
            ?? away.first { $0.id == chosen }.map { "Waiting for \($0.name)" } ?? "Not plugged in"
    }

    static func alsoRecordAnswer(_ extra: [RoomDeviceChoice]) -> String {
        let ticked = extra.filter(\.isChosen).map(\.name)
        return ticked.isEmpty ? "Nothing" : ticked.joined(separator: ", ")
    }

    /// Count down\u{2019}s segments: the usual ones, and the room\u{2019}s own where it is another.
    static func countdownSeconds(_ chosen: Int) -> [Int] {
        countdowns.contains(chosen) ? countdowns : (countdowns + [chosen]).sorted()
    }

    static func countdownSegment(_ seconds: Int) -> String { seconds <= 0 ? "Off" : "\(seconds) s" }
}

/// Room settings\u{2019} words and presses.
enum RoomSetupRules {
    static let personalSwitch = "Use my personal meeting link"
    static let personalOnLine = "The same link in every room that uses it. Anyone who has it can ask to join."
    static let personalOpenLine = "The same link in every room that uses it. It lets people in without asking."
    static let personalWaits = "Changes when the room is next opened"
    static let personalFellBack = "This visit uses the room\u{2019}s own link."

    /// `found`: the connected account\u{2019}s, nil until it is read. `held`: what an open room goes on with meanwhile,
    /// `.some(nil)` for its own link.
    static func personalRow(_ room: SavedRoom, found: RoomGuestLink?, held: RoomGuestLink??,
                            fellBack: Bool = false, spaced: (String) -> String = { $0 }) -> RoomPersonalRow? {
        guard let account = room.personalLink ?? found else { return nil }
        let isOn = room.personalLink != nil
        let inForce = held ?? room.personalLink
        var line: String?
        if inForce?.meetingID != room.personalLink?.meetingID {
            line = fellBack ? personalFellBack : personalWaits
        } else if isOn {
            line = (found?.toldOpen ?? room.personalLink?.toldOpen) == true ? personalOpenLine : personalOnLine
        }
        return RoomPersonalRow(isOn: isOn, number: spaced(String(account.meetingID)),
                               link: (inForce ?? room.guestLink).map { room.ownLink ?? $0.joinURL }, line: line)
    }

    static let same = "Same as in Settings"
    static let macs = "Same as the Mac"
    static let off = "Off"
    static let webControl = "Control from the web"
    static let webControlLine = "Signed in, you can run this room from your other devices."
    static let asks = "Asks when you plug in a screen"
    static let comesOn = "Comes on when you plug in a screen"
    /// The switches\u{2019} names, wherever the same thing is named.
    static let guestsSwitch = "Participants can join"
    static let questionsSwitch = "Questions"
    static let recordSwitch = "Start recording"
    static let autoAdmitSwitch = "Let people in automatically"
    static let autoAdmitLine = "They wait until you open the room, then come straight in."
    /// On the Participants panel while it is on.
    static let comeStraightIn = "People come straight in"
    static let youLetIn = "You let each person in"
    static let fromNowOn = "Let everyone in from now on"
    /// Day 28: the audience screen\u{2019}s switch and the recording\u{2019}s, and what each does while on.
    static let reactions = "Reactions"
    static let reactionsOnScreen = "Emoji rise over the screen and fade. No names."
    static let reactionsInRecording = "Emoji rise over the recording and fade. No names."
    static let shareSwitch = "Share my screen"
    static let audienceSwitch = "Use an audience screen"

    /// A line under a switch never says what would happen if it were on.
    static func switchLine(isOn: Bool, on: String?, off: String? = nil) -> String? { isOn ? on : off }

    /// Under a screen\u{2019}s switch while off: a room never told asks, so that is what happens now.
    static func offLine(_ setup: RoomSetup) -> String? { setup.uses == nil ? asks : nil }
    static let audienceFoot = "Each one shows as soon as it is there. Until then the screen shows your room\u{2019}s name."
    static let linkRow = "Room link"

    /// With the audience seeing what you see there are no parts listed for the foot to be about.
    static func foot(under layout: RoomAudienceLayout) -> String? { layout == .room ? nil : audienceFoot }

    static let secondFoot = "With two screens plugged in, both come on. With one, the audience screen goes first."

    static let countdowns = [0, 3, 5, 10]
    static let onLaptop = "On a presenter\u{2019}s laptop"
    static let onLaptopLine = "Comes on by itself when a laptop that can do it joins"
    /// Named here alone, as other call apps name them.
    static let noBackground = "None"
    static let blurBackground = "Blur"

    /// The backgrounds listed, by the names Settings has for them.
    static func backgrounds(_ page: RoomSetupPage) -> [(id: String, name: String)] {
        [("normal", noBackground), ("blur", blurBackground)]
            + CameraBackgroundPreset.offered.map { ($0.rawValue, $0.label) }
            + (page.hasOwnPicture ? [("own", "Your picture")] : [])
    }

    static func backgroundChosen(_ background: RoomBackground) -> String {
        if background.kind != "image" { return background.kind }
        return background.picture.hasPrefix("custom") ? "own" : CameraBackgroundPreset.shown(background.picture)
    }

    static func countdownName(_ seconds: Int) -> String { seconds <= 0 ? "Off" : "\(seconds) seconds" }

    static func filled(_ app: RoomAppLook, _ page: RoomSetupPage) -> RoomSetupPage {
        var page = page
        page.countdown = page.room.setup?.countdown ?? app.countdown
        page.background = page.room.setup?.background ?? app.background
        page.hasOwnPicture = app.hasOwnPicture
        page.pictures = app.appData.map { RoomPictureStore(appData: $0).pictures(of: page.room.id) } ?? []
        page.ownCover = app.appData.flatMap { RoomPictureStore.covers(appData: $0).pictures(of: page.room.id).last }
        return page
    }

    static func title(_ piece: SecondPiece) -> String {
        switch piece {
        case .everyone, .list: return SecondDisplayRules.title(piece)
        default: return piece.rawValue.prefix(1).uppercased() + piece.rawValue.dropFirst()
        }
    }

    /// "Everyone, recording and chat".
    static func sentence(_ words: [String]) -> String {
        guard let first = words.first else { return "" }
        let rest = words.dropFirst().map { $0.prefix(1).lowercased() + $0.dropFirst() }
        guard let last = rest.last else { return first }
        return ([first] + rest.dropLast()).joined(separator: ", ") + " and " + last
    }

    /// The parts listed: every one, as this is a plan. The recording only where it has a layout of its own.
    /// What Escape does in Room settings: a name being typed ends first.
    enum Escape: Equatable { case endName, endLayoutName, back, close }
    static func escape(renaming: Bool, renamingLayout: Bool, hasBack: Bool) -> Escape {
        if renaming { return .endName }
        if renamingLayout { return .endLayoutName }
        return hasBack ? .back : .close
    }

    static func parts(_ setup: RoomSetup) -> [RoomAudiencePart] {
        RoomAudiencePart.allCases.filter { $0 != .recording || setup.separateRecording }
    }

    /// What is wanted, as it reads: with nothing recorded separately, the recording is the room.
    static func wanted(_ setup: RoomSetup) -> Set<RoomAudiencePart> {
        var out = setup.audience.wanted
        if !setup.separateRecording, out.remove(.recording) != nil { out.insert(.room) }
        return out
    }

    static func audienceLine(_ setup: RoomSetup) -> String {
        guard let uses = setup.uses else { return asks }
        guard uses.audience else { return off }
        if setup.audience.pick != nil { return RoomAudienceLayouts.title(setup.audience.layout, own: setup.ownLayouts) }
        switch setup.audience.layout {
        case .auto, .own: return RoomAudienceLayouts.title(setup.audience.layout, own: setup.ownLayouts)
        default: break
        }
        let words = parts(setup).filter(wanted(setup).contains).map(\.title)
        return words.isEmpty ? "Your room\u{2019}s name" : sentence(words)
    }

    static func secondLine(_ setup: RoomSetup) -> String {
        guard let uses = setup.uses else { return asks }
        guard uses.second else { return off }
        return uses.pieces.isEmpty ? "Nothing yet" : sentence(uses.pieces.map(title))
    }

    static func recordingLine(_ setup: RoomSetup) -> String {
        guard setup.separateRecording else { return RoomRecordingViewRules.same }
        let title = RoomRecordingViewRules.title(setup.recordingLayout, people: [], own: setup.ownLayouts)
        return "\(RoomRecordingViewRules.separate): \(title)"
    }

    /// The recording row: what is kept, or, in the open room while it differs, what is being recorded now.
    static func recordingLine(_ page: RoomSetupPage) -> String {
        let kept = page.setup
        guard let now = page.recording, now.separate != kept.separateRecording
                || (now.separate && now.mode != kept.recordingLayout)
        else { return recordingLine(kept) }
        let title = RoomRecordingViewRules.title(now.mode, people: now.people, own: kept.ownLayouts)
        let line: String
        if !now.separate { line = RoomRecordingViewRules.same }
        else if case .person = now.mode { line = "Only \(title)" }
        else { line = "\(RoomRecordingViewRules.separate): \(title)" }
        return line + ", for now"
    }

    static func youLine(_ page: RoomSetupPage) -> String {
        var own = [(page.cameras, page.room.cameraUID), (page.mics, page.room.micUID), (page.speakers, page.room.speakerUID)].compactMap { list, uid in
            uid.map { uid in
                uid.isEmpty ? macs : list.first { $0.id == uid }?.name
                    ?? page.awayPhones.first { $0.id == uid }.map { "Waiting for \($0.name)" }
                    ?? "A device that is not plugged in"
            }
        }
        if page.setup.extraMics != nil { own += page.extraMics.filter(\.isChosen).map(\.name) }
        return own.isEmpty ? same : own.joined(separator: ", ")
    }

    /// The tiles that are green: what a press would take off.
    static func lit(_ setup: RoomSetup) -> Set<RoomAudiencePart> {
        RoomAudienceRules.shown(wanted(setup), Set(RoomAudiencePart.allCases))
    }

    static func press(_ part: RoomAudiencePart, _ setup: inout RoomSetup) {
        var now = RoomAudienceNow()
        setup.audience.wanted = wanted(setup)
        RoomAudienceRules.press(part, &setup.audience, &now, there: Set(RoomAudiencePart.allCases))
    }

    /// Deleting the one the room records with goes back to Auto.
    static func delete(layout id: String, _ setup: inout RoomSetup) {
        RoomOwnRules.delete(id, in: &setup.ownLayouts)
        if setup.recordingLayout == .own(id) { setup.recordingLayout = .auto }
        if setup.pictureLayout == RoomPictureLayout.word(own: id) { setup.pictureLayout = nil }
        if setup.audience.layout == .own(id) { setup.audience.layout = .room }
        // Nor does a display go on naming it.
        for i in setup.screens.indices {
            switch setup.screens[i].show {
            case .audience(let word) where word == RoomAudienceLayout.own(id).word:
                setup.screens[i].show = .audience(layout: RoomAudienceLayout.room.word)
            case .mine(let pieces, id): setup.screens[i].show = .mine(pieces, own: nil)
            default: break
            }
        }
        if setup.mineLayout == id { setup.mineLayout = nil }
        for i in setup.moreScreens.indices where setup.moreScreens[i].own == id { setup.moreScreens[i].own = nil }
    }

    static func deleteQuestion(_ layout: RoomOwnLayout) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Delete \u{201C}\(layout.name)\u{201D}?", text: "Recordings made with it stay as they are.",
                           button: "Delete")
    }

    static func press(_ piece: SecondPiece, _ setup: inout RoomSetup) {
        var uses = setup.uses ?? RoomScreenUses()
        let had = uses.pieces.contains(piece)
        uses.pieces = SecondPiece.allCases.filter { $0 == piece ? !had : uses.pieces.contains($0) }
        setup.uses = uses
    }

    static func use(_ use: ScreenUse, _ on: Bool, _ setup: inout RoomSetup) {
        var uses = setup.uses ?? RoomScreenUses()
        if use == .audience { uses.audience = on }
        if use == .people { uses.second = on }
        setup.uses = uses
    }

    /// The displays told to be left as they are, by name.
    static func leftAlone(_ setup: RoomSetup) -> [(id: String, name: String)] {
        setup.screens.filter(\.leftAlone).map {
            ($0.identity.uuid, $0.identity.displayName)
        }
    }

    /// Two uses on, and a screen remembered for each.
    static func canSwap(_ setup: RoomSetup) -> Bool {
        setup.uses?.audience == true && setup.uses?.second == true
            && setup.screens.contains { $0.use == .audience } && setup.screens.contains { $0.use == .people }
    }

    static func swapLine(_ setup: RoomSetup) -> String {
        func name(_ use: ScreenUse) -> String { setup.screens.last { $0.use == use }?.identity.name ?? "" }
        return "\(name(.audience)) is the audience\u{2019}s, \(name(.people)) is yours."
    }

    static func swap(_ answers: inout [ScreenAnswer]) {
        guard let audience = answers.first(where: { $0.use == .audience })?.show,
              let mine = answers.first(where: { $0.use == .people })?.show else { return }
        let role = answers.first { $0.use == .people }?.role
        for i in answers.indices where answers[i].use != .nothing {
            let wasAudience = answers[i].use == .audience
            answers[i].show = wasAudience ? mine : audience
            answers[i].role = wasAudience ? role : nil
        }
    }
}

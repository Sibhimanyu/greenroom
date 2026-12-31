//
//  RoomsSettingsModel.swift
//  Greenroom Rooms
//
//  What the Settings page draws and what a press does. No engine types: the live side is
//  Live/LiveRoomsSettings.swift. Test-compiled.
//

import Combine
import Foundation

/// Something on the page that was asked for from outside: the room's Background row, or the shortcuts.
enum RoomsSettingsPart: Equatable {
    case background, shortcuts, help

    /// The old Settings tab names that still arrive ("cameraLook", "shortcuts"); every other one is just the page.
    static func of(tab: String?) -> RoomsSettingsPart? {
        switch tab {
        case "cameraLook": return .background
        case "shortcuts": return .shortcuts
        case "help": return .help
        default: return nil
        }
    }
}

struct RoomsSettingsChoice: Identifiable, Equatable {
    var id: String
    var name: String
    var isChosen = false
}

/// Help, in rooms' own words.
enum RoomsHelpWords {
    static let lines = [
        "Open a room. You see yourself at once.",
        "Add people: you let everyone in. The code needs no account. A moderator\u{2019}s or operator\u{2019}s email invite is for that address.",
        "Press Record when you want to keep it. Recordings are on this Mac, under Recordings.",
        "Share shows a whole screen, one window or a presenter\u{2019}s laptop. Others never see \(AppIdentity.appName)\u{2019}s own windows.",
        "While a room is open, keys work from any app too. They are under Keyboard shortcuts.",
    ]
}

extension RoomsShortcutLine {
    /// Exactly the keys that work.
    static var rooms: [RoomsShortcutLine] {
        RoomKey.allCases.filter(\.hasCommandKey).map { .init(title: $0.title, keys: $0.keys, spoken: $0.spoken) }
    }
}

struct RoomsShortcutLine: Identifiable, Equatable {
    var title: String
    var keys: String
    var spoken: String
    var id: String { title }
}

/// One action on the Keyboard shortcuts card.
struct RoomsShortcutRow: Identifiable, Equatable {
    /// The `RoomKey`'s raw value.
    var id: String
    var title: String
    /// With Command, while Rooms is in front; "" for none.
    var front = ""
    var frontSpoken = ""
    /// From any app; "" when cleared.
    var anywhere = ""
    var anywhereSpoken = ""
    /// Why the key from any app does not work now.
    var off: String? = nil

    var fieldSpoken: String {
        "\(title), anywhere, \(anywhere.isEmpty ? "none" : anywhereSpoken)" + (off.map { ", \($0)" } ?? "")
    }
}

/// The Keyboard shortcuts card.
struct RoomsShortcutPage: Equatable {
    /// The Room menu's parts, a line between each.
    var groups: [[RoomsShortcutRow]] = []
    /// The row that is listening for a key.
    var recording: String? = nil
    /// Why the key just pressed was not taken, in one line.
    var refused: String? = nil
    /// "Shortcuts over other apps".
    var isAnywhere = true
    var voiceOver = false
    var wispr = false

    var rows: [RoomsShortcutRow] { groups.flatMap { $0 } }

    var line: String {
        if voiceOver { return "VoiceOver uses Control and Option, so the Anywhere keys are off." }
        return isAnywhere ? "While a room is open, the Anywhere keys work from any app." : "Only the In front keys work now."
    }

    var wisprLine: String? {
        wispr && isAnywhere && !voiceOver ? "Wispr Flow can listen while you hold Control and Option, so it may wake with these keys." : nil
    }

    static let putBack = RoomPrompt(title: "Put the usual keys back?", text: "The keys you chose for Anywhere are replaced.",
                                    presses: [RoomPress("Put them back", .main), RoomPress(RoomPrompt.cancel, .wayOut)])

    /// The Room menu's names, without what a press would do now.
    static func name(_ key: RoomKey) -> String {
        switch key {
        case .record: return "Record"
        case .clip1: return "Save the Last Minute"
        case .clip2: return "Save the Last 2 Minutes"
        case .clip3: return "Save the Last 3 Minutes"
        case .clip4: return "Save the Last 4 Minutes"
        case .clip5: return "Save the Last 5 Minutes"
        case .mark: return "Mark This Moment"
        case .mute: return "Mute"
        case .camera: return "Camera"
        case .share: return "Share"
        case .draw: return "Draw on Screen"
        case .faces: return "Faces"
        case .participants: return "Participants"
        case .gallery: return "Gallery"
        case .chat: return "Chat"
        case .reactions: return "Reactions"
        case .letIn: return "Let the Next Person In"
        case .nextQuestion: return "Show Next Question"
        case .joinCard: return "Join Card"
        case .end: return "End the Room"
        }
    }

    static func of(_ map: [RoomKey: RoomShortcut], off: [RoomKey: String] = [:], recording: RoomKey? = nil,
                   refused: String? = nil, anywhere: Bool = true, voiceOver: Bool = false,
                   wispr: Bool = false) -> RoomsShortcutPage {
        let groups = RoomTopMenuRules.groups.map { group in
            group.map { key in
                RoomsShortcutRow(id: key.rawValue, title: name(key), front: key.keys, frontSpoken: key.spoken,
                                 anywhere: map[key]?.glyphs ?? "", anywhereSpoken: map[key]?.spoken ?? "",
                                 off: anywhere && !voiceOver ? off[key] : nil)
            }
        }
        return RoomsShortcutPage(groups: groups, recording: recording?.rawValue,
                                 refused: recording == nil ? nil : refused,
                                 isAnywhere: anywhere, voiceOver: voiceOver, wispr: wispr)
    }
}

struct RoomsSettingsValues: Equatable {
    enum Account: Equatable {
        case signedOut(problem: String?)
        case signingIn(code: String)
        case signedIn(name: String, email: String)
    }
    /// What is in the large picture.
    enum Picture: Equatable {
        /// A room is open: its own picture, the one that is recorded.
        case room
        /// This page's own look through the chosen camera.
        case camera
        case needsAccess
        case blocked
        /// Why there is nothing to show, in a line.
        case nothing(String)
    }

    var account: Account = .signedOut(problem: nil)
    var signedOut: Bool { if case .signedOut = account { return true }; return false }
    var guestsConnected = false
    /// It was connected and stopped working since.
    var guestsRanOut = false
    var picture: Picture = .camera
    /// Width over height of the picture: the camera's own; a room's is the recorded 16:9.
    var pictureShape: CGFloat = 16.0 / 9
    var cameraName = "No camera"
    var cameras: [RoomsSettingsChoice] = []
    var micName = "Same as the Mac"
    var mics: [RoomsSettingsChoice] = []
    var speakerName = "Same as the Mac"
    /// Empty where there is only one speaker: no question.
    var speakers: [RoomsSettingsChoice] = []
    var micBlocked = false
    var background = "None"
    var backgrounds: [RoomsSettingsChoice] = []
    var folderTitle = "Saved in Documents"
    /// Why the folder just chosen was not taken.
    var folderProblem: String? = nil
    var spaceLine = ""
    /// nil: the cloud copy can't work yet, so there is no row.
    var copiesToCloud: Bool? = nil
    var countdown = 3
    var keys = RoomsShortcutPage()
    var version = ""
    /// "Recording 12:04" while the room this was opened from records.
    var recording: String? = nil
    var signOutBlocked: String? = nil

    var countdownChoices: [RoomsSettingsChoice] {
        let seconds = [0, 3, 5, 10]
        return (seconds.contains(countdown) ? seconds : (seconds + [countdown]).sorted())
            .map { RoomsSettingsChoice(id: String($0), name: Self.countdownName($0), isChosen: $0 == countdown) }
    }

    static func countdownName(_ seconds: Int) -> String { seconds <= 0 ? "Off" : "\(seconds) seconds" }

    /// "10 GB left, about 2 hours of recording". `secondsLeft` already keeps the reserve back.
    static func spaceLine(freeBytes: Int64?, secondsLeft: Double) -> String {
        guard let freeBytes else { return "" }
        let gigabytes = max(0, Int((Double(freeBytes) / 1_000_000_000).rounded()))
        let minutes = Int(max(0, secondsLeft) / 60)
        let time: String
        if minutes < 1 {
            time = "no room to record"
        } else if minutes < 90 {
            time = "about \(minutes) minutes of recording"
        } else {
            time = "about \(Int((Double(minutes) / 60).rounded())) hours of recording"
        }
        return "\(gigabytes) GB left, \(time)"
    }
}

struct RoomsSettingsActions {
    var back: () -> Void = {}
    /// Opens the setup again, with what is done shown as done.
    var runSetup: () -> Void = {}
    var signIn: () -> Void = {}
    var cancelSignIn: () -> Void = {}
    var openSignInPage: () -> Void = {}
    var signOut: () -> Void = {}
    /// Opens the service's own web page.
    var connectGuests: () -> Void = {}
    var chooseCamera: (String) -> Void = { _ in }
    var chooseMic: (String) -> Void = { _ in }
    var chooseSpeaker: (String) -> Void = { _ in }
    var chooseBackground: (String) -> Void = { _ in }
    var showFolder: () -> Void = {}
    var changeFolder: () -> Void = {}
    var toggleCloudCopy: () -> Void = {}
    var setCountdown: (Int) -> Void = { _ in }
    var askAccess: () -> Void = {}
    var openCameraSettings: () -> Void = {}
    var openMicSettings: () -> Void = {}
    /// Listen for this action's new key.
    var recordShortcut: (String) -> Void = { _ in }
    /// The key code and AppKit's modifiers, pressed while one listens.
    var shortcutPressed: (UInt32, UInt) -> Void = { _, _ in }
    var stopShortcut: () -> Void = {}
    var resetShortcuts: () -> Void = {}
    /// "Shortcuts over other apps".
    var setAnywhere: (Bool) -> Void = { _ in }
}

/// The microphone's live level, 0 to 1, apart from the values so only the bars redraw.
final class RoomsSettingsMeter: ObservableObject {
    @Published var level: Double = 0
    /// Sound has arrived, however quiet: proof that the allowed microphone works.
    @Published var delivering = false
}

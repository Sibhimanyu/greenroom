//
//  MeetingBarModel.swift
//  Greenroom
//
//  The pure half of the floating meeting bar: what each cell says, what its
//  menu holds in each state, what its hover help reads, and how wide the bar
//  is. Foundation and the shortcut model only, so the test target compiles
//  this file as it is and the off-screen render draws the same values.
//
//  The bar (MeetingControls.swift draws it from the coordinator,
//  MeetingBarContent.swift draws it from a snapshot) follows these rules, set
//  by the owner on 2026-11-13 after "some of the buttons don't even make sense":
//
//   - every icon that is not universal carries a word (Meeting, Draw);
//   - one timer inside the REC pill, the recording's own length (it matches the
//     file), whose hover help gives the meeting time;
//   - End is the only red control (the REC dot is a signal, not a control);
//   - what is used rarely folds into the REC menu and the More menu, and
//     nothing is lost.
//
import Foundation

// MARK: - What the bar is told

/// Everything the bar's cells show, as plain values.
struct MeetingBarSnapshot: Equatable {
    var inMeeting = true
    var muted = false
    /// This Mac is on the meeting's audio. Off it, the mic cell joins instead of muting (R97.2).
    var hasAudio = true
    var cameraOn = true
    /// Who sees the camera right now (this meeting's state).
    var cameraState = CameraState.everyoneAndMe
    /// Stop video (R49): Zoom's own video is off; nothing goes to the meeting.
    var videoStopped = false
    /// R30.6: chat or reactions are on the recording (and how many messages wait for Show); nil when nothing is.
    var overlay: OverlayIndicator.Line?
    /// Greenroom's own meeting window exists, so there is a "Meeting" button.
    var videoButtons = true
    var unread = 0
    var participants = 1
    /// Raised hands, yours not counted: the yellow badge on the people count.
    var hands = 0
    var phase: RecordingPhase = .idle
    var classSeconds: TimeInterval = 0
    var recordingSeconds: TimeInterval = 0
    var drawing = false
    var canDraw = true
    /// R92: Draw is on the bar only when it can apply (or the tools are open, to close them).
    var showsDraw: Bool { ShareStopRules.showsDraw(canDraw: canDraw, drawing: drawing) }
    var chatOpen = false
    /// The notes bar is open (the Notes icon is lit).
    var notesOpen = false
    /// Why Notes cannot be opened now (`NotesRules.openBlock`); nil: it may.
    var notesBlock: String?
    /// The Meeting Views icon is live; with the setting off it is dimmed.
    var hasViews = true
    /// "End Meeting for All" when hosting, "Leave Meeting" otherwise: what End does.
    var endName = "End Meeting for All"
    /// End was pressed once and waits for the second press.
    var endArmed = false
    var endAskTitle = ""
    /// The REC pill was pressed once and waits for Confirm.
    var recStopArmed = false
    var endAskDetail = ""
    /// The two armed buttons' words (EndConfirm.words).
    var endKeepLabel = "Keep going"
    var endConfirmLabel = "End for everyone"
    /// When the confirm wait began and how long it lasts (the countdown fill).
    var endAskStartedAt: Date?
    var endAskTimeout: TimeInterval = 6
}

// MARK: - Text

enum MeetingBarModel {

    /// m:ss, or h:mm:ss past the hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "Mute (⌃⌥⌘M)": the control's name, and the key the person has bound to it
    /// (never a hardcoded one). With no key bound, just the name.
    static func help(_ name: String, _ action: ShortcutAction?, _ bindings: ShortcutBindings) -> String {
        guard let action, let combo = bindings.combo(for: .action(action)) else { return name }
        return "\(name) (\(combo.glyphs))"
    }

    /// The REC pill.
    struct RecordPill: Equatable {
        /// "REC", "Paused", "Record", "Starting\u{2026}", "Saving\u{2026}".
        var label: String
        /// The recording's length, while a recording runs. Nil otherwise.
        var time: String?
        /// Hover help: the recording's own length beside the meeting time.
        var help: String
        /// What VoiceOver says.
        var spoken: String
        var showsDot: Bool
        var dotIsLive: Bool
        /// A recording can be started or stopped from this pill.
        var hasMenu: Bool
        /// Nothing is recording: the pill is a plain one-click Record button.
        var isButton = false
    }

    /// The pill carries ONE timer: while recording, the recording's own length, so it
    /// matches the file (owner, 2026-11-29; it was the meeting's time, which ran ahead of
    /// the file by however late Record was pressed). The meeting time is in the hover help
    /// ("Recording 1:29 \u{00B7} meeting 1:38"), so two clocks are never on screen unexplained.
    static func recordPill(_ phase: RecordingPhase, classSeconds: TimeInterval,
                           recordingSeconds: TimeInterval) -> RecordPill {
        let cls = clock(classSeconds), rec = clock(recordingSeconds)
        switch phase {
        case .recording:
            return RecordPill(label: "REC", time: rec,
                              help: "Recording \(rec) \u{00B7} meeting \(cls)",
                              spoken: "Recording, \(rec). Meeting time \(cls). Menu",
                              showsDot: true, dotIsLive: true, hasMenu: true)
        case .paused:
            return RecordPill(label: "Paused", time: rec,
                              help: "Recording paused at \(rec) \u{00B7} meeting \(cls)",
                              spoken: "Recording paused at \(rec). Meeting time \(cls). Menu",
                              showsDot: true, dotIsLive: false, hasMenu: true)
        case .countdown:
            return RecordPill(label: "Starting\u{2026}", time: nil,
                              help: "Recording is about to start. Open the menu to cancel it.",
                              spoken: "Recording is about to start. Menu",
                              showsDot: false, dotIsLive: false, hasMenu: true)
        case .saving:
            return RecordPill(label: "Saving\u{2026}", time: nil,
                              help: "Saving the recording",
                              spoken: "Saving the recording",
                              showsDot: false, dotIsLive: false, hasMenu: false)
        case .idle:
            return RecordPill(label: "Record", time: nil,
                              help: "Start recording \u{00B7} meeting \(cls)",
                              spoken: "Start recording",
                              showsDot: true, dotIsLive: false, hasMenu: false, isButton: true)
        }
    }

    // MARK: Menus

    struct RecordActions {
        var start: () -> Void = {}
        /// Stops and saves the file. It ends nothing for anybody else, so it is
        /// not asked about (CoordinatorController.requestEnd says the same).
        var stop: () -> Void = {}
        var togglePause: () -> Void = {}
        var cancelCountdown: () -> Void = {}
    }

    /// The REC pill's menu, per state. An item that does not apply is absent,
    /// not greyed, as in the menu bar's menu.
    static func recordMenu(_ phase: RecordingPhase, _ bindings: ShortcutBindings,
                           _ a: RecordActions) -> [MenuEntry] {
        func key(_ action: ShortcutAction) -> KeyCombo? { bindings.combo(for: .action(action)) }
        // R115.3: the rows and their words are the phase's (`RecordingPhase.menuChoices`); this only binds the keys and actions.
        var out: [MenuEntry] = []
        for row in phase.menuChoices {
            switch row {
            case .start: out.append(.item(row.title, shortcut: key(.toggleRecording), a.start))
            case .cancelCountdown: out.append(.item(row.title, shortcut: key(.toggleRecording), a.cancelCountdown))
            case .saving: out.append(.item(row.title, enabled: false, {}))
            case .pause, .resume: out.append(.item(row.title, shortcut: key(.togglePause), a.togglePause))
            case .stop:
                out.append(.separator)
                out.append(.item(row.title, shortcut: key(.toggleRecording), a.stop))
            }
        }
        return out
    }

    /// R97.4: the puck's recording rows. Nothing recording: none (a greyed Stop Recording is an item that cannot
    /// apply). The puck cannot show the stop question, so these act at once, as the bar's menu does. The rows are the
    /// phase's, minus Start (R115.3).
    static func puckRecordingRows(_ phase: RecordingPhase, togglePause: @escaping () -> Void,
                                  stop: @escaping () -> Void) -> [MenuEntry] {
        phase.menuChoices.filter { $0 != .start }.map { row in
            switch row {
            case .pause, .resume: return .item(row.title, togglePause)
            case .stop, .cancelCountdown: return .item(row.title, stop)
            case .saving, .start: return .item(row.title, enabled: false, {})
            }
        }
    }

    /// One icon cell: its glyph, hover help (with the key the person bound) and
    /// what VoiceOver says. `on` lights it with the brand tint.
    struct IconCell: Equatable {
        var symbol: String
        var help: String
        var spoken: String
        var on = false
        /// The corner badge of the symbol (Only me: the struck eye).
        var symbolBadge: String? = nil
        /// The glyph's colour token: camera state Off is quiet (`.neutral`), Stop video is Zoom's red
        /// (`.stopped`, R49). Views map it onto their own colours (VisibilityIcon.swift, MeetingTheme).
        var tint: VisibilitySymbol.Tint = .primary
    }

    /// Notes: lit while the notes bar is open.
    static func notesCell(open: Bool, _ bindings: ShortcutBindings) -> IconCell {
        IconCell(symbol: "note.text",
                 help: help(open ? "Hide your feedback bar" : "Show your feedback bar: your plan and feedback, only you see it",
                            .toggleNotes, bindings),
                 spoken: open ? "Hide feedback" : "Show feedback", on: open)
    }

    /// The one camera button (owner, 2026-11-25: the Zoom video button and the bubble cell merged).
    /// A click toggles the camera for everyone (`cameraClickTarget`); its small arrow opens the four
    /// states (`cameraStateMenu`). For this meeting only; the saved default is in Settings -> Layouts.
    /// The symbol shows the state (Zoom\u{2019}s camera, the dashed look for Only everyone, the struck
    /// eye for Only me, video.slash for Off, VisibilitySymbols.swift); tooltip and spoken label say its name.
    static func cameraStateCell(_ state: CameraState) -> IconCell {
        IconCell(symbol: VisibilitySymbol.camera(state).name,
                 help: "Camera: \(state.name). \(state.detail) Click to turn it \(state == .off ? "on" : "off"); the arrow has your cameras and Stop video.",
                 spoken: "Camera: \(state.name). Click to turn it \(state == .off ? "on" : "off")",
                 on: state != .everyoneAndMe && state != .off,
                 symbolBadge: VisibilitySymbol.camera(state).badge,
                 tint: VisibilitySymbol.camera(state).tint)
    }

    /// What a click on the camera button does: any "on" state goes Off; Off comes back as the last
    /// "on" state (Only everyone returns as Only everyone). With nothing shared Off would leave an
    /// empty picture, so a click then leaves the state alone.
    static func cameraClickTarget(current: CameraState, lastOn: CameraState, noCameraAllowed: Bool) -> CameraState {
        CameraStateSession.clickTarget(current: current, lastOn: lastOn, noCameraAllowed: noCameraAllowed)
    }

    /// The camera shortcut's toast: the state it left the camera in, in the four words.
    static func cameraShortcutToast(_ state: CameraState) -> String { "Camera: \(state.name)" }

    /// The camera button's arrow menu, everywhere it appears: (the toolbar's) the cameras, then a divider and
    /// Stop video, always last (R49). The four "Who sees my camera" states are gone (R18.10): the camera is on or
    /// off, and the button's click does that. Stop video is not a state.
    static func cameraMenu(videoStopped: Bool, cameras: [MenuEntry] = [],
                           toggleVideo: @escaping () -> Void) -> [MenuEntry] {
        let row = StopVideoRules.menuRow(videoStopped: videoStopped, toggle: toggleVideo)
        // The row brings its own divider; with no cameras above it there is nothing to divide.
        return cameras.isEmpty ? Array(row.dropFirst()) : cameras + row
    }

    /// Meeting Views: opens the views submenu's entries as a menu of its own.
    static func viewsCell(_ bindings: ShortcutBindings) -> IconCell {
        IconCell(symbol: "square.grid.2x2", help: "Meeting views: open the active speaker, gallery or shared screen in a window of its own",
                 spoken: "Meeting views. Menu")
    }

    /// Collapse to the small round button.
    static func collapseCell(_ bindings: ShortcutBindings) -> IconCell {
        // The Meeting button's arrows pulled in, in a circle: "shrink to the
        // small round button" (circle.circle read as a target; owner, 2026-11-17).
        IconCell(symbol: "arrow.down.right.and.arrow.up.left.circle",
                 help: help("Collapse the bar to a small round button", .toggleMeetingBar, bindings),
                 spoken: "Collapse to the small button")
    }
}

// MARK: - Width

/// The bar's size, from its cells, so the panel and the content cannot disagree.
/// Left to right: grip, Collapse, Meeting, Views, | mic, camera (with its arrow), | REC pill and
/// pause, | Share, Draw, Notes, | chat, people, | End. Share opens the Present menu: what the
/// class sees, your look, the layout.
enum MeetingBarLayout {
    static let height: CGFloat = 44
    static let spacing: CGFloat = 2
    static let leadingPad: CGFloat = 4
    static let trailingPad: CGFloat = 8
    static let grip: CGFloat = 18
    static let meeting: CGFloat = 78
    static let icon: CGFloat = 32
    /// The camera button: an icon and the small arrow that opens the four states.
    static let cameraArrow: CGFloat = 12
    static let camera: CGFloat = icon + cameraArrow
    /// The REC pill, the same width in every state so the bar never jumps.
    static let recPill: CGFloat = 132
    static let pause: CGFloat = 28
    /// The pill and the pause slot beside it: one cell. Not recording, the pill
    /// takes the whole cell, so there is no hole where pause will be.
    static let recCell: CGFloat = recPill + pause
    /// Draw and Share are icon-only, the width of the mic and camera.
    static let draw: CGFloat = icon
    static let present: CGFloat = icon
    static let people: CGFloat = 46
    static let end: CGFloat = 52
    /// A hairline and 4pt each side.
    static let divider: CGFloat = 9

    /// Notes, Views (only beside the Meeting button, which is what makes views
    /// exist), Collapse: three icons where the \u{22EF} menu was. The Views slot
    /// follows `videoButtons`, so the panel's width has one switch, not two.
    /// `showsDraw` false (nothing shared, R92) takes Draw's cell out, so the capsule and the panel are one cell narrower.
    static func cells(videoButtons: Bool, showsDraw: Bool = true) -> [CGFloat] {
        var out: [CGFloat] = [grip, icon]
        if videoButtons { out += [meeting, icon] }
        out += [divider, icon, camera, divider, recCell, divider, present]
        if showsDraw { out.append(draw) }
        out += [icon, divider, icon, people, divider, end]
        return out
    }

    static func width(videoButtons: Bool, showsDraw: Bool = true) -> CGFloat {
        let cells = cells(videoButtons: videoButtons, showsDraw: showsDraw)
        return leadingPad + trailingPad + cells.reduce(0, +) + spacing * CGFloat(cells.count - 1)
    }

    // MARK: The record-only bar (RecordingChrome.swift)

    /// Grip-less: [dot REC 1:29] [pause] | [Share] [Draw] [Notes] | [Stop].
    static let recordOnlyPill: CGFloat = 116
    static let notes: CGFloat = 74
    static let recordOnlyStop: CGFloat = 56
    /// Stage's pill only: the button that brings the console back (stage-mode S10.7).
    static let console: CGFloat = 84
    /// Plain Record's "Me" cell (the self view's show/hide, RecordSelfViewRules).
    static let me: CGFloat = 58
    static var recordOnlyWidth: CGFloat { recordOnlyWidth(showsDraw: true) }

    /// R92: one cell narrower without Draw. Armed (the stop question) keeps the full width, which the strip needs.
    /// Armed also keeps the Me cell's room; the default carries it, so `recordOnlyWidth` is the widest plain Record bar.
    static func recordOnlyWidth(showsDraw: Bool, armed: Bool = false, showsConsole: Bool = false, showsMe: Bool = true) -> CGFloat {
        var cells: [CGFloat] = [recordOnlyPill, pause, divider, present]
        if showsDraw || armed { cells.append(draw) }
        if showsConsole { cells.append(console) }
        if showsMe || (armed && !showsConsole) { cells.append(me) }
        cells += [notes, divider, recordOnlyStop]
        return 8 + 8 + cells.reduce(0, +) + spacing * CGFloat(cells.count - 1)
    }
}

//
//  StageConsoleRules.swift
//  Greenroom
//
//  The Stage console's decisions with no AppKit (docs/specs/stage-mode.md S10): which surface a Stage take shows (the
//  console page of the main window, or the small pill while another page is up), the page's sizes, the program's
//  16:9 frame, and what each row in the sidebar says. Foundation and CoreGraphics only, so the test target compiles this
//  file as it is.
//
import CoreGraphics
import Foundation

enum StageConsoleRules {

    // MARK: Which surface

    enum Surface: Equatable {
        /// Nothing floats for the session (no session, a Record session between takes, or a Stage session whose console
        /// page is open: the page is the surface).
        case none
        /// The small floating pill: Record mode while a take rolls, and Stage while a take rolls and the console page is
        /// not the page showing (the person went Back to Home).
        case pill
    }

    /// S10.7 and S14.3: a Stage session's surface is the console PAGE of the main window; only when another page is up
    /// while a take rolls does the pill stand in. Record mode keeps its pill while a take rolls.
    /// `recordOnly` is "a Record-style session is up".
    static func surface(recording: Bool, recordOnly: Bool, session: SessionMode, onConsolePage: Bool) -> Surface {
        guard recordOnly else { return .none }
        guard session == .stage else { return recording ? .pill : .none }
        return (!onConsolePage && recording) ? .pill : .none
    }

    /// The pill carries a Console button in Stage only.
    static func pillOffersConsole(session: SessionMode) -> Bool { session == .stage }

    // MARK: The page

    /// The recording's shape: the program is drawn at exactly this, never stretched (the spare room is plain background).
    static let programAspect: CGFloat = 16.0 / 9.0

    /// The system sidebar's width (Presenter, Cameras, Sound, On the screen).
    static let sidebarWidth: ClosedRange<CGFloat> = 280...340
    static let sidebarIdeal: CGFloat = 300

    /// The bottom bar's height (S10.9): one row of large controls.
    static let bottomBarHeight: CGFloat = 56

    /// The right column (Questions over Notes): about 340, narrower in a small window.
    static func rightColumnWidth(for width: CGFloat) -> CGFloat {
        min(max((width * 0.24).rounded(), 300), 360)
    }

    /// The largest `programAspect` rectangle inside `available`, centred. Nothing stretches: what is left over is margin.
    static func programFrame(in available: CGSize) -> CGRect {
        guard available.width > 0, available.height > 0 else { return .zero }
        var w = available.width, h = w / programAspect
        if h > available.height { h = available.height; w = h * programAspect }
        return CGRect(x: ((available.width - w) / 2).rounded(), y: ((available.height - h) / 2).rounded(),
                      width: w.rounded(), height: h.rounded())
    }

    // MARK: The sidebar's top

    /// Where the traffic lights end, measured from the window's top (they are 14pt tall and sit about 20pt down; 55 as
    /// measured in the real window, 2026-12-16).
    static let trafficLightsBottom: CGFloat = 55
    /// The gap under the traffic lights (windowed) and the plain margin (full screen, where there are none).
    static let sidebarTopGap: CGFloat = 12
    static let sidebarMargin: CGFloat = 14

    /// The sidebar's own top padding. The window already pushes a scroll view's content down by the title bar's safe area
    /// (`safeTop`); the old fixed 52 was ADDED to that, which left a ~115pt gap. This is the one source: windowed, only
    /// what is still missing to clear the traffic lights by `sidebarTopGap`; full screen, a normal margin.
    static func sidebarTopInset(safeTop: CGFloat, fullScreen: Bool) -> CGFloat {
        if fullScreen { return sidebarMargin }
        return max(0, trafficLightsBottom + sidebarTopGap - safeTop)
    }

    /// The toolbar's second line: "Stage session · questions open".
    static func subtitle(sessionName: String, questionsOpen: Bool) -> String {
        let state = "Stage session \u{00B7} " + (questionsOpen ? "questions open" : "questions not open yet")
        let name = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? state : "\(name) \u{00B7} \(state)"
    }

    /// The camera row's second line.
    static func cameraDetail(on: Bool) -> String { on ? "In the picture" : "Off" }

    // MARK: The top bar

    enum Tone: Equatable { case live, quiet }

    struct Presenter: Equatable {
        var text: String
        var tone: Tone
    }

    /// S5 in the top bar: who is connected, in short words.
    static func presenter(_ phase: PresentationRules.Phase) -> Presenter {
        switch phase {
        case .waiting: return Presenter(text: "Waiting for the presenter", tone: .quiet)
        case .slides: return Presenter(text: "Presenter connected", tone: .live)
        case .streaming: return Presenter(text: "Presenter streaming", tone: .live)
        case .stopped: return Presenter(text: "Presenter stopped", tone: .quiet)
        case .disconnected: return Presenter(text: "Presenter disconnected", tone: .quiet)
        case .connected: return Presenter(text: PresentationRules.statusText(.connected), tone: .live)
        case .reconnecting: return Presenter(text: PresentationRules.statusText(.reconnecting), tone: .quiet)
        }
    }

    // MARK: The presenter's picture quality

    /// The Presenter card while video flows: "1920×1080 · 30 fps · 4.2 Mbps", and an amber note when it may look soft.
    struct VideoQuality: Equatable {
        var subtitle: String
        var warning: String?
        /// The numbers behind the subtitle, for the card's facts row (`PresenterCardRules`).
        var width = 0, height = 0
        var fps = 0.0
        var kbps = 0.0
        var path: PresenterVideoPath?
    }

    /// `path` adds "· steady" (H.264 over the data link) or "· adaptive" (the media track) so the owner can see which is live.
    /// `small`: the page says the window it captures is small (owner, 2026-12-15); the amber note then says so, in the page's words.
    static func videoQuality(width: Int, height: Int, fps: Double, kbps: Double, limit: String?, path: PresenterVideoPath? = nil, small: Bool = false, surface: String? = nil) -> VideoQuality {
        var subtitle = "\(width)\u{00D7}\(height) \u{00B7} \(Int(fps.rounded())) fps \u{00B7} \(PresenterVideoStatsRules.rate(kbps: kbps))"
        if let path { subtitle += " \u{00B7} \(path.word)" }
        let warning: String?
        switch small ? "small" : limit {
        case "small": warning = smallWarning(surface: surface)
        case "bandwidth": warning = "Their internet is limiting the picture. Ask them to try a stronger connection."
        case "cpu": warning = "Their computer is limiting the picture. Ask them to close other apps."
        default: warning = (fps < 10 || height < 720) ? "The picture may look soft. Ask them to share a bigger window or the whole screen." : nil
        }
        return VideoQuality(subtitle: subtitle, warning: warning, width: width, height: height, fps: fps, kbps: kbps, path: path)
    }

    /// Same sentence as the presenter page's (`Rules.SMALL_CAPTURE_LINE`).
    static let smallCaptureLine = "Your shared window is small, so the room sees it small. Make it bigger, or share the tab or whole screen."
    /// A WHOLE screen that arrives small is not a small window (owner, 2026-12-16): the browser gave too little.
    static let smallScreenLine = "The picture is arriving small. Ask the presenter to share again."
    /// The page's `displaySurface` ("monitor" is a whole screen): which of the two sentences is true.
    static func smallWarning(surface: String?) -> String { surface == "monitor" ? smallScreenLine : smallCaptureLine }

    /// S16: the Presenter card's second line while a sharp still is on the screen: the picture's own line plus "sharp still".
    static func presenterSubtitle(quality: VideoQuality?, fallback: String, sharp: Bool) -> String {
        StillRules.lineWithSharp(quality?.subtitle ?? fallback, sharp: sharp)
    }

    static func recordingWord(paused: Bool) -> String { paused ? "Paused" : "REC" }

    // MARK: Sources

    struct PresentationTile: Equatable {
        /// "Slide 3 of 12", "Waiting for the presenter", ...
        var detail: String
        /// Previous / next exist only for a PDF deck (slides the Mac draws).
        var stepping: Bool
        var canPrevious: Bool
        var canNext: Bool
        /// The Presentation fills the recording's screen slot right now.
        var isSource: Bool
        var tone: Tone
    }

    static func presentationTile(_ phase: PresentationRules.Phase, isSource: Bool) -> PresentationTile {
        let tone = presenter(phase).tone
        switch phase {
        case .slides(let current, let count):
            return PresentationTile(detail: PresentationRules.statusText(phase), stepping: count > 1,
                                    canPrevious: current > 1, canNext: current < count, isSource: isSource, tone: tone)
        default:
            return PresentationTile(detail: PresentationRules.statusText(phase), stepping: false,
                                    canPrevious: false, canNext: false, isSource: isSource, tone: tone)
        }
    }

    /// The 0-based slide the previous / next button goes to; nil when it would leave the deck.
    static func slideTarget(_ phase: PresentationRules.Phase, delta: Int) -> Int? {
        guard case .slides(let current, let count) = phase else { return nil }
        let target = current - 1 + delta
        return (0..<count).contains(target) ? target : nil
    }

    struct CameraTile: Equatable, Identifiable {
        var id: String
        var name: String
        var symbol: String
        var on: Bool
        /// The second line (`RecordCameraRules.detail`).
        var detail: String = ""
        /// Why this switch cannot be turned on now (two cameras are on already); nil: it can.
        var unavailableReason: String?
    }

    /// One tile per camera that can be listed, lit when it is in the recording.
    static func cameraTiles(sources: [CameraSource], selected: [String]) -> [CameraTile] {
        sources.map { s in
            let on = selected.contains(s.id)
            return CameraTile(id: s.id, name: s.name, symbol: s.kind.symbol, on: on, detail: RecordCameraRules.detail(source: s, on: on),
                              unavailableReason: !on && selected.count >= RecordCameraRules.maxCameras ? RecordCameraRules.twoCamerasReason : nil)
        }
    }

    // MARK: Sound

    struct SoundRow: Equatable, Identifiable {
        enum Kind: Equatable { case microphone, macSound, phoneMic }
        var kind: Kind
        /// The Wi-Fi phone's voice name ("<phone> mic"), for `.phoneMic`.
        var name: String?
        var id: String {
            switch kind { case .microphone: return "microphone"; case .macSound: return "macSound"; case .phoneMic: return "phoneMic" }
        }
        var title: String {
            switch kind { case .microphone: return "Microphone"; case .macSound: return "Mac sound"; case .phoneMic: return name ?? "Phone mic" }
        }
        /// The small note under a row's meter (the phone's microphone is saved apart from the recording's sound).
        var note: String? { kind == .phoneMic ? PhoneMicRules.note : nil }
        init(kind: Kind, name: String? = nil) { self.kind = kind; self.name = name }
    }

    /// A meter for every sound the take records: always the microphone, the Mac's sound when the take records it, and the
    /// Wi-Fi phone's microphone (R122) while a phone is connected and sending one (`phoneMic` is its voice name).
    static func soundRows(recordsMacSound: Bool, phoneMic: String? = nil) -> [SoundRow] {
        [SoundRow(kind: .microphone)] + (recordsMacSound ? [SoundRow(kind: .macSound)] : [])
            + (phoneMic.map { [SoundRow(kind: .phoneMic, name: $0)] } ?? [])
    }

    /// A meter that jumps up and falls back slowly, like the meeting's (`MicLevelMonitor`): fast attack, slow release.
    static func smoothed(previous: Double, target: Double) -> Double {
        let next = previous + (target - previous) * (target > previous ? 0.6 : 0.2)
        return max(0, min(1, next < 0.005 ? 0 : next))
    }

    // MARK: Projector button

    struct ProjectorButton: Equatable {
        /// The full words: "Projector: off", "Projector: on · DELL U2720Q", "Projector: no second screen".
        var title: String
        /// The same without the display's name, for a narrow bar.
        var compactTitle: String
        /// Lit while the Projector window is open.
        var lit: Bool
        var enabled: Bool
        /// The help text; when disabled it says why.
        var help: String
        /// Why the button is faded, in one plain sentence (the same condition as `enabled`); nil when it can be pressed.
        var reason: String? = nil
    }

    static let connectScreenReason = "Connect a second screen first."
    static let extendScreenReason = "Set the room display to extended (not mirrored) first."
    static let firstSlideReason = "This is the first slide."
    static let lastSlideReason = "This is the last slide."
    static let noNoteReason = "Type a note first."
    static func noteReason(draft: String) -> String? {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? noNoteReason : nil
    }

    /// S10.8, S10.9: the button that pops the Projector out onto the extended display, and what it says about itself. Open:
    /// always allowed (it closes). Closed: needs a second display that is not mirrored; otherwise the reason is
    /// `RoomDisplayNote`'s own words. `displayName` is the display it is (or would be) on, when known.
    static func projectorButton(open: Bool, displays: Int, mirrored: Bool, displayName: String? = nil) -> ProjectorButton {
        let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if open {
            let full = name.map { "\(projectorTitle): on \u{00B7} \($0)" } ?? "\(projectorTitle): on"
            return ProjectorButton(title: full, compactTitle: "\(projectorTitle): on", lit: true, enabled: true, help: projectorCloseHelp)
        }
        if displays >= 2 && !mirrored {
            return ProjectorButton(title: "\(projectorTitle): off", compactTitle: "\(projectorTitle): off", lit: false, enabled: true,
                                   help: projectorOpenHelp)
        }
        let why = mirrored ? RoomDisplayNote.mirrored.text : RoomDisplayNote.connect.text
        let words = mirrored ? "\(projectorTitle): screen is mirrored" : "\(projectorTitle): no second screen"
        let short = mirrored ? "\(projectorTitle): mirrored" : "\(projectorTitle): no screen"
        return ProjectorButton(title: words, compactTitle: short, lit: false, enabled: false, help: why + ". " + RoomDisplayNote.hint,
                             reason: mirrored ? extendScreenReason : connectScreenReason)
    }

    static let projectorTitle = "Projector"
    static let projectorOpenHelp = "Shows just the screen, full frame, on the room display."
    static let projectorCloseHelp = "Closes the Projector window."

    // MARK: The bottom bar (S10.9)

    /// "04:07", "1:02:09": minutes padded to two, an hour only when there is one.
    static func elapsedClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// The Record group's words. Idle: the dot and "Record". Rolling: the dot, the time, Pause and Stop. Paused: the time
    /// reads as paused, and the first button is Resume.
    struct RecordGroup: Equatable {
        /// Idle: one "Record" button and no clock.
        var showsClock: Bool
        var recordTitle: String
        /// The clock's words: "04:07", or "Paused 04:07".
        var clock: String
        var pauseTitle: String
        var pauseSymbol: String
        var stopTitle: String
    }

    static func recordGroup(recording: Bool, paused: Bool, elapsed: TimeInterval?) -> RecordGroup {
        let time = elapsedClock(elapsed ?? 0)
        return RecordGroup(showsClock: recording, recordTitle: "Record",
                           clock: paused ? "Paused \(time)" : time,
                           pauseTitle: paused ? "Resume" : "Pause", pauseSymbol: paused ? "play.fill" : "pause.fill",
                           stopTitle: "Stop")
    }

    // MARK: Words

    static let consoleTitle = "Stage console"
    static let presenterTitle = "Presenter"
    /// S10.17 (C4): a presenter is connected in any phase (even before it shares), so the card offers Remove.
    static func presenterConnected(_ phase: PresentationRules.Phase, link: StageHostLink.State) -> Bool {
        switch phase {
        case .slides, .streaming, .stopped, .connected, .reconnecting: return true
        case .waiting, .disconnected: return link == .connected
        }
    }
    static let removePresenterTitle = "Remove"
    static let removePresenterAsk = "Remove the presenter?"
    static let removePresenterHelp = "Disconnect the presenter. They have to ask to join again, and you have to allow them."
    static let camerasTitle = "Cameras"
    static let soundTitle = "Sound"
    static let addCameraTitle = "+ Add camera"
    static let changeMicTitle = "Change mic"
    static let markMomentTitle = "Add marker"
    static func markMomentHelp(recording: Bool) -> String {
        recording ? "Drops a marker at this moment in the recording, so you can find it later in the editor."
                  : NotesRules.startRecordingReason
    }
    static let stopPresenterHelp = "Takes the presenter\u{2019}s slides off the screen."
    static let onTheScreenTitle = "On the screen"
    static let nothingShownText = "Nothing on the presenter\u{2019}s screen but the slides."
    static let joinCardTitle = "Join card"
    static let joinCardHelp = "Puts the QR code and the code on the presenter\u{2019}s screen and in the recording."
    static let clearHelp = "Takes the question off the screen."
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

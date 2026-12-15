//
//  StageConsoleRules.swift
//  Greenroom
//
//  The Stage console's decisions with no AppKit (docs/specs/stage-mode.md S10): which surface a Stage take shows
//  (the large console window, the small pill, or nothing), where the window opens and how big, how the layout changes
//  between its smallest and a large size, and what each tile in the Sources and Sound strips says. Foundation and
//  CoreGraphics only, so the test target compiles this file as it is.
//
import CoreGraphics
import Foundation

enum StageConsoleRules {

    // MARK: Which surface

    enum Surface: Equatable {
        /// No take is rolling in a Record-style session: nothing on screen.
        case none
        /// The small floating pill (Record mode always; Stage once its console is closed).
        case pill
        /// The large console window (Stage only).
        case console
    }

    /// S10.7: a Stage take shows the console; Record mode keeps its pill. Closing the console during the take
    /// (`dismissed`) brings the pill back until the person presses Console on it.
    static func surface(recording: Bool, recordOnly: Bool, isStage: Bool, dismissed: Bool) -> Surface {
        guard recording, recordOnly else { return .none }
        guard isStage else { return .pill }
        return dismissed ? .pill : .console
    }

    /// The pill carries a Console button in Stage only.
    static func pillOffersConsole(isStage: Bool) -> Bool { isStage }

    /// "Closed by the person" belongs to one take: a take that has ended (or not started) forgets it, so the next
    /// take opens the console again.
    static func dismissedAfter(recording: Bool, dismissed: Bool) -> Bool { recording && dismissed }

    // MARK: The window

    static let defaultSize = CGSize(width: 1280, height: 800)
    static let minSize = CGSize(width: 1000, height: 640)

    /// The room kept around a default-placed window inside its display.
    private static let margin: CGFloat = 40
    /// At least this much of a remembered window must still be on a display for it to be used.
    private static let reachable: CGFloat = 160

    /// Where the console opens. `main` is the Mac's main display's visible area (the one with the menu bar: the
    /// presenter's screen is elsewhere, and the recorded display may not be this one). A remembered frame wins when it
    /// is big enough and still reachable on some display; otherwise the window is centred on `main`, 1280x800 or as
    /// big as `main` allows (never under the minimum unless the display itself is smaller).
    static func frame(saved: CGRect?, main: CGRect, displays: [CGRect]) -> CGRect {
        if let saved, saved.width >= minSize.width, saved.height >= minSize.height,
           let home = displays.first(where: { overlap($0, saved) >= reachable }) {
            return fit(saved, in: home)
        }
        let size = CGSize(width: min(defaultSize.width, max(main.width - 2 * margin, min(minSize.width, main.width))),
                          height: min(defaultSize.height, max(main.height - 2 * margin, min(minSize.height, main.height))))
        return CGRect(x: (main.midX - size.width / 2).rounded(), y: (main.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// The smaller side of the overlap of two rects (0 when apart).
    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : min(i.width, i.height)
    }

    /// `frame` moved (and, if need be, shrunk) to sit inside `area`.
    private static func fit(_ frame: CGRect, in area: CGRect) -> CGRect {
        let w = min(frame.width, area.width), h = min(frame.height, area.height)
        let x = min(max(frame.minX, area.minX), area.maxX - w)
        let y = min(max(frame.minY, area.minY), area.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // MARK: Responsive layout

    /// Below this width the console is `compact`: a narrower side column and tighter strips.
    static let roomyWidth: CGFloat = 1180

    enum Density: Equatable { case compact, roomy }

    static func density(width: CGFloat) -> Density { width >= roomyWidth ? .roomy : .compact }

    /// The right column ("On the screen", "Questions"): about 30% of the width, between 300 and 400.
    static func sideColumnWidth(for width: CGFloat) -> CGFloat {
        min(max((width * 0.30).rounded(), 300), 400)
    }

    /// The bottom strip's height: Sources and Sound stay one row tall, a little taller when there is room.
    static func stripHeight(for height: CGFloat) -> CGFloat { height >= 760 ? 150 : 128 }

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
        case .presenterLeft: return Presenter(text: "Presenter left", tone: .quiet)
        }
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
    }

    /// One tile per camera that can be listed, lit when it is in the recording.
    static func cameraTiles(sources: [(id: String, name: String, symbol: String)], selected: [String]) -> [CameraTile] {
        sources.map { CameraTile(id: $0.id, name: $0.name, symbol: $0.symbol, on: selected.contains($0.id)) }
    }

    enum ScreenSlot: Equatable {
        /// The Mac's own screen (or a window of it) fills the screen slot.
        case macScreen
        /// The presentation fills it: the Mac's screen is not captured.
        case presentation
        case nothing
    }

    static func screenSlot(presentationIsSource: Bool, sharesNothing: Bool) -> ScreenSlot {
        if presentationIsSource { return .presentation }
        return sharesNothing ? .nothing : .macScreen
    }

    static func macScreenDetail(_ slot: ScreenSlot) -> String {
        switch slot {
        case .macScreen: return "In the recording"
        case .presentation: return "Not captured"
        case .nothing: return "Off"
        }
    }

    // MARK: Sound

    struct SoundRow: Equatable, Identifiable {
        enum Kind: Equatable { case microphone, macSound }
        var kind: Kind
        var id: String { kind == .microphone ? "microphone" : "macSound" }
        var title: String { kind == .microphone ? "Microphone" : "Mac sound" }
    }

    /// A meter for every sound the take records: always the microphone, the Mac's sound when the take records it.
    static func soundRows(recordsMacSound: Bool) -> [SoundRow] {
        [SoundRow(kind: .microphone)] + (recordsMacSound ? [SoundRow(kind: .macSound)] : [])
    }

    /// A meter that jumps up and falls back slowly, like the meeting's (`MicLevelMonitor`): fast attack, slow release.
    static func smoothed(previous: Double, target: Double) -> Double {
        let next = previous + (target - previous) * (target > previous ? 0.6 : 0.2)
        return max(0, min(1, next < 0.005 ? 0 : next))
    }

    // MARK: Words

    static let consoleTitle = "Stage console"
    static let onTheScreenTitle = "On the screen"
    static let nothingShownText = "Nothing on the presenter\u{2019}s screen but the slides."
    static let joinCardTitle = "Join card"
    static let joinCardHelp = "Puts the QR code and the code on the presenter\u{2019}s screen and in the recording."
    static let clearHelp = "Takes the question off the screen."
}

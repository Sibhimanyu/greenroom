//
//  RoomConfirmRules.swift
//  Greenroom Rooms
//
//  End and Stop recording confirm where they were pressed (day 31): the whole row becomes the question, its red
//  button under the pointer, the red draining for a few seconds and then nothing has happened. These are the rules;
//  `Bar/RoomConfirmBar.swift` draws them. The two-step is the old app's `EndConfirm` (App/LiveExitRules.swift).
//  Foundation only.
//

import Foundation

enum RoomConfirmKind: Equatable { case endRoom, stopRecording }

/// One question while it is up: what it asks, when it went up, and how long it waits.
struct RoomConfirm: Equatable {
    var kind: RoomConfirmKind
    var since: Date
    var wait: TimeInterval = RoomConfirmRules.wait
    /// Asked by Back in the header: that row is the question, not the toolbar.
    var fromBack = false

    /// 1 just asked, 0 when the wait has run out.
    func remaining(now: Date) -> Double { RoomConfirmRules.remaining(since: since, wait: wait, now: now) }
    /// A double click is not an answer.
    func takes(now: Date) -> Bool { now.timeIntervalSince(since) >= RoomConfirmRules.doubleClick - 0.001 }
}

/// The words on the row.
struct RoomConfirmWords: Equatable {
    var title: String
    /// What happens, longest first; the row takes the first that fits and none when none does.
    var details: [String]
    var keep: String
    var confirm: String

    /// What VoiceOver says when the row turns into the question.
    var spoken: String { ([title] + details.prefix(1)).joined(separator: " ") }
}

/// Where the two answers go along a row: the red one over what was pressed, the words on the side with room.
struct RoomConfirmLayout: Equatable {
    var confirmFrom: Double
    var confirmTo: Double
    /// The words and the quiet button stand left of the red one.
    var wordsBefore: Bool
}

enum RoomConfirmRules {
    static let wait: TimeInterval = EndConfirm.timeout
    /// With VoiceOver on there is time to hear it.
    static let voiceOverWait: TimeInterval = 20
    static let doubleClick: TimeInterval = 0.4
    /// The red button is never narrower.
    static let confirmWidth = 88.0

    static func wait(voiceOver: Bool) -> TimeInterval { voiceOver ? voiceOverWait : wait }

    static func remaining(since: Date, wait: TimeInterval, now: Date) -> Double {
        min(1, max(0, 1 - now.timeIntervalSince(since) / max(wait, 0.1)))
    }

    /// What the red covers. With Reduce Motion it steps once a second.
    static func drained(since: Date, wait: TimeInterval, now: Date, reduceMotion: Bool) -> Double {
        guard reduceMotion else { return remaining(since: since, wait: wait, now: now) }
        return remaining(since: since, wait: wait, now: since.addingTimeInterval(now.timeIntervalSince(since).rounded(.down)))
    }

    /// `pressed`: the button that was pressed, along the row; nil where there is none, and the red one stands last.
    static func layout(width: Double, pressed: ClosedRange<Double>?, inset: Double = 6) -> RoomConfirmLayout {
        let most = max(0, width - inset * 2)
        let size = min(most, max(confirmWidth, pressed.map { $0.upperBound - $0.lowerBound } ?? 0))
        let middle = pressed.map { ($0.lowerBound + $0.upperBound) / 2 } ?? width
        let from = min(max(inset, middle - size / 2), max(inset, width - inset - size))
        // Widened or moved, it still covers what was pressed.
        let low = min(from, pressed.map { max(0, $0.lowerBound) } ?? from)
        let high = max(from + size, pressed.map { min(width, $0.upperBound) } ?? from + size)
        return RoomConfirmLayout(confirmFrom: low, confirmTo: high, wordsBefore: low >= width - high)
    }

    // MARK: The words

    static let endTitle = RoomSessionRules.endTitle
    static let keepGoing = "Keep going"
    static let end = RoomSessionRules.CloseChoice.end.rawValue
    static let stop = "Stop"

    /// What ending does, shortest that is still true. `people`: who is here by name; `others`: somebody whose name
    /// is not known.
    static func endWords(people: [String], others: Bool, meeting: Bool, recording: Bool, unsaved: Bool) -> RoomConfirmWords {
        var parts: [String] = []
        if unsaved { parts.append(RoomAskFirst.unsavedLost) }
        if !people.isEmpty { parts.append("\(RoomRecordingRules.names(people)) will be disconnected.") }
        else if others { parts.append("Participants are disconnected.") }
        else if meeting { parts.append("The room\u{2019}s link stops working.") }
        if recording { parts.append("The recording is saved first.") }
        return RoomConfirmWords(title: endTitle, details: shorter(parts), keep: keepGoing, confirm: end)
    }

    static func stopWords(seconds: Int) -> RoomConfirmWords {
        let time = "\(RoomsClock.mmss(seconds)) so far."
        return RoomConfirmWords(title: RoomSheet.stopTitle, details: shorter([time, "It is saved."]),
                                keep: RoomSheet.keepRecording, confirm: stop)
    }

    /// All of it, then less from the end.
    private static func shorter(_ parts: [String]) -> [String] {
        stride(from: parts.count, to: 0, by: -1).map { parts.prefix($0).joined(separator: " ") }
    }

    static func kind(_ sheet: RoomSheet?) -> RoomConfirmKind? {
        switch sheet {
        case .close, .closeInRoom: return .endRoom
        case .stopRecording: return .stopRecording
        case .endCall, nil: return nil
        }
    }

    /// Back asks only when there is something to lose: once there is nothing, its question goes.
    static func stillAsks(fromBack: Bool, recording: Bool, people: Bool, meeting: Bool, unsaved: Bool) -> Bool {
        !fromBack || recording || people || meeting || unsaved
    }

    // MARK: The keys

    /// The same shortcut again is the answer: End\u{2019}s for End, Record\u{2019}s for Stop. Nothing else is.
    static func answers(_ key: RoomKey, _ confirm: RoomConfirm?, now: Date) -> Bool {
        guard let confirm, confirm.takes(now: now) else { return false }
        return isItsKey(key, confirm)
    }

    static func isItsKey(_ key: RoomKey, _ confirm: RoomConfirm?) -> Bool {
        switch confirm?.kind {
        case .endRoom: return key == .end
        case .stopRecording: return key == .record
        case nil: return false
        }
    }
}

extension RoomModel {
    /// The words of the question `kind` in this room, as it is now.
    func confirmWords(_ kind: RoomConfirmKind) -> RoomConfirmWords {
        switch kind {
        case .endRoom:
            return RoomConfirmRules.endWords(people: disconnectsNames, others: disconnectsRemote, meeting: meetingOpen,
                                             recording: isRecording, unsaved: unsaved)
        case .stopRecording:
            return RoomConfirmRules.stopWords(seconds: recording?.seconds ?? 0)
        }
    }

    /// The question this row draws: the toolbar\u{2019}s, or with `back` the header\u{2019}s.
    func confirmUp(back: Bool) -> RoomConfirm? {
        guard let confirm, confirm.fromBack == back, RoomConfirmRules.kind(sheet) == confirm.kind else { return nil }
        return confirm
    }
}

/// The one clock for the question: every surface that draws it reads the same time, and it runs out here even when
/// no surface does. Running out only ever keeps going.
@MainActor
final class RoomConfirmKeeper {
    private(set) var confirm: RoomConfirm?
    private var cancel: (() -> Void)?
    private let now: () -> Date
    private let voiceOver: () -> Bool
    private let later: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
    /// The wait ran out: put the row back. Nothing is ended.
    var keepGoing: () -> Void = {}

    init(now: @escaping () -> Date = Date.init, voiceOver: @escaping () -> Bool = { false },
         later: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { seconds, action in
             let task = Task { @MainActor in
                 try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                 if !Task.isCancelled { action() }
             }
             return { task.cancel() }
         }) {
        self.now = now
        self.voiceOver = voiceOver
        self.later = later
    }

    convenience init(keptGoing: @escaping () -> Void) {
        self.init()
        keepGoing = keptGoing
    }

    /// The question on the screen now, if any. The same one keeps its time; its words may change under it.
    func follow(_ kind: RoomConfirmKind?, fromBack: Bool = false) -> RoomConfirm? {
        guard let kind else {
            drop()
            return nil
        }
        if let confirm, confirm.kind == kind, confirm.fromBack == fromBack { return confirm }
        drop()
        let asked = RoomConfirm(kind: kind, since: now(), wait: RoomConfirmRules.wait(voiceOver: voiceOver()),
                                fromBack: fromBack)
        confirm = asked
        cancel = later(asked.wait) { [weak self] in
            guard let self, self.confirm == asked else { return }
            self.drop()
            self.keepGoing()
        }
        return asked
    }

    private func drop() {
        cancel?()
        cancel = nil
        confirm = nil
    }
}

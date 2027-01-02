//
//  RoomModelToolbar.swift
//  Greenroom Rooms
//
//  The take’s pill on the other pages, and the toolbar: what it offers, folds and says.
//
import Foundation

/// The one pill for the take on the pages that don't show the room.
struct RoomTakePill: Equatable {
    enum Mark { case rolling, paused, trouble }
    var mark: Mark
    /// "Recording 0:12 \u{00B7} Disk space for 12 more minutes".
    var words: String
    /// The same words over two lines, for a narrow title bar; nil when there is only one part.
    var twoLines: String?
    /// The fewest words that still say what happened, for where even those don't fit; nil when there are no fewer.
    var short: String?
}

extension RoomModel {
    var takePill: RoomTakePill? {
        let time = recording.map { "\($0.paused ? "Paused" : "Recording") \(RoomsClock.mmss($0.seconds))" }
        // Its first sentence: the rest is in the room.
        let trouble = recordingProblem.map { problem in
            let first = problem.text.components(separatedBy: ". ")[0]
            return first.hasSuffix(".") ? String(first.dropLast()) : first
        }
        let parts = [countdown.map { "Recording starts in \($0)" } ?? time, trouble].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        let mark: RoomTakePill.Mark = recording.map { $0.paused ? .paused : .rolling } ?? (countdown == nil ? .trouble : .rolling)
        return RoomTakePill(mark: mark, words: parts.joined(separator: " \u{00B7} "),
                            twoLines: parts.count > 1 ? parts.joined(separator: "\n") : nil,
                            short: parts.count == 1 ? trouble.flatMap { words in
                                words.firstIndex(of: ":").map { String(words[..<$0]) }
                            } : nil)
    }
}

// MARK: - The toolbar (day 10)

/// The pill's buttons for the side panel.
enum RoomPillButton: String, Equatable, CaseIterable { case people, chat, questions, feedback }

/// How the pill gives way in a narrow window: closer together first, then Questions into More, then People, then Feedback.
/// Chat stays, but for the narrowest with the warning mark (`level(_:mark:displays:)`). The view takes the first of `levels` that fits, so nothing flickers while resizing.
enum RoomPillRules {
    struct Level: Equatable {
        var compact = false
        var folded: [RoomPillButton] = []
        /// The smile is a row of More.
        var foldsReact = false
        /// The narrowest: smaller buttons, no line before the panels, and End is its icon.
        var endsAsIcon = false
        /// Displays is only its row of More.
        var foldsDisplays = false
        /// Faces, on the bar over other apps, is only its row of More.
        var foldsFaces = false
    }
    static let levels = [Level(), Level(compact: true), Level(compact: true, folded: [.questions]),
                         Level(compact: true, folded: [.questions, .people]),
                         Level(compact: true, folded: [.questions, .people, .feedback]),
                         Level(compact: true, folded: [.questions, .people, .feedback], foldsReact: true),
                         Level(compact: true, folded: [.questions, .people, .feedback], foldsReact: true,
                               endsAsIcon: true)]

    /// The bar over other apps, the first that fits its window: what More lists anyway goes first, then Questions,
    /// React, Feedback, People and last Chat. The mark is never among them.
    static let barLevels: [Level] = {
        var level = Level(compact: true)
        var all = [level]
        (level.foldsDisplays, level.foldsFaces) = (true, true)
        all.append(level)
        level.folded = [.questions]
        all.append(level)
        level.foldsReact = true
        all.append(level)
        for button in [RoomPillButton.feedback, .people, .chat] {
            level.folded.append(button)
            all.append(level)
        }
        return all
    }()

    /// The mark takes another button\u{2019}s place on the narrowest toolbar, so the pill is no wider with it: Displays,
    /// where it has a button (More lists it anyway), else Chat.
    static func level(_ level: Level, mark: Bool, displays: Bool) -> Level {
        guard mark && level.endsAsIcon else { return level }
        var level = level
        if displays { level.foldsDisplays = true } else { level.folded.append(.chat) }
        return level
    }

    static let button = 48.0, arrow = 28.0, divider = 5.0, tightButton = 44.0
    /// End: its word, its icon where the word has no room, and the space kept before it.
    static let endWord = 48.0, endIcon = 32.0, endGap = 6.0
    static func spacing(compact: Bool) -> Double { compact ? 2 : 4 }
    static func padding(compact: Bool) -> Double { compact ? 6 : 8 }
    static func recordPadding(compact: Bool) -> Double { compact ? 14 : 24 }
    /// Record's own words, with its dot when not compact; it is 6 further from the camera then.
    static func recordWidth(compact: Bool, words: Double) -> Double {
        words + 2 * recordPadding(compact: compact) + (compact ? 0 : 22 + 6)
    }

    /// How wide the room's pill is. `words` is the width of Record's words; `draw` while you share.
    static func width(_ level: Level, words: Double, draw: Bool, feedback: Bool = false, react: Bool = false,
                      warning: Bool = false, displays: Bool = false) -> Double {
        let level = Self.level(level, mark: warning, displays: displays)
        let extra: Double = (warning ? 1 : 0) + (displays && !level.foldsDisplays ? 1 : 0)
        // Feedback is a button only once there is something of it.
        let there = RoomPillButton.allCases.filter { feedback || $0 != .feedback }
        let panel = Double(there.filter { !level.folded.contains($0) }.count)
        // Mic, camera and share have an arrow each; Record has one too. End is last, always.
        let side = level.endsAsIcon ? tightButton : button
        let line = level.endsAsIcon ? 0 : divider
        let buttons = 3 * (side + arrow) + recordWidth(compact: level.compact, words: words) + arrow
            + (draw ? side : 0) + line + (panel + 1 + extra) * side + (react && !level.foldsReact ? side : 0)
            + endGap + (level.endsAsIcon ? endIcon : endWord)
        let items = 4 + (draw ? 1 : 0) + (line > 0 ? 1 : 0) + panel + 1 + (react && !level.foldsReact ? 1 : 0) + 1
            + extra
        return buttons + (items - 1) * spacing(compact: level.compact) + 2 * padding(compact: level.compact)
    }
}

// MARK: Only what has something behind it (UI-RULES 3)

extension RoomModel {
    /// People, Chat and Questions are on the toolbar only while there is something behind them, and while their
    /// panel is open beside the picture or in its own window.
    func offers(_ button: RoomPillButton) -> Bool {
        if isOpen(button) { return true }
        switch button {
        // Somebody else is in, or at the door. Your own phone is not somebody, unless its row is where its microphone is
        // turned on; the team is listed there too.
        case .people:
            return othersCount > 0 || team.contains { !$0.isYourDevice || $0.hasMic }
                || audienceCount > 0 || !knocks.isEmpty || !waiting.isEmpty || !invited.isEmpty
                || lingering.contains(.somebody)
        // Somebody to write to, or messages from this visit to read.
        case .chat: return hasSomebodyElse || hasHelperHere || hasPhoneToWriteTo || !chat.isEmpty
        case .questions: return room.questionsOn
        case .feedback: return !feedback.isEmpty
        }
    }

    /// The mark before More. `held` is nil with no pointer on the toolbar, else whether the mark was there when it
    /// came: like the other buttons it does not appear under the pointer. It goes at once, pressed or over.
    func offersWarningMark(held: Bool?) -> Bool { closedWarning != nil && held != false }

    func isOpen(_ button: RoomPillButton) -> Bool { isOut(button.tab.panel) || panelShows(button.tab) }

    /// Their order never changes.
    var toolbarButtons: [RoomPillButton] { RoomPillButton.allCases.filter(offers) }

    /// `held` is what was there when the pointer came over the toolbar or one of its menus opened: nothing comes or
    /// goes under it, except the button of a panel that has been opened meanwhile, and Questions: that is switched by
    /// a press in this very menu, and the press must be seen to have worked.
    /// The room's toolbar and the bar over other apps ask the same.
    func toolbarButtons(held: [RoomPillButton]?) -> [RoomPillButton] {
        guard let held else { return toolbarButtons }
        return RoomPillButton.allCases.filter { $0 == .questions ? offers($0) : held.contains($0) || isOpen($0) }
    }
}

extension RoomPillButton {
    var tab: RoomTab {
        switch self {
        case .people: return .people
        case .chat: return .chat
        case .questions: return .questions
        case .feedback: return .feedback
        }
    }
}

/// What More lists, in order.
enum RoomMoreRow: Equatable {
    /// `questionsPanel` opens the panel whose button the pill folded away; `questions` is the switch.
    case react, people, chat, questionsPanel, feedback, questions, joinCard, recordSeparately, displays, reactions, background, recordings,
         roomSettings, closeRoom
    /// While you share: the Faces window.
    case faces
    /// On the bar, where there is no chip: the card that says whether the call is on.
    case call
    /// Everyone in the meeting in a window of its own.
    case gallery
}

extension RoomModel {
    /// What the pill folded away, then the room's tools. The tools are here whether or not they do something yet:
    /// More is where they are found (UI-RULES 3).
    func moreRows(folded: [RoomPillButton] = [], foldsReact: Bool = false, onBar: Bool = false) -> [RoomMoreRow] {
        var rows: [RoomMoreRow] = []
        if foldsReact && offersReact { rows.append(.react) }
        if folded.contains(.people) && offers(.people) { rows.append(.people) }
        if folded.contains(.chat) && offers(.chat) { rows.append(.chat) }
        if folded.contains(.questions) && room.questionsOn { rows.append(.questionsPanel) }
        if folded.contains(.feedback) && offers(.feedback) { rows.append(.feedback) }
        if onBar && callStatus != nil { rows.append(.call) }
        if offersFaces { rows.append(.faces) }
        if offersGallery { rows.append(.gallery) }
        rows.append(.questions)
        if audience?.joinCard != nil { rows.append(.joinCard) }
        rows += [.recordSeparately, .displays, .reactions]
        // The camera is in use.
        if cameraOn { rows.append(.background) }
        if !noRecordings { rows.append(.recordings) }
        return rows + [.roomSettings, .closeRoom]
    }

    /// Faces is on the sharing toolbar and in More: you share, and someone else is in the call.
    var offersFaces: Bool { iAmSharing && !boardUp && people.contains(where: RoomFacesRules.isFace) }

    /// The Gallery: someone else is in the call, sharing or not; and while it is up, to close it.
    var offersGallery: Bool { galleryIsOut || RoomGalleryRules.offered(self) }

    /// How many are here beside you; your own phone is not a person.
    var othersCount: Int { counted.filter { !$0.isYou }.count }
    /// Lines by others that the panel has not shown; none while it is up.
    var unseenFeedback: Int {
        isOpen(.feedback) ? 0 : feedback.filter { !$0.mine && !seenFeedback.contains($0.id) }.count
    }
    /// Why nothing can be written now; nil while recording, paused or not.
    var feedbackNotice: (title: String, text: String?)? {
        if isRecording { return nil }
        if recordedThisVisit { return ("The recording has stopped.", nil) }
        return ("The recording hasn\u{2019}t started yet.", "Feedback you write is kept at its moment in the recording.")
    }
    /// Questions not yet on the picture.
    var questionsWaitingCount: Int { room.questionsOn ? questions.filter { !$0.isOnScreen }.count : 0 }
    /// The side panel is open on this tab: its button is filled, and a press closes it.
    func panelShows(_ wanted: RoomTab) -> Bool {
        switch card {
        case .people: return shownTab == wanted
        case .questions: return wanted == .questions
        default: return false
        }
    }
    /// The count at a button's corner; 0 draws none.
    func pillCount(_ button: RoomPillButton) -> Int {
        switch button {
        case .people: return othersCount
        case .chat: return chatPanel.unread
        case .questions: return questionsWaitingCount
        case .feedback: return unseenFeedback
        }
    }
    /// What VoiceOver says for a button of the pill.
    func pillSpoken(_ button: RoomPillButton, open: Bool) -> String {
        let count = pillCount(button)
        var words: [String]
        switch button {
        case .people:
            words = [RoomPanel.people.title, count == 0 ? "only you" : "\(RoomsWords.count(count, "other")) here"]
            if handsUp > 0 { words.append("\(RoomsWords.count(handsUp, "hand")) raised") }
            if hasSomeoneAtTheDoor { words.append("someone is waiting") }
        case .chat:
            words = ["Chat"]
            if count > 0 { words.append("\(count) unread") }
        case .questions:
            words = ["Questions"]
            if !room.questionsOn { words.append("off") }
            if count > 0 { words.append("\(count) waiting") }
        case .feedback:
            words = ["Feedback"]
            if count > 0 { words.append("\(count) new") }
        }
        if open { words.append("open") }
        return words.joined(separator: ", ")
    }
}

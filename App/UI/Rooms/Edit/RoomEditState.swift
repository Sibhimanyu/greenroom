//
//  RoomEditState.swift
//  Greenroom Rooms
//
//  What the editor page draws and the presses it can make. Times are seconds of the strip: the recording, then
//  what was joined, nothing left out. No engine here.
//

import Foundation

extension Notification.Name {
    /// The editor saved a copy (object: the file's name).
    static let roomEditCopySaved = Notification.Name("roomEditCopySaved")
}

struct RoomEditRow: Identifiable, Equatable {
    var id: UUID
    var title: String
    var detail: String
}

struct RoomEditQuestion: Equatable {
    var at: Double
    var name: String
    var text: String
}

/// A blur or a line of words on the picture, as it can be dragged.
struct RoomEditMark: Identifiable, Equatable {
    var id: UUID
    var isText: Bool
    var text: String
    var rect: RoomEditRect
}

/// A hidden area whose picture changed: all of it is covered from `at` until it is placed again.
struct RoomEditCovered: Equatable {
    var mark: UUID
    var at: Double
    var picture: String
}

enum RoomEditWordsState: Equatable {
    case ready, writing
    /// The Mac has to be asked before it writes them.
    case ask
    /// Why there are none.
    case none(String)
    /// Writing them down did not work: it can be tried again.
    case failed(String)
}

struct RoomEditTidy: Equatable {
    var found: [RoomEditRules.Found]
    var ticked: Set<RoomEditChange.Tidy>
    var after: Double
}

struct RoomEditPictureCard: Equatable {
    var line: String
    var cast: RoomEditCast
    var offered: [RoomPictureChoice]
    var chosen: RoomPictureChoice?
    var wholeRecording: Bool
    /// Why nothing can be chosen.
    var unavailable: String? = nil
}

struct RoomEditSendPart: Equatable {
    var seconds: Double
    var name: String
    var words: Bool
    var tall: Bool
    var wordsUnavailable: String? = nil
    var busy: String? = nil
}

enum RoomEditCard: Equatable {
    case words
    case tidy(RoomEditTidy)
    case picture(RoomEditPictureCard)
    case changes
    /// Words to put on the picture, being typed.
    case text(String)
}

/// All the words page draws. No playhead: it is not drawn there.
struct RoomEditWordsInput: Equatable {
    var words: [RoomEditWord]
    var removed: [ClosedRange<Double>]
    /// The picked words, by index.
    var picked: ClosedRange<Int>?
    var questions: [RoomEditQuestion]
    var wordsState: RoomEditWordsState
    var canSendPart: Bool
    var canPicture: Bool
    var canChange = true
}

/// A box on the picture that the keys move.
enum RoomEditBoxID: Equatable {
    case mark(UUID)
    case person(Int)
}

struct RoomEditReaction: Equatable {
    var emoji: String
    var count: Int
    var on: Bool
}

struct RoomEditState: Equatable {
    var name = ""
    var duration = 0.0
    var kept = 0.0
    var playhead = 0.0
    /// The playhead in the edited recording's time.
    var shown = 0.0
    var playing = false
    /// Loudness for the strip, 0 to 1.
    var bars: [Float] = []
    var removed: [ClosedRange<Double>] = []
    var startsAt = 0.0
    var endsAt = 0.0
    /// A handle is there only while it can be dragged back out: never at the edge of something removed another way.
    var startMoves = true
    var endMoves = true
    var picked: ClosedRange<Double>? = nil
    /// The words the pick covers, by index.
    var pickedWords: ClosedRange<Int>? = nil
    var words: [RoomEditWord] = []
    var wordsState = RoomEditWordsState.ready
    var questions: [RoomEditQuestion] = []
    var changes: [RoomEditRow] = []
    /// The "Reactions" switch; nil for a take that has none.
    var reactions: Bool? = nil
    /// The emoji the take really has, for "Choose which".
    var reactionChoices: [RoomEditReaction] = []
    var canUndo = false
    var card = RoomEditCard.words
    var marks: [RoomEditMark] = []
    /// The chosen picture at the playhead, so people in it can be dragged.
    var people: [RoomEditBox] = []
    var sendPart: RoomEditSendPart? = nil
    /// "Stop adding it?" is up.
    var asksStopAdding = false
    var canSendPart = false
    var canRedo = false
    /// The sound of every file has been read: Tidy up can look at all of it.
    var soundRead = false
    /// There is something for Tidy up to take out.
    var canTidy = true
    /// The take kept its cameras apart, so the picture can be chosen again.
    var canPicture = true
    /// A change can be saved: false while the recording or its edit can't be read, and nothing dead is offered.
    var canChange = true
    var chosenBox: RoomEditBoxID? = nil
    /// Why a link will not get this edit.
    var linkNote: String? = nil
    var covered: RoomEditCovered? = nil
    /// An edit of this recording can't be read: the way out is offered.
    var canStartAgain = false
    /// Someone has the link, and a change was made that they do not see yet.
    var earlierShown = false

    static let coveredLine = "The picture changed here, so all of it is hidden. Place the hidden area again."
    /// The rows of the Changes card that stand for the old editor's edit.
    static let oldRow = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID()
    static let hiddenRow = UUID(uuidString: "00000000-0000-0000-0000-000000000002") ?? UUID()
    static let hiddenStaysLine = "What the old editor hid in the chat stays hidden until you take it back on its own."
    static let startAgainTitle = "Start again from the recording"
    static let earlierLine = "People with the link still see the earlier version until you are done."

    var wordsInput: RoomEditWordsInput {
        RoomEditWordsInput(words: words, removed: removed, picked: pickedWords, questions: questions,
                           wordsState: wordsState, canSendPart: canSendPart, canPicture: canPicture,
                           canChange: canChange)
    }

    /// The boxes on the picture now, in the order the B key goes through them.
    var boxes: [RoomEditBoxID] { people.indices.map { .person($0) } + marks.map { .mark($0.id) } }
    /// Said under the strip in place of the usual line.
    var problem: String? = nil

    var changeCount: String { RoomsWords.count(changes.count, "change") }

    var hint: String {
        if let problem { return problem }
        if let linkNote { return linkNote }
        if chosenBox != nil { return "Arrows move the chosen box, Shift and arrows resize it. B chooses the next one." }
        if case .picture = card, !people.isEmpty { return "Drag a person in the picture to move or resize them." }
        if case .tidy = card { return "Press a row to hear those parts one after another." }
        if picked != nil { return "The same part is marked on the strip. Drag its edges to be exact, or press Delete to remove it." }
        if !marks.isEmpty && card == .words && playheadOnMark { return "Drag it on the picture to move it." }
        if words.isEmpty { return "Drag on the strip to pick a part. Hatched parts are removed; click them to bring them back." }
        return "Read it like a page. Pick words to change that part. Crossed-out words are removed; click them to bring them back."
    }
    var playheadOnMark = false
}

struct RoomEditActions {
    var done: () -> Void = {}
    /// The answer to "Stop adding it?".
    var stopAdding: (Bool) -> Void = { _ in }
    var undo: () -> Void = {}
    var redo: () -> Void = {}
    var toggleReactions: () -> Void = {}
    var toggleReaction: (String) -> Void = { _ in }
    /// I and O: the pick starts or ends at the playhead. With Shift, the recording does.
    var mark: (_ start: Bool, _ recording: Bool) -> Void = { _, _ in }
    var bringBackHere: () -> Void = {}
    var goToCovered: () -> Void = {}
    var uncover: () -> Void = {}
    var chooseBox: (RoomEditBoxID?) -> Void = { _ in }
    var nudge: (RoomEditNudge, _ resize: Bool) -> Void = { _, _ in }
    var showChanges: () -> Void = {}
    var closeCard: () -> Void = {}
    var takeBack: (UUID) -> Void = { _ in }
    var takeBackEverything: () -> Void = {}
    var startAgain: () -> Void = {}

    var play: () -> Void = {}
    var seek: (Double) -> Void = { _ in }
    var pick: (ClosedRange<Double>?) -> Void = { _ in }
    var pickWords: (Int, Int) -> Void = { _, _ in }
    var clickWord: (Int) -> Void = { _ in }
    var bringBack: (Double) -> Void = { _ in }
    var trim: (_ start: Double?, _ end: Double?) -> Void = { _, _ in }
    var writeWords: () -> Void = {}
    var openSpeechSettings: () -> Void = {}

    var remove: () -> Void = {}
    var faster: () -> Void = {}
    var openPicture: () -> Void = {}
    var openSendPart: () -> Void = {}

    var openTidy: () -> Void = {}
    var tickTidy: (RoomEditChange.Tidy) -> Void = { _ in }
    var hearTidy: (RoomEditChange.Tidy) -> Void = { _ in }
    var applyTidy: () -> Void = {}

    var choosePicture: (RoomPictureChoice) -> Void = { _ in }
    var toggleWholePicture: () -> Void = {}
    var movePerson: (Int, RoomEditBox) -> Void = { _, _ in }

    var hideSomething: () -> Void = {}
    var openText: () -> Void = {}
    var typeText: (String) -> Void = { _ in }
    var addText: () -> Void = {}
    var addMusic: () -> Void = {}
    var addRecording: () -> Void = {}
    var moveMark: (UUID, RoomEditRect) -> Void = { _, _ in }

    var sendName: (String) -> Void = { _ in }
    var toggleSendWords: () -> Void = {}
    var toggleSendTall: () -> Void = {}
    var sendLink: () -> Void = {}
    var sendFile: () -> Void = {}
    var cancelSend: () -> Void = {}
}

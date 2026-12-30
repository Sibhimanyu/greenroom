//
//  RoomAssistantAnswer.swift
//  Greenroom Rooms
//
//  The room as an assistant is told it, and what came of asking. Its answer is a `RoomBuildStep` a line, read as it is
//  written. Pure.
//

import Foundation

/// The layout as part names and places, and two switches. Nothing that names anything.
struct RoomAssistantRoom: Equatable {
    /// The recording, the audience screen and yours; a screen that is not there is not in it.
    var items: [RoomLiveScreen: [RoomSpokenPicture.Item]] = [:]
    var share: Bool? = nil
    var questions: Bool? = nil

    static let asked: [RoomLiveScreen] = [.audience, .recording] + RoomSpokenDisplays.slots

    init(items: [RoomLiveScreen: [RoomSpokenPicture.Item]] = [:], share: Bool? = nil, questions: Bool? = nil) {
        self.items = items.filter { Self.asked.contains($0.key) }
        self.share = share
        self.questions = questions
    }

    init(_ state: RoomSpokenDraft.State) {
        var picture = state.now.picture
        picture.seed(state.screens)
        var items: [RoomLiveScreen: [RoomSpokenPicture.Item]] = [:]
        for screen in Self.asked where state.screens[screen] != nil {
            guard screen.isDisplay else { items[screen] = picture.items[screen] ?? []; continue }
            // Yours are kept as they are drawn: each part and its side.
            items[screen] = (state.screens[screen] ?? []).compactMap { part in
                part.known.map { role in
                    let x = part.rect.x + part.rect.w / 2
                    return RoomSpokenPicture.Item(role: role, across: part.rect.w > 0.6 ? nil : x < 0.4 ? .left : x > 0.6 ? .right : nil)
                }
            }
        }
        self.init(items: items)
        let now = state.now
        if now.said.contains(.shareOnOpen) { share = now.room.setup?.share?.on == true }
        if now.said.contains(.questions) { questions = now.room.questionsOn }
    }

    /// In the words the answer takes: `RoomAssistantRules.prompt`.
    var lines: [String] {
        var out: [String] = []
        for screen in Self.asked {
            guard let parts = items[screen],
                  let name = RoomBuildStep.screens.first(where: { $0.value == screen })?.key else { continue }
            if parts.isEmpty { out.append("\(name) on") }
            for item in parts {
                guard let part = RoomBuildStep.word(item.role) else { continue }
                var words = [name, part]
                for side in [item.across, item.up] { if let side { words.append("\(side)") } }
                if let size = item.size { words.append("\(size)") }
                if item.fill { words.append("fill") }
                if item.shape == .cutout || item.shape == .circle { words.append("\(item.shape!.rawValue)") }
                out.append(words.enumerated().filter { $0.offset < 2 || $0.element != "middle" || $0.offset == 2 }
                    .map(\.element).joined(separator: " "))
            }
        }
        if let share { out.append("share \(share ? "on" : "off")") }
        if let questions { out.append("ask \(questions ? "on" : "off")") }
        return out
    }
}

/// What came of one asking.
enum RoomAssistantOutcome: Equatable {
    /// The whole answer is in; its steps were already handed over. The line to show if some words could not be used.
    case done(line: String?)
    case trouble(RoomAssistantTrouble, line: String)
    /// Newer words, a change by hand, or the page left: nothing is to be done.
    case superseded
}

/// What the line beside the box shows.
struct RoomAssistantStatus: Equatable {
    var models: [RoomAssistantModel] = []
    /// The one that checks the whole description once they stop, when two are installed.
    var second: RoomAssistantModel? = nil
    var choice = RoomAssistantChoice.onThisMac
    /// Asked and not yet answered.
    var thinking = false
    /// One is chosen and can be asked: its word counts over the word lists\u{2019}.
    var working = false
}

/// What the live page asks: words and the room as it was before them in, a checked room or "unclear" out.
@MainActor protocol RoomAssistant: AnyObject {
    var status: RoomAssistantStatus { get }
    var onStatus: (() -> Void)? { get set }
    /// The page is up.
    func open()
    /// At a pause, with every word not yet answered and the room as it was before them. Each step is handed over as
    /// soon as it is written. A newer asking ends this one.
    func ask(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome
    /// Once they have stopped: the whole description again, from a second voice if there is one. Nil outcome handling
    /// as `ask`.
    func check(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome
    /// Changed by hand: an answer on its way is not wanted.
    func cancel()
    func choose(_ choice: RoomAssistantChoice)
    /// The page is left. Nothing is left running.
    func close()
}

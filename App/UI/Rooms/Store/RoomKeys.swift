//
//  RoomKeys.swift
//  Greenroom Rooms
//
//  A room's keys, and what each presses. Some have a Command key that works while Rooms is in front; every one has
//  a key that works anywhere while a room is open (`RoomShortcutRules`). Settings and the menu bar read this list,
//  so they only show keys that work. Foundation only.
//

import Foundation

enum RoomKey: String, CaseIterable, Identifiable {
    /// In the menu\u{2019}s order (`RoomTopMenuRules.groups`).
    case record, clip1, clip2, clip3, clip4, clip5, mark, mute, camera, share, draw, faces, participants, gallery, chat, reactions, letIn,
         nextQuestion, joinCard, end

    var id: String { rawValue }

    /// The name Settings shows: what the menu says of it at first (`RoomTopMenuRules.title`).
    var title: String {
        switch self {
        case .record: return "Start Recording"
        case .clip1: return "Save Last Minute"
        case .clip2: return "Save Last 2 Minutes"
        case .clip3: return "Save Last 3 Minutes"
        case .clip4: return "Save Last 4 Minutes"
        case .clip5: return "Save Last 5 Minutes"
        case .mark: return "Mark This Moment"
        case .mute: return "Mute"
        case .camera: return "Turn Camera Off"
        case .share: return "Share Screen\u{2026}"
        case .draw: return "Draw on Screen"
        case .faces: return "Show Faces"
        case .participants: return "Show Participants"
        case .gallery: return "Show Gallery"
        case .chat: return "Show Chat"
        case .reactions: return "Show Reactions"
        case .letIn: return "Let the Next Person In"
        case .nextQuestion: return "Show Next Question"
        case .joinCard: return "Show Join Card"
        case .end: return "End Room\u{2026}"
        }
    }

    /// Has a Command key while Rooms is in front; the others only the key that works anywhere.
    var hasCommandKey: Bool {
        switch self {
        case .record, .mute, .camera, .share, .mark, .letIn, .nextQuestion: return true
        case .faces, .participants, .gallery, .chat, .reactions, .clip1, .clip2, .clip3, .clip4, .clip5, .draw, .joinCard, .end:
            return false
        }
    }

    /// With Command and Shift: a Save habit (Command-S) must not put the screen up.
    var shift: Bool { self == .share }

    /// With Command. nil is the right arrow, for one with a Command key.
    var letter: Character? {
        switch self {
        case .record: return "r"
        case .mute: return "d"
        case .camera: return "e"
        case .share: return "s"
        case .letIn: return "l"
        case .nextQuestion: return nil
        case .mark: return "b"
        case .faces, .participants, .gallery, .chat, .reactions, .clip1, .clip2, .clip3, .clip4, .clip5, .draw, .joinCard, .end:
            return nil
        }
    }

    /// The Command key as written and as said; empty for one that has none.
    var keys: String { !hasCommandKey ? "" : (shift ? "\u{21E7}" : "") + "\u{2318}" + (letter.map { String($0).uppercased() } ?? "\u{2192}") }
    var spoken: String { !hasCommandKey ? "" : (shift ? "Command Shift " : "Command ") + (letter.map { String($0).uppercased() } ?? "Right Arrow") }
}

/// What a key leaves for the views to take up.
struct RoomKeyAsks: Equatable {
    /// "Choose what to share": the toolbar opens its Share menu.
    var shareChoices = false
    /// The same menu, opened on its "Participants see" page (the tile\u{2019}s label).
    var peopleSee = false
    /// The bar\u{2019}s Stop or End question was brought up by a key, so it takes Return and Escape.
    var stop = false
}

enum RoomKeyRules {
    /// With a room open the keys work whatever page or card is up: only words being typed, and a question that
    /// waits for an answer, take them.
    static func allowed(roomOpen: Bool, typing: Bool, dialogUp: Bool) -> Bool {
        roomOpen && !typing && !dialogUp
    }

    /// The join card's switch, as the panel and More say it.
    static func joinCardWords(_ on: Bool) -> String { on ? "Hide join card" : "Show join card" }

    /// The order the Questions panel lists them in: most votes first.
    static func panelOrder(_ questions: [RoomQuestionLine]) -> [RoomQuestionLine] {
        questions.enumerated().sorted { ($1.element.votes, $0.offset) < ($0.element.votes, $1.offset) }.map(\.element)
    }

    /// The question the key puts up: the one after the one on the screen, round to the top again.
    static func nextQuestion(_ questions: [RoomQuestionLine]) -> String? {
        let list = panelOrder(questions)
        guard let on = list.firstIndex(where: \.isOnScreen) else { return list.first?.id }
        return (list[(on + 1)...] + list[..<on]).first?.id
    }

    /// Participants or Chat, opened or closed as its toolbar button does. While you share it is the panel's own
    /// window, over what you present.
    private static func panel(_ button: RoomPillButton, in m: RoomModel, actions: RoomActions) -> (() -> Void)? {
        let panel = button.tab.panel
        if m.isOut(panel) { return { actions.closeWindow(panel, in: m) } }
        guard m.offers(button) else { return nil }
        if m.iAmSharing { return { actions.popOut(panel) } }
        return m.panelShows(button.tab) ? actions.closeCard : { actions.chooseTab(button.tab) }
    }

    /// What a keystroke does: what the button does, and never more than was seen. A share is asked about first
    /// (stopping a recording asks by itself, as its button does). Someone is let in only once their name has been
    /// on screen; until then the key puts it there, and a second press right behind it is not an answer.
    static func pressByKey(_ key: RoomKey, in m: RoomModel, actions: RoomActions, knockInSight: Bool,
                           sinceShown: TimeInterval?, askShare: @escaping () -> Void,
                           showDoor: @escaping () -> Void) -> (() -> Void)? {
        guard let pressed = press(key, in: m, actions: actions) else { return nil }
        switch key {
        case .share where !m.iAmSharing: return askShare
        case .letIn:
            if let sinceShown, sinceShown < 1 { return nil }
            return knockInSight ? pressed : showDoor
        default: return pressed
        }
    }

    /// The bar over other apps is showing this person by name.
    static func barNames(_ id: String, in m: RoomModel) -> Bool {
        guard !m.menuOpen, !m.countsDownToAnotherPicture, m.sheet == nil else { return false }
        switch RoomBarCard.current(m, seenQuestions: Set(m.questions.map(\.id))) {
        case .door(let knock): return knock.id == id
        case .doors(let several): return several.contains { $0.id == id }
        default: return false
        }
    }

    /// What is said for a moment over another app, where the button that changed can\u{2019}t be seen.
    static func said(_ key: RoomKey, in m: RoomModel) -> String? {
        if key == .mute && !m.micOn { return "You\u{2019}re unmuted" }
        if key == .camera && !m.cameraOn { return "Your camera is on" }
        return nil
    }

    /// Why a key did nothing, where silence would look like it had worked.
    static func whyNothing(_ key: RoomKey, in m: RoomModel) -> String? {
        guard m.phase != .opening, !m.isRecording || key == .joinCard else { return nil }
        switch key {
        case .clip1, .clip2, .clip3, .clip4, .clip5: return m.keepsClips ? nil : "Nothing saved: you\u{2019}re not recording"
        case .mark: return "Nothing marked: you\u{2019}re not recording"
        case .joinCard: return m.audience?.joinCard == nil ? "No join card: it needs questions on and an audience screen" : nil
        default: return nil
        }
    }

    /// What a key presses in the room as it stands; nil when there is nothing for it to do.
    static func press(_ key: RoomKey, in m: RoomModel, actions: RoomActions) -> (() -> Void)? {
        // A rolling take, or its count, can always be stopped: whatever the picture says.
        if key == .record {
            if m.countdown != nil { return actions.cancelCountdown }
            if m.isRecording { return actions.stop }
        }
        // A room can always be ended, opening or not; it asks first.
        if key == .end { return actions.askToClose }
        // Not up yet: there is nothing for a key to press.
        guard m.phase != .opening else { return nil }
        switch key {
        case .record:
            return m.isBusy == nil ? actions.record : nil
        case .mute: return { actions.setMic(!m.micOn) }
        case .camera: return { actions.setCamera(!m.cameraOn) }
        case .share: return m.iAmSharing ? actions.stopShare : actions.share
        // A helper is given a role by name, never let in by a key.
        case .letIn: return m.knocks.first { $0.helper == nil }.map { knock in { actions.letIn(knock.id) } }
        case .nextQuestion: return !m.room.questionsOn ? nil : nextQuestion(m.questions).map { id in { actions.putOnScreen(id) } }
        case .joinCard: return m.audience?.joinCard.map { on in { actions.audience.setJoinCard(!on) } }
        case .mark: return m.isRecording ? actions.markMoment : nil
        case .faces:
            return m.facesIsOut || m.offersFaces ? { actions.toggleWindow(.faces, in: m) } : nil
        case .participants: return panel(.people, in: m, actions: actions)
        case .gallery: return m.offersGallery ? { actions.toggleWindow(.gallery, in: m) } : nil
        case .chat: return panel(.chat, in: m, actions: actions)
        case .reactions: return { actions.toggleReactions(in: m) }
        case .clip1: return m.isRecording || m.keepsClips ? { actions.saveClip(1) } : nil
        case .clip2: return m.isRecording || m.keepsClips ? { actions.saveClip(2) } : nil
        case .clip3: return m.isRecording || m.keepsClips ? { actions.saveClip(3) } : nil
        case .clip4: return m.isRecording || m.keepsClips ? { actions.saveClip(4) } : nil
        case .clip5: return m.isRecording || m.keepsClips ? { actions.saveClip(5) } : nil
        case .end: return actions.askToClose
        case .draw:
            return m.iAmSharing && !m.boardUp && (m.canDraw || m.drawing != nil) ? actions.toggleDrawing : nil
        }
    }
}

//
//  RoomsStatusRules.swift
//  Greenroom Rooms
//
//  What the card under the menu bar icon holds, and how the keys move in it. It is the way to the room while another
//  app is in front and the sharing bar is small, so it offers only what can be pressed now: no dead rows. Pure, so it
//  is tested; `RoomsStatusCard` draws it and `RoomsStatusPanel` presses it.
//

import Foundation

enum RoomsStatusRules {
    enum Row: Hashable {
        case open, head, mic, camera, share, answer(String), record, cancelCountdown, pause, resume, stop
        case clips, clip(Int), participants, chat, end, settings, updates, quit

        /// The card stays up after it, to show the new state.
        var stays: Bool { self == .mic || self == .camera || self == .clips }
        /// What these press may ask first, in the room or on the sharing bar.
        var asks: Bool { self == .share || self == .stop || self == .end }
    }

    struct Item: Equatable, Identifiable {
        var row: Row
        var title: String
        var icon: String
        /// At the right of its row: who is at the door.
        var detail: String? = nil
        var count = 0
        /// The glyph in red: a mic or camera that is off, and End.
        var red = false
        /// Lit: you are sharing and somebody can see it.
        var on = false
        /// Inside "Save a clip".
        var indented = false
        /// "Save a clip" with its list out.
        var opened = false
        var spoken: String
        var id: Row { row }
    }

    struct Head: Equatable {
        var name: String
        var state: String
        /// The red dot: only while the recording runs.
        var dot = false
        var spoken: String { "\(name), \(state). Opens the room" }
    }

    struct Card: Equatable {
        var head: Head?
        var rounds: [Item] = []
        /// Sets of rows with a line between them.
        var sections: [[Item]] = []
        /// The quiet last line.
        var foot: [Item] = []
    }

    // MARK: No room

    /// `share`: a room waits for "Share your screen?" to be answered.
    static func rows(recording: RecordingPhase, updates: Bool, share: String? = nil) -> [Row] {
        var rows: [Row] = [.open]
        if let share { rows.append(.answer(share)) }
        if recording == .recording { rows += [.pause, .stop] }
        if recording == .paused { rows += [.resume, .stop] }
        rows.append(.settings)
        if updates { rows.append(.updates) }
        rows.append(.quit)
        return rows
    }

    /// The rows whose words never change.
    static func plain(_ row: Row) -> Item {
        let words: (String, String)
        switch row {
        case .open: words = ("Open Greenroom", "macwindow")
        case .answer(let question): words = (question, "rectangle.on.rectangle")
        case .record: words = ("Record", "record.circle")
        case .pause: words = ("Pause recording", "pause")
        case .resume: words = ("Resume recording", "record.circle")
        case .stop: words = ("Stop recording", "stop.circle")
        case .clips: words = (RoomClipRules.title, "scissors")
        case .clip(let minutes): words = (RoomClipRules.choice(minutes), "")
        case .participants: words = (RoomPanel.people.title, "person.2")
        case .chat: words = (RoomPanel.chat.title, "bubble.left")
        case .end: words = (RoomEndRules.button, "xmark")
        case .settings: words = ("Settings", "gearshape")
        case .updates: words = ("Check for Updates\u{2026}", "arrow.down.circle")
        case .quit: words = ("Quit", "power")
        case .head, .mic, .camera, .share, .cancelCountdown: words = ("", "")   // made from the room
        }
        return Item(row: row, title: words.0, icon: words.1, spoken: words.0)
    }

    // MARK: The card

    /// `room`: the open room, nil with none. `recording`: the engine\u{2019}s, for the card with no room.
    static func card(_ room: RoomModel?, recording: RecordingPhase = .idle, updates: Bool, share: String? = nil,
                     clipsOpen: Bool = false) -> Card {
        guard let room else {
            return Card(head: nil, sections: [rows(recording: recording, updates: updates, share: share).map(plain)])
        }
        var card = Card(head: head(room), foot: [plain(.settings), plain(.quit)])
        var end = plain(.end)
        end.red = true
        end.spoken = RoomEndRules.sentence
        // Not up yet: only ending it.
        guard room.phase != .opening else {
            card.sections = [[end]]
            return card
        }
        var main: [Item] = []
        if let share { main.append(plain(.answer(share))) }
        // With the camera\u{2019}s card up the room has no toolbar either (`showsControls`).
        if room.showsControls {
            card.rounds = rounds(room)
            main += recordRows(room)
        }
        if room.isRecording || room.keepsClips {
            var clips = plain(.clips)
            clips.opened = clipsOpen
            clips.spoken = "\(clips.title), \(clipsOpen ? "open" : "closed")"
            main.append(clips)
            if clipsOpen {
                main += RoomClipRules.lengths.map { minutes in
                    var item = plain(.clip(minutes))
                    item.indented = true
                    item.spoken = "Save a clip, \(item.title.lowercased())"
                    return item
                }
            }
        }
        var panels: [Item] = []
        if room.offers(.people) {
            var item = plain(.participants)
            if room.waitingCount > 0 { item.detail = "\(room.waitingCount) waiting" }
            item.spoken = [item.title, item.detail].compactMap { $0 }.joined(separator: ", ")
            panels.append(item)
        }
        if room.offers(.chat) {
            var item = plain(.chat)
            item.count = room.chatPanel.unread
            if item.count > 0 { item.spoken = "\(item.title), \(item.count) unread" }
            panels.append(item)
        }
        card.sections = [main, panels, [end]].filter { !$0.isEmpty }
        return card
    }

    static func head(_ room: RoomModel) -> Head {
        var head = Head(name: room.room.name, state: "Not recording")
        if room.phase == .opening {
            head.state = "Opening\u{2026}"
        } else if let seconds = room.countdown {
            head.state = "Recording starts in \(seconds)"
        } else if let take = room.recording {
            head.state = "\(take.paused ? "Paused" : "Recording") \(RoomsClock.mmss(take.seconds))"
            head.dot = !take.paused
        }
        return head
    }

    /// Mute, camera and share, as on the toolbar: the glyph says how it is, the word what a press does.
    private static func rounds(_ room: RoomModel) -> [Item] {
        let mic = room.micOn && !room.micTurningOff, camera = room.cameraOn && !room.cameraTurningOff
        let sharing = room.iAmSharing
        return [
            Item(row: .mic, title: mic ? "Mute" : "Unmute", icon: room.micOn ? "mic" : "mic.slash", red: !room.micOn,
                 spoken: room.micTurningOff ? "Microphone, turning off" : "Microphone, \(room.micOn ? "on" : "off")"),
            Item(row: .camera, title: camera ? "Camera off" : "Camera on",
                 icon: room.cameraOn ? VisibilitySymbol.outlineCamera : VisibilitySymbol.cameraOff.name, red: !room.cameraOn,
                 spoken: room.cameraTurningOff ? "Camera, turning off" : "Camera, \(room.cameraOn ? "on" : "off")"),
            Item(row: .share, title: sharing ? room.stopShareWords : "Share", icon: "arrow.up.square",
                 on: sharing && !room.screenUnseen,
                 spoken: sharing ? room.stopShareSpoken("sharing now") : "Share your screen, off"),
        ]
    }

    private static func recordRows(_ room: RoomModel) -> [Item] {
        if let seconds = room.countdown {
            var cancel = plain(.cancelCountdown)
            cancel.title = "Starting in \(seconds). Cancel"
            cancel.icon = "xmark.circle"
            cancel.spoken = "Recording starts in \(seconds) seconds. Cancel"
            return [cancel]
        }
        // While something must finish first, only Stop can still be pressed, as by its key.
        if let take = room.recording {
            return (room.isBusy == nil ? [plain(take.paused ? .resume : .pause)] : []) + [plain(.stop)]
        }
        return room.isBusy == nil ? [plain(.record)] : []
    }

    // MARK: Keys

    enum Move { case up, down, left, right }

    /// The card\u{2019}s rows as they lie: Up and Down go between lines, Left and Right along one.
    static func lines(_ card: Card) -> [[Row]] {
        var lines: [[Row]] = card.head == nil ? [] : [[.head]]
        if !card.rounds.isEmpty { lines.append(card.rounds.map(\.row)) }
        lines += card.sections.flatMap { $0.map { [$0.row] } }
        if !card.foot.isEmpty { lines.append(card.foot.map(\.row)) }
        return lines
    }

    /// Round and round, as in a menu. With nothing chosen, Down starts at the top and Up at the bottom.
    static func move(_ from: Row?, _ move: Move, in lines: [[Row]]) -> Row? {
        guard !lines.isEmpty else { return nil }
        guard let from, let line = lines.firstIndex(where: { $0.contains(from) }),
              let place = lines[line].firstIndex(of: from) else {
            return move == .up ? lines.last?.first : lines.first?.first
        }
        switch move {
        case .up, .down:
            let next = lines[(line + (move == .down ? 1 : lines.count - 1)) % lines.count]
            return next[min(place, next.count - 1)]
        case .left, .right:
            let row = lines[line]
            return row[(place + (move == .right ? 1 : row.count - 1)) % row.count]
        }
    }
}

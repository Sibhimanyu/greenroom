//
//  RoomNewsRules.swift
//  Greenroom Rooms
//
//  What VoiceOver is told when the room changes: who waits, the recording, a problem, and messages and
//  questions as a count. `RoomsNews` (Kit) says them.
//

import Foundation

enum RoomNewsRules {
    /// Said at once. Nothing on going into a room, or from one room to another.
    static func news(from old: RoomModel, to new: RoomModel) -> [String] {
        guard old.room.id == new.room.id else { return [] }
        var lines: [String] = []
        let known = Set(old.knocks.map(\.id))
        let came = new.knocks.filter { !known.contains($0.id) }
        if came.count == 1 {
            lines.append(came[0].helper == nil ? "\(came[0].name) is waiting to come in" : RoomHelperCodeRules.wants(came[0].name))
        }
        else if came.count > 1 { lines.append("\(came.count) people are waiting to come in") }

        switch (old.recording, new.recording) {
        case (nil, .some): lines.append("Recording started")
        case (.some, nil): lines.append("Recording stopped")
        case let (.some(before), .some(now)) where before.paused != now.paused:
            lines.append(now.paused ? "Recording paused" : "Recording resumed")
        default: break
        }
        if let saved = new.justSaved, saved.id != old.justSaved?.id || old.justSaved == nil {
            lines.append("\(saved.title), \(saved.line)")
        }
        let heard = Set(old.helperNotes.map(\.id))
        lines += new.helperNotes.filter { !heard.contains($0.id) }.map(\.line)
        if let problem = new.problem, problem.text != old.problem?.text { lines.append(problem.text) }
        if let failed = new.chatPanel.problem, failed != old.chatPanel.problem { lines.append(failed) }
        return lines
    }

    /// Messages from others and questions that were not there before.
    static func arrivals(from old: RoomModel, to new: RoomModel) -> (messages: Int, questions: Int) {
        guard old.room.id == new.room.id else { return (0, 0) }
        let lines = Set(old.chat.map(\.id)), asked = Set(old.questions.map(\.id))
        return (new.chat.filter { !$0.mine && !lines.contains($0.id) }.count,
                new.questions.filter { !asked.contains($0.id) }.count)
    }

    static func counted(messages: Int, questions: Int) -> String? {
        var parts: [String] = []
        if messages > 0 { parts.append(RoomsWords.count(messages, "new message")) }
        if questions > 0 { parts.append(RoomsWords.count(questions, "new question")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

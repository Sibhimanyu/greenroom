//
//  RoomNameList.swift
//  Greenroom Rooms
//
//  Who the Participants part and piece list, and in what order: those talking or lately heard first, in the order
//  they came to the top, then everybody else A to Z. Someone at the top keeps their place while others come and go,
//  so the list does not jump about.
//
//  Pure: Foundation only; the tests compile this file as it is.
//

import Foundation

/// One name in the list. Nobody at the door or merely invited is ever made into one, and there is no address.
struct RoomPanelPerson: Equatable, Identifiable {
    var id: String
    var name: String
    /// The picture's id, by which the program knows who is talking; nil for somebody with no sound in the call.
    var picture: UInt32?
    /// False: no microphone to speak of (a helper on the web), so nothing is said about muting.
    var hasSound = true
    var muted = false
    /// "Moderator", "Operator" or "Presenter".
    var role: String?
    var isYou = false
    var talking = false

    /// "1 participant", "12 participants".
    static func count(_ n: Int) -> String { n == 1 ? "1 participant" : "\(n) participants" }
}

struct RoomNameList: Equatable {
    /// Still marked as talking this long after their last sound, so a breath does not flicker it.
    static let talkingFor: TimeInterval = 2
    /// Kept at the top this long after they were last heard.
    static let latelyFor: TimeInterval = 30

    private struct Heard: Equatable { var id: String; var at: TimeInterval }
    /// Those at the top, in the order they came there.
    private var top: [Heard] = []

    /// Whose sound is on now. True: the list reads differently than before.
    @discardableResult
    mutating func heard(_ ids: Set<String>, at now: TimeInterval) -> Bool {
        let before = (top.map(\.id), talking(at: lastTime))
        lastTime = now
        for index in top.indices where ids.contains(top[index].id) { top[index].at = now }
        top.removeAll { now - $0.at >= Self.latelyFor }
        let have = Set(top.map(\.id))
        top += ids.subtracting(have).sorted().map { Heard(id: $0, at: now) }
        return (top.map(\.id), talking(at: now)) != before
    }

    private var lastTime: TimeInterval = 0

    private func talking(at now: TimeInterval) -> Set<String> {
        Set(top.filter { now - $0.at < Self.talkingFor }.map(\.id))
    }

    /// `people` in the list's order, those talking marked.
    func arranged(_ people: [RoomPanelPerson]) -> [RoomPanelPerson] {
        let talking = talking(at: lastTime)
        let places = Dictionary(uniqueKeysWithValues: top.enumerated().map { ($0.element.id, $0.offset) })
        return people.map { person in
            var person = person
            person.talking = talking.contains(person.id)
            return person
        }.sorted { a, b in
            let (x, y) = (places[a.id] ?? Int.max, places[b.id] ?? Int.max)
            if x != y { return x < y }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
}

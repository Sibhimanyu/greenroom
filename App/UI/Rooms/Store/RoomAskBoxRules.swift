//
//  RoomAskBoxRules.swift
//  Greenroom Rooms
//
//  "Add a question" at the foot of the Questions panel: what is being typed, and what the box says. Foundation only.
//

import Foundation
import Combine

/// The words being typed. One for the card and the Questions window, so it moves between them.
final class RoomAskDraft: ObservableObject, Equatable {
    @Published var text = ""
    @Published var name = ""
    /// Sent and not answered yet: a second press adds nothing.
    @Published var busy = false
    /// The one line when it did not go through; the words stay.
    @Published var problem: String?
    static func == (a: RoomAskDraft, b: RoomAskDraft) -> Bool { a === b }
}

enum RoomAskBoxRules {
    static let placeholder = "Add a question"
    static let namePlaceholder = "Asked by (optional)"
    /// The audience page's, and the service's.
    static let longest = 280
    /// Near enough the limit to say how much is left.
    static let near = 40

    static func words(_ raw: String) -> String { raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// How much is left, said only near the limit.
    static func left(_ text: String) -> Int? {
        let left = longest - words(text).count
        return left <= near ? left : nil
    }
    static func canSend(_ text: String, busy: Bool) -> Bool {
        !busy && !words(text).isEmpty && words(text).count <= longest
    }
}

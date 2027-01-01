//
//  RoomAsked.swift
//  Greenroom Rooms
//
//  "Asked, waiting for the answer": what `RoomLettingIn` and `RoomPressWaits` both hold. A press begins it; it
//  ends when its keeper sees it done, is refused, or has run out of time. Pure: time comes in.
//

import Foundation

struct RoomAsked<Key: Hashable & Comparable, Value: Equatable>: Equatable {
    struct One: Equatable {
        var value: Value
        var since: Date
    }

    private(set) var asked: [Key: One] = [:]
    /// It did not work, with why: kept until it is asked again, or is no longer anybody\u{2019}s concern.
    private(set) var failed: [Key: String] = [:]

    /// False while it is already asked: nothing is asked again.
    mutating func begin(_ key: Key, _ value: Value, now: Date) -> Bool {
        guard asked[key] == nil else { return false }
        failed[key] = nil
        asked[key] = One(value: value, since: now)
        return true
    }

    mutating func refused(_ key: Key, words: String) {
        asked[key] = nil
        failed[key] = words
    }

    mutating func forget(_ key: Key) {
        asked[key] = nil
        failed[key] = nil
    }

    /// Drops what is over, asked and failed alike.
    mutating func drop(_ over: (Key, Value?) -> Bool) {
        asked = asked.filter { !over($0.key, $0.value.value) }
        failed = failed.filter { !over($0.key, nil) }
    }

    /// Whoever has waited too long has failed, and is returned once, in the order asked.
    mutating func late(after patience: TimeInterval, now: Date, words: (Key, Value) -> String) -> [(key: Key, value: Value)] {
        let late = asked.filter { now.timeIntervalSince($0.value.since) >= patience }
            .sorted { ($0.value.since, $0.key) < ($1.value.since, $1.key) }
        for (key, one) in late { refused(key, words: words(key, one.value)) }
        return late.map { ($0.key, $0.value.value) }
    }

    func deadline(patience: TimeInterval) -> Date? { asked.values.map { $0.since + patience }.min() }
}

//
//  LabNoticeRules.swift
//
//  How long a one-line notice stays. News of something that is over (a network put back, a source back, an answer to an
//  ask, control ended, a take recovered) goes by itself after a few seconds, held while the pointer is over it. What still
//  holds stays until it no longer does. Every notice can be closed, and a laptop's notices go when its session ends.
//  Pure: the clock is passed in. Tested in Lab/Tests/LabNoticeRulesTests.swift.
//
import Foundation

/// What keeps a notice up.
enum LabNoticeHold: Hashable {
    /// A source on a laptop is being started again.
    case resuming(device: String, source: String)
    /// The laptop does not answer, so input is dropped.
    case silent(device: String)
    /// A recording started without these laptops; they join when back.
    case away(devices: [String])
    /// The disk is low, or the recording stopped for it.
    case disk
    /// A laptop of the session has little room left.
    case laptopDisk(device: String)
}

struct LabNoticeBoard: Equatable {
    static let seconds: Double = 6

    private struct News: Equatable { var text: String; var device: String?; var left: Double }
    private struct Held: Equatable { var text: String; var hold: LabNoticeHold }

    private var news: News?
    private var held: [Held] = []
    private var last: Double?
    /// The pointer is over the notice.
    var hovered = false

    /// What is shown: the latest news, else the latest thing that still holds.
    var text: String? { news?.text ?? held.last?.text }

    mutating func say(_ text: String, device: String? = nil, hold: LabNoticeHold? = nil, now: Double) {
        if let hold {
            held.removeAll { $0.hold == hold }
            held.append(Held(text: text, hold: hold))
            news = nil
        } else {
            news = News(text: text, device: device, left: Self.seconds)
        }
        hovered = false
        last = now
    }

    mutating func tick(now: Double, holds: (LabNoticeHold) -> Bool) {
        let passed = max(0, now - (last ?? now))
        last = now
        if held.contains(where: { !holds($0.hold) }) { held.removeAll { !holds($0.hold) } }
        guard var n = news, !hovered else { return }
        n.left -= passed
        news = n.left > 0.001 ? n : nil
    }

    /// Its close button: only what is on screen.
    mutating func close() {
        if news != nil { news = nil } else if !held.isEmpty { held.removeLast() }
        hovered = false
    }

    mutating func clear() { news = nil; held = []; hovered = false }

    /// The window is shut: old news is not told to whoever opens it next.
    mutating func dropNews() { news = nil; hovered = false }

    mutating func drop(_ hold: LabNoticeHold) { held.removeAll { $0.hold == hold } }

    mutating func sessionEnded(_ device: String) {
        if news?.device == device { news = nil }
        held.removeAll {
            switch $0.hold {
            case .resuming(let d, _), .silent(let d), .laptopDisk(let d): return d == device
            case .away(let all): return all == [device]
            case .disk: return false
            }
        }
    }
}

/// A laptop of the session with little room: the website's words and its 10 GB (server/lab/API-live.md, `freeBytes`).
enum LabLaptopDisk {
    static let low: UInt64 = 10_000_000_000

    static func words(_ name: String, freeBytes: UInt64?) -> String? {
        guard let freeBytes, freeBytes <= low else { return nil }
        let left = freeBytes >= 1_000_000_000 ? "\(freeBytes / 1_000_000_000)" : "under 1"
        return "\(name) has \(left) GB left"
    }
}

/// A network the laptop put back some time ago: on screen, in the recording's log, or neither.
enum LabLateNotice {
    /// Older than this is not news.
    static let oldAfter = 60
    /// Without an age, one that arrives this soon after connecting was kept while this Mac was away.
    static let justConnected: Double = 3

    static func shows(age: Int?, sinceConnect: Double?) -> Bool {
        if let age { return age <= oldAfter }
        guard let sinceConnect else { return true }
        return sinceConnect > justConnected
    }

    /// When it goes in the take's log, given the take clock now. Nil: it happened before the recording.
    static func logMs(age: Int?, nowMs: Int) -> Int? {
        guard let age, age > oldAfter else { return nowMs }
        let at = nowMs - age * 1000
        return at >= 0 ? at : nil
    }
}

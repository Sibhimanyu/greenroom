//
//  PhoneLeavingRules.swift
//  Greenroom Rooms
//
//  When a phone that is a camera counts as gone (plans/rooms/briefs/day-27-phone-camera.md), and which page files the
//  phone is served. Times are passed in (seconds on any steady clock). Foundation only; the tests compile it as it is.
//
//  Three endings. Stopped (the page's goodbye says so): removed at once. Lost (the line ended with none): the picture
//  is let go at once, and the phone is removed after `lostGrace` unless it is back. Away (locked, another app): the
//  picture is let go after `stillAfter` without one, and it is removed after `awayGrace`.
//

import Foundation

struct PhoneLeaving: Equatable {

    static let lostGrace: Double = 10
    static let awayGrace: Double = 45
    static let stillAfter: Double = 2

    /// When the line of a phone ended with no goodbye, by device id.
    private(set) var lost: [String: Double] = [:]
    /// When a phone\u{2019}s page said it went to the background.
    private(set) var away: [String: Double] = [:]

    /// The line ended with no goodbye. A phone that was away keeps its longer wait.
    mutating func lineEnded(_ id: String, now: Double) {
        if away[id] == nil { lost[id] = now }
    }

    mutating func wentAway(_ id: String, now: Double) {
        if away[id] == nil { away[id] = now }
    }

    /// It is here again, or it has left for good: nothing is being waited for.
    mutating func settle(_ id: String) {
        lost[id] = nil
        away[id] = nil
    }

    /// The ids not back in time.
    func overdue(now: Double) -> [String] {
        let gone = lost.filter { now - $0.value >= Self.lostGrace }.map(\.key)
            + away.filter { now - $0.value >= Self.awayGrace }.map(\.key)
        return gone.sorted()
    }

    /// An away phone\u{2019}s picture is let go once none has come for `stillAfter`.
    func letsGo(_ id: String, lastFrame: Double?, now: Double) -> Bool {
        guard let since = away[id] else { return false }
        return now - max(since, lastFrame ?? since) >= Self.stillAfter
    }

    /// The one line said when a phone has left.
    static func stoppedLine(device: String) -> String { "\(device)\u{2019}s camera stopped." }
}

/// Which file answers which path. Greenroom Rooms has its own pages for the phone; a file of its own that is not in
/// this build is answered by the everyday one.
enum PhonePageRules {

    struct File: Equatable {
        var name: String
        var everyday: String?
    }

    static func file(for path: String, secure: Bool, rooms: Bool) -> File? {
        switch (secure, path) {
        case (false, "/"): return rooms ? File(name: "room-intro.html", everyday: "intro.html") : File(name: "intro.html")
        case (true, "/cam"): return rooms ? File(name: "room-cam.html", everyday: "cam.html") : File(name: "cam.html")
        case (true, "/cam.js"): return File(name: "cam.js")
        case (true, "/rules.js"): return File(name: "rules.js")
        case (true, "/cam.css"): return File(name: "cam.css")
        case (true, "/room-cam.js") where rooms: return File(name: "room-cam.js")
        case (true, "/room-cam.css") where rooms: return File(name: "room-cam.css")
        // The rooms\u{2019} welcome page is plain http and draws in the same font.
        case (_, "/mona-sans.woff2") where rooms: return File(name: "mona-sans.woff2")
        // The photographs: the welcome page\u{2019}s first look (plain), and the camera page\u{2019}s \u{201C}Camera stopped\u{201D}.
        case (false, "/room-welcome.jpg") where rooms: return File(name: "room-welcome.jpg")
        case (true, "/room-stopped.jpg") where rooms: return File(name: "room-stopped.jpg")
        default: return nil
        }
    }

    /// The files that make up this build\u{2019}s page version.
    static func versioned(rooms: Bool) -> [String] {
        ["cam.html", "cam.js", "rules.js"] + (rooms ? ["room-cam.html", "room-cam.js", "room-cam.css", "cam.css"] : [])
    }

    /// The scripts and sheets of a page, asked for by the build\u{2019}s version so a cached copy is never reused.
    static func versionedHTML(_ html: String, version: String, rooms: Bool) -> String {
        let links = ["/cam.js", "/rules.js"] + (rooms ? ["/cam.css", "/room-cam.js", "/room-cam.css"] : [])
        return links.reduce(html) { $0.replacingOccurrences(of: $1, with: "\($1)?v=\(version)") }
    }
}

//
//  LabWebTypes.swift
//
//  What a website test and the app in front leave in a take (docs/specs/lab.md R52, Agent/PROTOCOL.md 6.23 and 6.24). The
//  agent's messages with their time turned into milliseconds of the take. Types only.
//
import Foundation

/// An element, described so that it can be found again on another tester's screen.
struct LabWebElement: Codable, Equatable, Hashable {
    var key: String
    var tag: String
    var role: String?
    var name: String?
    var ctx: String?
    var id: String?
    var href: String?
    var path: [String]?
    var frame: String?
}

struct LabWebBox: Codable, Equatable {
    var el: LabWebElement
    /// x, y, width, height on the page, in CSS pixels.
    var rect: [Double]
    var fixed: Bool?
    /// It scrolls inside itself: what it hides is listed where it would be.
    var scroll: Bool?
}

/// One line of the log. Which fields are there depends on `kind` (PROTOCOL.md 6.23); an unknown kind is kept and ignored.
struct LabWebEvent: Codable, Equatable {
    var t: Int
    var visit: String
    var tab: String?
    var kind: String
    var url: String?
    var title: String?
    var via: String?
    var from: String?
    var how: String?
    var to: String?
    var page: [Double]?
    var rect: [Double]?
    var screen: [Double]?
    var on: Bool?
    var box: LabWebElement?
    var els: [LabWebBox]?
    var el: LabWebElement?
    var at: [Double]?
    var xy: [Double]?
    var button: String?
    var n: Int?
    var active: Bool?
    /// The take time of the click answered (the wire carries the agent clock).
    var of: Int?
    var what: String?
    var ms: Int?
    var edits: Int?
    var erased: Int?
    var filled: Bool?
    var status: Int?
    var error: String?
    var host: String?
    var res: String?
    var name: String?
}

/// `Take N.<Device>.web.json`.
struct LabWebFile: Codable, Equatable {
    static let currentVersion = 1
    var version = LabWebFile.currentVersion
    /// The link the observer gave.
    var url: String
    var events: [LabWebEvent] = []
}

/// One line of `Take N.<Device>.activity.json`.
struct LabActivityEvent: Codable, Equatable {
    var t: Int
    /// app, element or idle.
    var kind: String
    var app: String?
    var id: String?
    var role: String?
    var name: String?
    var ctx: String?
    var box: [Double]?
    var click: [Double]?
    var active: Bool?
    var on: Bool?
}

struct LabActivityFile: Codable, Equatable {
    static let currentVersion = 1
    var version = LabActivityFile.currentVersion
    var events: [LabActivityEvent] = []
}

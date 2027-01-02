//
//  LabAdminModels.swift
//
//  The answers of the admin routes of `/api/labs` (server/lab/API-labs.md), beside what `LabLabsModels.swift` has.
//  Times are milliseconds since 1970.
//

import Foundation

typealias LabMs = Double

struct LabAdminRow: Codable, Equatable, Identifiable {
    var booking: String
    var laptop: String
    var laptopName: String?
    var starts: LabMs
    var ends: LabMs
    var taken: Bool?
    var id: String { booking }
}

struct LabAdminRequest: Codable, Equatable, Identifiable {
    var request: String
    var email: String
    var name: String?
    var about: String?
    var asked: LabMs
    var rows: [LabAdminRow]
    var id: String { request }
    var who: String { LabAdminRules.person(name, email) }
}

/// Every laptop and day of a booking's request that has not ended: what Give moves.
struct LabAdminWhole: Codable, Equatable {
    var laptops: [String]
    var days: [LabSlot]
}

struct LabAdminBooking: Codable, Equatable, Identifiable {
    var booking: String
    var request: String
    var laptop: String
    var starts: LabMs
    var ends: LabMs
    /// "held" or "asked".
    var state: String
    var name: String?
    var email: String
    var about: String?
    /// Who scheduled it for them; absent for a booking they made themselves.
    var scheduledBy: String?
    var scheduledByName: String?
    /// Only on a held booking that is not over.
    var whole: LabAdminWhole?
    var id: String { booking }
    var who: String { LabAdminRules.person(name, email) }
}

struct LabAdminCareOpen: Codable, Equatable {
    var verb: String
    var state: String
}

struct LabAdminNow: Codable, Equatable {
    var booking: String?
    var name: String?
    var email: String
    var mine: Bool?
    var starts: LabMs?
    var ends: LabMs
    var scheduledBy: String?
    var scheduledByName: String?
    var who: String { LabAdminRules.person(name, email) }
}

struct LabAdminLaptopInfo: Codable, Equatable, Identifiable {
    var laptop: String
    var join: String?
    var name: String
    var kind: String?
    var os: String?
    var version: String?
    var seen: LabMs?
    var online: Bool
    /// free, in_use or not_ready.
    var state: String
    /// true: takes requests; false: too old; absent or null: has not said yet.
    var care: Bool?
    var behind: Bool?
    var problem: String?
    var missing: [String]? = nil
    var session: Bool?
    var battery: Double?
    var charging: Bool?
    var requests: [LabAdminCareOpen]?
    var now: LabAdminNow?
    /// A session holds it and no booking runs now (LA13).
    var using: LabAdminUsing? = nil
    var asleep: Bool? = nil
    /// What an online laptop says of itself (LA15), there only when true.
    var screenOff: Bool? = nil
    var locked: Bool? = nil
    var onBattery: Bool? = nil
    /// Owner and admins: held awake while plugged in. Nil hides the switch.
    var stayOnline: Bool? = nil
    /// Another laptop of the lab can send the wake signal; `waking` is "trying" or "failed".
    var canWake: Bool? = nil
    var waking: String? = nil
    var id: String { laptop }
}

struct LabAdminJoining: Codable, Equatable, Identifiable {
    var join: String
    var name: String
    var kind: String?
    var os: String?
    /// claimed or refused.
    var state: String
    var expires: LabMs?
    var id: String { join }
}

struct LabAdminLaptopList: Codable, Equatable {
    var laptops: [LabAdminLaptopInfo]
    var joining: [LabAdminJoining]?
    var newest: String?
}

struct LabAdminHealth: Codable, Equatable {
    var permissions: [String: Bool]?
    var battery: Double?
    var charging: Bool?
    var disk_free: Double?
    var session: Bool?
    var update_failed: String?
    var waiting: LabWaiting?
}

struct LabAdminNext: Codable, Equatable {
    var name: String?
    var email: String
    var starts: LabMs
    var ends: LabMs
    var scheduledBy: String?
    var scheduledByName: String?
}

struct LabAdminCare: Codable, Equatable, Identifiable {
    var id: String
    var verb: String
    var state: String
    var by: String?
    var name: String?
    var asked: LabMs
    var expires: LabMs?
    var started: LabMs?
    var done: LabMs?
    var reason: String?
    var leftOpen: [String]?
}

struct LabAdminLaptopPageData: Codable, Equatable {
    var laptop: LabAdminLaptopInfo
    var newest: String?
    var health: LabAdminHealth?
    var healthAt: LabMs?
    var next: LabAdminNext?
    var requests: [LabAdminCare]?
}

struct LabAdminHistoryAbout: Codable, Equatable {
    var lab: String?
    var from: String?
    var name: String?
    var person: String?
    var role: String?
    var laptop: String?
    var laptops: [String]?
    var verb: String?
    var result: String?
    var reason: String?
    var request: String?
    /// Scheduled and given bookings: their times.
    var days: [LabSlot]?
    var fromName: String?
    /// A changed booking: what it was before.
    var wasLaptops: [String]?
    var wasDays: [LabSlot]?
}

struct LabAdminHistoryItem: Codable, Equatable {
    var at: LabMs
    var who: String?
    var what: String
    var about: LabAdminHistoryAbout?
}

struct LabAdminHistoryPage: Codable, Equatable {
    var items: [LabAdminHistoryItem]
    var next: LabMs?
}

struct LabAdminRequests: Decodable, Equatable { var requests: [LabAdminRequest] }
struct LabAdminCalendar: Decodable, Equatable { var bookings: [LabAdminBooking] }
struct LabAdminPeople: Decodable, Equatable { var people: [LabPerson] }
struct LabAdminUpdatedAll: Decodable, Equatable {
    struct One: Decodable, Equatable { var laptop: String }
    var asked: [One]
}

/// What scheduling or giving a booking did.
/// One time in the way of Schedule or Change, with the booking that has it. The shared client's `LabTakenSlot` drops `held`.
struct LabAdminTaken: Decodable, Equatable {
    struct Held: Decodable, Equatable {
        var name: String?
        var email: String
        var starts: LabMs
        var ends: LabMs
        var who: String { LabAdminRules.person(name, email) }
    }
    var laptop: String?
    var starts: LabMs
    var ends: LabMs
    var held: Held?
}

struct LabAdminBookFailure: Error, Equatable {
    var error: LabLabsError
    var taken: [LabAdminTaken] = []
}

struct LabAdminScheduled: Decodable, Equatable {
    var request: String
    var email: String
    /// "" for somebody the lab does not know.
    var name: String?
    var mail: String?
}

struct LabAdminApproval: Decodable, Equatable {
    struct Held: Decodable, Equatable { var laptop: String }
    struct NotHeld: Decodable, Equatable {
        var laptop: String
        var taken: [LabSlot]?
    }
    var held: [Held]
    var notHeld: [NotHeld]?
    var mail: String?
}

extension LabPerson {
    var who: String { LabAdminRules.person(name, email) }
}

struct LabAdminUsing: Codable, Equatable {
    var name: String?
    var email: String
    var mine: Bool?
}

//
//  LabLabsModels.swift
//
//  What `/api/labs` answers (server/lab/API-labs.md): labs, membership, laptops as everybody sees them, bookings and access
//  requests. Times are milliseconds since 1970; ids are 32 hex characters. Admin answers live with Admin. Foundation only.
//
import Foundation

/// A role in a lab; `""` from the server is `none`.
enum LabRole: String, Decodable, Equatable {
    case owner, admin, host, none = ""
    init(from decoder: Decoder) throws {
        self = LabRole(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .none
    }
    var isAdmin: Bool { self == .owner || self == .admin }
}

/// A lab laptop as everybody in the company sees it: never who uses it.
struct LabOrgLaptop: Decodable, Equatable, Identifiable {
    enum State: String, Decodable, Equatable {
        case free, inUse = "in_use", notReady = "not_ready"
        init(from decoder: Decoder) throws {
            self = State(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .notReady
        }
    }
    var laptop: String
    var name: String
    var kind: String
    var state: State
    /// When the bookings running now end, else 0.
    var freeAt: Double
    /// I may use it now.
    var allowed: Bool
    /// The permissions it does not have, while it is online (API-labs.md, `missing`). Nothing starts on it.
    var missing: [String]? = nil
    var onBattery: Bool? = nil
    /// It said it is going to sleep and has not been back (API-labs.md, `asleep`). Nothing starts on it.
    var asleep: Bool? = nil
    /// Its id on the network, said to the Mac app only (CR53).
    var bonjour: String? = nil
    var id: String { laptop }
}

/// A lab, as `GET /api/labs` lists it.
struct LabOrg: Decodable, Equatable, Identifiable {
    var place: String
    var name: String
    var role: LabRole
    /// `admin`, `owner` or none.
    var offered: LabRole
    /// For a host, the end of the last booking they hold; else 0.
    var until: Double
    var laptops: [LabOrgLaptop]
    var id: String { place }
}

struct LabOffer: Decodable, Equatable, Identifiable {
    var place: String
    var name: String
    var role: LabRole
    var by: String
    var id: String { place }
}

struct LabOrgs: Decodable, Equatable {
    struct Me: Decodable, Equatable { var email: String; var name: String }
    var me: Me
    var labs: [LabOrg]
    var offers: [LabOffer]
}

/// A renamed lab.
struct LabOrgName: Decodable, Equatable {
    var place: String
    var name: String
}

/// One laptop's time: a row of a request.
struct LabBookingRow: Decodable, Equatable, Identifiable {
    enum State: String, Decodable, Equatable {
        case asked, held, declined, unknown
        init(from decoder: Decoder) throws {
            self = State(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .unknown
        }
    }
    var booking: String
    var laptop: String
    var laptopName: String?
    var starts: Double
    var ends: Double
    /// Absent in a new request's answer, which says it once.
    var state: State?
    /// The owner or an admin who made this booking for its person (LA8).
    var scheduledBy: String? = nil
    var scheduledByName: String? = nil
    var id: String { booking }
}

/// What asking for, or booking, laptops did.
struct LabAskAnswer: Decodable, Equatable {
    var request: String
    /// `held`: the time is yours. `asked`: an admin decides.
    var state: LabBookingRow.State
    var rows: [LabBookingRow]
    /// `sent` or `not_sent`; absent when there was nobody to mail.
    var mail: String?
}

struct LabRequestOfMine: Decodable, Equatable, Identifiable {
    var request: String
    var about: String
    var rows: [LabBookingRow]
    var id: String { request }
}

struct LabMine: Decodable, Equatable { var requests: [LabRequestOfMine] }

/// A time: asked for, or in the way.
struct LabSlot: Codable, Equatable {
    var starts: Double
    var ends: Double
}

struct LabTakenSlot: Decodable, Equatable {
    var laptop: String?
    var starts: Double
    var ends: Double
}

/// A person of a lab (`/people`).
struct LabPerson: Decodable, Equatable, Identifiable {
    var email: String
    var name: String
    var role: LabRole
    var offered: LabRole
    var laptops: [String]
    var until: Double
    var active: Bool
    var signedIn: Bool
    /// A host's running booking, else their soonest (LA9).
    var next: LabHostNext? = nil
    var id: String { email }
}

/// The booking a host is listed with, in the shape `give`, `change` and cancel need.
struct LabHostNext: Decodable, Equatable {
    var request: String
    var booking: String
    var laptop: String
    var starts: Double
    var ends: Double
    var running: Bool
    var state: String
    var about: String?
    var scheduledBy: String?
    var scheduledByName: String?
    var whole: LabAdminWhole?
}

struct LabPersonAnswer: Decodable, Equatable {
    var person: LabPerson
    var mail: String?
}

/// A code typed for a laptop that has not been added yet (`/laptops` `joining`, `/laptops/claim`).
struct LabJoin: Decodable, Equatable, Identifiable {
    var join: String
    var name: String
    var kind: String
    var os: String
    /// `claimed` (waiting for the yes on the laptop) or `refused`.
    var state: String
    var expires: Double
    var id: String { join }
}

/// An answer with nothing the app needs in it (`{"ok": true}`).
struct LabDone: Decodable, Equatable { var mail: String? }

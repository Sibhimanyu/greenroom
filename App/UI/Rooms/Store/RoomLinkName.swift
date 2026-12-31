//
//  RoomLinkName.swift
//  Greenroom Rooms
//
//  A room's own simple link (plans/rooms/briefs/day-27-room-link.md): what a name may be, the words, and what the
//  "Room link" part shows. The same rule is in the pages' JS; `server/questions/test/room-names.json` is read by
//  both tests. Pure: Foundation only.
//

import Foundation

/// The name a room goes by and the address it makes. Kept with the room so it shows offline; the service is the truth.
struct RoomSimpleLink: Codable, Equatable {
    var name: String
    var url: String
}

extension SavedRoom {
    /// The room's own link while it can be given out: the web must be able to tell the service when it is open.
    var ownLink: String? { simpleLink?.url }
}

enum RoomLinkName {
    static let longest = 40
    static let shortest = 3

    /// The same as `server/questions/appsail/room-names.js`, and its list.
    static let reserved = Set(("app ask cohost css feedback home hop join mail present room rooms shared watch "
        + "api go health link phone greenroom zoho zoom admin login signin help support www about privacy terms")
        .split(separator: " ").map(String.init))

    /// What the field shows while typing: a "-" at the end stays, for the next word. A long one is not cut.
    static func typed(_ text: String) -> String {
        func unmarked(_ text: String) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }))
        }
        // Lower case can bring a mark of its own, so they are dropped again.
        let plain = unmarked(unmarked(text.decomposedStringWithCompatibilityMapping).lowercased())
        var out = ""
        for c in plain.unicodeScalars {
            if ("a"..."z").contains(c) || ("0"..."9").contains(c) { out.unicodeScalars.append(c) }
            // An apostrophe joins: "Ada\u{2019}s class" is "adas-class".
            else if c == "'" || c == "\u{2019}" { continue }
            else if !out.isEmpty && out.last != "-" { out.append("-") }
        }
        return out
    }

    /// The name as saved.
    static func clean(_ text: String) -> String {
        var out = typed(text)
        if out.hasSuffix("-") { out.removeLast() }
        return out
    }

    /// Why it can\u{2019}t be asked for, as the service\u{2019}s `why`; nil when it can.
    static func problem(_ name: String) -> String? {
        if name.count < shortest { return "short" }
        if name.count > longest { return "long" }
        if !name.contains(where: { $0.isLetter }) { return "letters" }
        return reserved.contains(name) ? "reserved" : nil
    }

    // MARK: Words

    static let heading = "Short link"
    static let line = "Easy to say and type, and the same every time this room opens."
    static let signIn = "Sign in to give this room a short link."
    static let checking = "Looking\u{2026}"
    static let free = "Free"
    static let moves = "Another room of yours has it. It moves here."
    static let tryThese = "Try one of these:"
    static let notNow = "Can\u{2019}t reach Greenroom. Try again."
    static let create = "Create short link"
    static let copy = "Copy"
    static let copied = "Copied"
    static let change = "Change short link"
    static let choose = "Make a short link"
    static let changeLine = "Links you gave before keep working."
    static let older = "Also works"
    static let remove = "Remove link"
    static let keep = "Cancel"

    static func why(_ word: String?) -> String {
        switch word {
        case "taken": return "Taken"
        case "reserved": return "Kept for Greenroom"
        case "short": return "At least 3 characters"
        case "long": return "40 characters at most"
        case "letters": return "Add a letter"
        default: return notNow
        }
    }

    /// The address as read: without "https://".
    static func shown(_ url: String) -> String { url.replacingOccurrences(of: "https://", with: "") }

    /// An address nobody would read out is only its end.
    static func brief(_ link: RoomSimpleLink) -> String {
        let whole = shown(link.url)
        return whole.count <= longest ? whole : link.name
    }
    /// What comes before the name while it is typed; nil when it is too long to help.
    static func lead(_ base: String) -> String? { base.count <= 26 ? base : nil }
}

/// What the "Room link" part of one room shows.
struct RoomNamePage: Equatable {
    enum Answer: Equatable {
        case nothing, checking
        /// `moves`: another of your rooms has it now.
        case free(moves: Bool = false)
        /// Why not, and free names to offer.
        case not(String, offers: [String] = [])
    }

    enum Show: Equatable {
        case signedOut
        /// The name is being chosen.
        case choosing(draft: String, Answer)
        case made(url: String)
    }

    var show: Show
    /// What comes before the name.
    var base = "greenroom.onslate.in/"
    /// A press is on its way.
    var busy = false
    var copied = false
    /// Changing a link there is: it can be left as it was.
    var changing = false
    /// Names the room went by before, which still work.
    var older: [String] = []

    /// Create is there for every name that may yet be had: only one that is known not to be has none.
    var offersCreate: Bool {
        guard !busy, case .choosing(let draft, let answer) = show, !draft.isEmpty else { return false }
        switch answer {
        case .free, .checking: return true
        case .not(let why, _): return why == RoomLinkName.notNow
        case .nothing: return false
        }
    }

    /// There is something to do on it: signing in, or a name to choose.
    var isOpen: Bool { if case .made = show { return false } else { return true } }
}

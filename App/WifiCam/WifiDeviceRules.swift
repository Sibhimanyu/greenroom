//
//  WifiDeviceRules.swift
//  Greenroom
//
//  Remembered phone and browser cameras (docs/specs/studio-recording.md, R47). A device is PAIRED by its first hello
//  (with the one-time code from the QR) and stays in the list until the owner removes it. `WifiDeviceBook` is the
//  connection state machine: who is paired, who has the one live socket, and what to do with a hello (accept, refuse,
//  or tell it another phone is the camera). The server owns a book on its queue and acts on the answers; the model
//  turns the book into `WifiDeviceRow`s (Connected / Ready / Not connected) that every camera list shows, and the
//  log lines are the difference between two row lists. Foundation only (with Camera2Rules); the tests compile this
//  file as it is.
//

import Foundation

enum WifiDeviceKind: String, Codable, Equatable {
    case phone, browser
}

/// R47.1: what is remembered about a device. `device` is the label its page sent ("iPhone", "Android", "Chrome").
struct WifiPairedDevice: Codable, Equatable, Identifiable {
    var id: String
    var device: String
    var kind: WifiDeviceKind
    /// Seconds since 1970 of the last hello or goodbye; 0 when unknown.
    var lastSeen: Double = 0
}

/// R47.1: the three words a device row can say.
enum WifiLink: Equatable {
    case notConnected, ready, connected

    var title: String {
        switch self {
        case .notConnected: return "Not connected"
        case .ready: return "Ready"
        case .connected: return "Connected"
        }
    }
}

/// R47.2: one device as every camera list shows it.
struct WifiDeviceRow: Equatable, Identifiable {
    /// The device's own id (from its page).
    var id: String
    /// The camera id the slots and lists use (`Camera2Rules.wifiDeviceUID`).
    var uid: String
    var name: String
    var kind: WifiDeviceKind
    var link: WifiLink
}

/// R47: the pairing and connection state machine. Pure: the server feeds it events and does what it answers.
struct WifiDeviceBook: Equatable {

    struct Live: Equatable {
        /// The socket (the server's serial for the connection).
        var conn: Int
        var deviceID: String
        /// The page went to the background (phone locked): it is Ready, not gone (R47.7).
        var away = false
        /// Seconds (any steady clock) when the last frame came in.
        var lastFrame: Double?

        func isSending(now: Double) -> Bool {
            guard !away, let lastFrame else { return false }
            return now - lastFrame < WifiDeviceRules.sendingWindow
        }
    }

    private(set) var devices: [WifiPairedDevice]
    /// Removed this run: a page that comes back without the code is told so instead of "not paired" (R47.4).
    private(set) var removed: Set<String> = []
    private(set) var live: Live?
    /// R57.1: set by the last `hello` when a NEW pairing replaced an older entry of the same device (same label, not connected).
    private(set) var lastMerge: Merge?
    /// Greenroom Rooms: a phone is in the lists only while it is here. It stays paired (and comes back by itself) until it
    /// is forgotten; one that stopped or did not come back leaves the picture (`leave`). An id that is not known is
    /// refused as removed until the code is scanned.
    var onlyWhileHere = false
    /// Rooms: paired phones that left the picture while the server ran: stopped, not back in time, or removed from the room.
    private(set) var left: Set<String> = []
    /// Rooms: the phones that are being waited for (`PhoneLeaving`).
    private(set) var leaving = PhoneLeaving()
    /// Rooms: away phones whose picture has been let go.
    private(set) var letGo: Set<String> = []

    /// The devices the camera lists show.
    var listed: [WifiPairedDevice] {
        onlyWhileHere ? devices.filter { $0.id == live?.deviceID && !letGo.contains($0.id) } : devices
    }

    /// Rooms: paired, and not gone: here, waited for, or not seen yet. A room that names it keeps it as its camera.
    func holds(id: String) -> Bool { devices.contains { $0.id == id } && !left.contains(id) }

    /// Rooms: which pictures are let go now, and which phones are not back in time and are to be removed.
    mutating func followLeaving(now: Double) -> [String] {
        if let current = live, leaving.letsGo(current.deviceID, lastFrame: current.lastFrame, now: now) {
            letGo.insert(current.deviceID)
        }
        return leaving.overdue(now: now)
    }

    private mutating func settle(_ id: String) {
        leaving.settle(id)
        letGo.remove(id)
        left.remove(id)
    }

    /// Rooms: the phone leaves the picture and stays paired. Its socket, if it has one, is left alone: an away phone
    /// that wakes on it is back by itself.
    mutating func leave(id: String) {
        guard devices.contains(where: { $0.id == id }) else { return }
        leaving.settle(id)
        left.insert(id)
        if live?.deviceID == id { letGo.insert(id) } else { letGo.remove(id) }
    }

    /// Rooms, "Remove from the room": it leaves, stays paired, and is refused until the code is scanned again (or the
    /// app is opened again). Returns the socket to tell and close.
    mutating func sendAway(id: String) -> Int? {
        guard devices.contains(where: { $0.id == id }) else { return nil }
        leave(id: id)
        removed.insert(id)
        guard live?.deviceID == id else { return nil }
        let conn = live?.conn
        live = nil
        letGo.remove(id)
        return conn
    }

    /// Rooms, the server stopping (the room closed): nothing is waited for, and every phone stays paired.
    mutating func leaveAll() {
        leaving = PhoneLeaving()
        letGo = []
        left = []
        live = nil
    }

    struct Merge: Equatable {
        var oldID: String
        var newID: String
        var device: String
    }

    init(devices: [WifiPairedDevice] = []) { self.devices = devices }

    enum Admission: Equatable {
        /// `fresh`: a new session on this socket (the welcome goes out); false for the page's repeated hello.
        /// `replacing`: the socket of the same device that this one replaces (close it).
        case accepted(fresh: Bool, replacing: Int?)
        /// Not paired and no valid code (R47.4).
        case notPaired
        /// Removed from the Mac and no valid code (R47.4).
        case removed
        /// Another device is sending right now (R47.5); this one stays paired but is told to wait.
        case busy(otherName: String)
    }

    /// A hello arrived on `conn`. `tokenOK`: the one-time code from the QR was valid. A known device needs no code.
    mutating func hello(conn: Int, id: String?, device: String, kind: WifiDeviceKind, tokenOK: Bool, now: Double,
                        wall: Double = Date().timeIntervalSince1970) -> Admission {
        let did = (id?.isEmpty == false ? id : nil) ?? WifiDeviceRules.legacyID(device: device)
        lastMerge = nil
        // Removed from the room and still remembered: only a new scan brings it back.
        if !tokenOK, removed.contains(did) { return .removed }
        if tokenOK { removed.remove(did) }
        if let at = devices.firstIndex(where: { $0.id == did }) {
            devices[at].device = device; devices[at].kind = kind; devices[at].lastSeen = wall
        } else {
            guard tokenOK else { return onlyWhileHere || removed.contains(did) ? .removed : .notPaired }
            let fresh = WifiPairedDevice(id: did, device: device, kind: kind, lastSeen: wall)
            // R57.1: the same phone with a page that lost its id (another browser, a cleared site, a private tab) is not a
            // second phone: it takes the place of the entry with the same label that is not connected now.
            if let old = devices.firstIndex(where: { $0.device == device && $0.kind == kind && $0.id != did && live?.deviceID != $0.id }) {
                lastMerge = Merge(oldID: devices[old].id, newID: did, device: device)
                settle(devices[old].id)
                devices[old] = fresh
            } else {
                devices.append(fresh)
            }
            removed.remove(did)
        }
        settle(did)   // it is here
        if let current = live, current.conn == conn {
            live?.deviceID = did   // the page's repeated hello (it rebuilt its pipeline)
            return .accepted(fresh: false, replacing: nil)
        }
        // R47.5: the calmer way: a sender in the middle of sending is never taken over by another device.
        if let current = live, current.deviceID != did, current.isSending(now: now) {
            return .busy(otherName: devices.first { $0.id == current.deviceID }?.device ?? "Another phone")
        }
        let replacing = live?.conn
        // Another phone takes the place of one that is not sending: that one has to come back, or go.
        if onlyWhileHere, let current = live, current.deviceID != did, !left.contains(current.deviceID) { leaving.lineEnded(current.deviceID, now: now) }
        live = Live(conn: conn, deviceID: did)
        return .accepted(fresh: true, replacing: replacing)
    }

    /// A picture arrived on `conn`. True when it is the first after the device was not sending.
    @discardableResult
    mutating func frame(conn: Int, now: Double) -> Bool {
        guard live?.conn == conn else { return false }
        let was = live?.isSending(now: now) ?? false
        live?.lastFrame = now
        return !was
    }

    /// R47.7: the page went to the background (or came back).
    mutating func away(conn: Int, _ on: Bool, now: Double = 0) {
        guard let current = live, current.conn == conn else { return }
        live?.away = on
        guard onlyWhileHere else { return }
        if on { leaving.wentAway(current.deviceID, now: now) } else { settle(current.deviceID) }
    }

    /// The socket closed. Returns the device that was live on it (it stays paired, now Not connected).
    @discardableResult
    mutating func closed(conn: Int, wall: Double = Date().timeIntervalSince1970, now: Double = 0) -> String? {
        guard let current = live, current.conn == conn else { return nil }
        if left.contains(current.deviceID) { letGo.remove(current.deviceID) }
        else if onlyWhileHere { leaving.lineEnded(current.deviceID, now: now) }
        if let at = devices.firstIndex(where: { $0.id == current.deviceID }) { devices[at].lastSeen = wall }
        live = nil
        return current.deviceID
    }

    /// The server stopped: nobody is connected any more.
    mutating func dropLive() { live = nil }

    struct Removal: Equatable {
        var existed: Bool
        /// The socket to tell "removed" and close.
        var closeConn: Int?
    }

    /// R47.4: "Remove": forgotten, and refused until the code is scanned again.
    mutating func remove(id: String) -> Removal {
        guard devices.contains(where: { $0.id == id }) else { return Removal(existed: false, closeConn: nil) }
        devices.removeAll { $0.id == id }
        removed.insert(id)
        settle(id)
        var close: Int?
        if live?.deviceID == id { close = live?.conn; live = nil }
        return Removal(existed: true, closeConn: close)
    }

    /// R47.6: "Disconnect": the socket is closed with "paused"; the device stays paired. Returns the socket.
    mutating func pause(id: String) -> Int? {
        guard live?.deviceID == id else { return nil }
        let conn = live?.conn
        live = nil
        return conn
    }

    func link(of id: String, now: Double, sendingOverride: Bool? = nil) -> WifiLink {
        guard let live, live.deviceID == id else { return .notConnected }
        return (sendingOverride ?? live.isSending(now: now)) ? .connected : .ready
    }
}

enum WifiDeviceRules {

    /// A picture in the last two seconds is "sending" (the same window as R42.2's staleness).
    static let sendingWindow: Double = 2
    /// R47.7: quiet seconds before the Mac lets go of a socket (the page pings every 5 s) ...
    static let silenceLimit: Double = 10
    /// ... and when the page said it went to the background (iOS stops its timers): it is let go later.
    static let awaySilenceLimit: Double = 90
    static func silenceLimit(away: Bool) -> Double { away ? awaySilenceLimit : silenceLimit }
    /// A socket that never says hello is let go after this many seconds.
    static let helloDeadline: Double = 5
    /// R47.3, R47.8: the server keeps listening this long after the pairing sheet closes with nothing paired, so a phone
    /// that has just scanned is not cut off in the middle of saying hello.
    static let stopGrace: Double = 20

    /// R47.1: a page without a device id (an older page) is remembered by its label.
    static func legacyID(device: String) -> String {
        "legacy-" + device.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// R47.1: "iPhone (Wi-Fi)" for a phone; "Chrome browser camera" for a browser.
    static func cardName(device: String, kind: WifiDeviceKind) -> String {
        switch kind {
        case .phone: return WifiCamWire.cardName(device: device)
        case .browser:
            let d = device.trimmingCharacters(in: .whitespacesAndNewlines)
            return d.isEmpty || d.lowercased() == "browser" ? "Browser camera" : "\(d) browser camera"
        }
    }

    /// R47.1, R47.2: the rows for the lists, in the order paired. Two devices with one name are told apart ("…  (2)").
    static func rows(book: WifiDeviceBook, now: Double, sending: Bool) -> [WifiDeviceRow] {
        var seen: [String: Int] = [:]
        return book.listed.map { d in
            let base = cardName(device: d.device, kind: d.kind)
            let n = (seen[base] ?? 0) + 1
            seen[base] = n
            return WifiDeviceRow(id: d.id, uid: Camera2Rules.wifiDeviceUID(d.id), name: n == 1 ? base : "\(base) (\(n))",
                                 kind: d.kind, link: book.link(of: d.id, now: now, sendingOverride: sending))
        }
    }

    /// The camera id of the device that has the live socket, if any.
    static func liveUID(_ rows: [WifiDeviceRow]) -> String? { rows.first { $0.link != .notConnected }?.uid }

    /// R47.2: one log line per change between two row lists ("Wifi camera: <name> connected / sending / stopped / gone /
    /// removed / paired"). `ready` is the socket open with no picture yet; `sending` the pictures coming.
    static func transitions(old: [WifiDeviceRow], new: [WifiDeviceRow]) -> [String] {
        var out: [String] = []
        for row in new {
            guard let before = old.first(where: { $0.id == row.id }) else {
                out.append("\(row.name) paired")
                if row.link != .notConnected { out.append("\(row.name) connected") }
                if row.link == .connected { out.append("\(row.name) sending") }
                continue
            }
            switch (before.link, row.link) {
            case (.notConnected, .ready): out.append("\(row.name) connected")
            case (.notConnected, .connected): out += ["\(row.name) connected", "\(row.name) sending"]
            case (.ready, .connected): out.append("\(row.name) sending")
            case (.connected, .ready): out.append("\(row.name) stopped")
            case (.ready, .notConnected), (.connected, .notConnected): out.append("\(row.name) gone")
            default: break
            }
        }
        for gone in old where !new.contains(where: { $0.id == gone.id }) { out.append("\(gone.name) removed") }
        return out
    }

    /// R47.1: a saved choice as a camera list shows it: the row's state in a word, nothing for a Mac camera.
    static func detail(for link: WifiLink) -> String { link.title }

    /// R47.4: the words of the confirmation.
    static func removeMenuTitle(kind: WifiDeviceKind) -> String { kind == .phone ? "Remove this phone\u{2026}" : "Remove this browser\u{2026}" }
    static func removeConfirmTitle(name: String) -> String { "Remove \(name)?" }
    static let removeConfirmMessage = "It is forgotten here, and its page stops. To use it again, scan the code again."
    static let removeConfirmButton = "Remove"

    /// R47.6: "Disconnect" keeps the device paired.
    static let disconnectTitle = "Disconnect"

    /// R47.8: the camera choice of an older build ("greenroom.wifi-phone") moves to the device that is there now: the
    /// live one, else the most recently seen. Anything else is returned as it is.
    static func migratedUID(_ saved: String, rows: [WifiDeviceRow], devices: [WifiPairedDevice]) -> String {
        guard saved == Camera2Rules.wifiPhoneUID else { return saved }
        if let live = liveUID(rows) { return live }
        guard let latest = devices.max(by: { $0.lastSeen < $1.lastSeen }) else { return saved }
        return Camera2Rules.wifiDeviceUID(latest.id)
    }

    /// R47.3: whether the server listens: a device is paired, the sheet is open, or a choice points at a phone.
    static func shouldListen(paired: Int, pairing: Bool, savedPhoneChoice: Bool) -> Bool {
        paired > 0 || pairing || savedPhoneChoice
    }

    /// The pairing sheet closes by itself when a device is added while it is open (R39.3, R47.1).
    static func addedWhileOpen(idsAtOpen: Set<String>, idsNow: [String]) -> Bool {
        idsNow.contains { !idsAtOpen.contains($0) }
    }

    // MARK: One phone, paired twice (R57.1)

    /// What the one-time cleanup decided about the saved list.
    struct DuplicateCleanup: Equatable {
        var devices: [WifiPairedDevice]
        /// The ids dropped, with the id that stays in their place.
        var merged: [(old: String, keeper: String, device: String)]
        static func == (a: DuplicateCleanup, b: DuplicateCleanup) -> Bool {
            a.devices == b.devices && a.merged.map { [$0.old, $0.keeper, $0.device] } == b.merged.map { [$0.old, $0.keeper, $0.device] }
        }
    }

    /// R57.1: the same label and kind more than once is one phone paired twice. In each such group the entries a slot uses stay;
    /// with none in a slot the most recently seen stays. Any other entry that is OLDER than the one that stays goes. Entries
    /// that are in a slot are never touched (two real phones in two slots stay two).
    static func mergeDuplicates(_ devices: [WifiPairedDevice], slotIDs: Set<String>) -> DuplicateCleanup {
        var drop = Set<String>(); var merged: [(old: String, keeper: String, device: String)] = []
        var groups: [String: [WifiPairedDevice]] = [:]
        for d in devices { groups["\(d.kind.rawValue)|\(d.device)", default: []].append(d) }
        for (_, g) in groups where g.count > 1 {
            let slotted = g.filter { slotIDs.contains($0.id) }
            let keepers = slotted.isEmpty ? [g.max { $0.lastSeen < $1.lastSeen }!] : slotted
            let keeper = keepers.max { $0.lastSeen < $1.lastSeen }!
            for d in g where !keepers.contains(where: { $0.id == d.id }) && d.lastSeen <= keeper.lastSeen {
                drop.insert(d.id); merged.append((d.id, keeper.id, d.device))
            }
        }
        return DuplicateCleanup(devices: devices.filter { !drop.contains($0.id) }, merged: merged)
    }

    // MARK: Saving

    static func encode(_ devices: [WifiPairedDevice]) -> Data? { try? JSONEncoder().encode(devices) }

    static func decode(_ data: Data?) -> [WifiPairedDevice] {
        guard let data, let list = try? JSONDecoder().decode([WifiPairedDevice].self, from: data) else { return [] }
        var seen = Set<String>()
        return list.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }
}

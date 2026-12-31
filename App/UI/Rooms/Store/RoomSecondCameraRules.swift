//
//  RoomSecondCameraRules.swift
//  Greenroom Rooms
//
//  The room owner's second camera (plans/rooms/briefs/day-26-second-camera.md): in the room it is one more tile with
//  its own name; on the call, which takes one picture per person, both cameras go out as one. Foundation only.
//

import Foundation

/// What people on the call see while there are two cameras.
enum RoomCallCameras: String, CaseIterable, Equatable {
    case sideBySide, corner, firstOnly

    /// The one line to change for another default (not yet confirmed by the owner).
    static let usual: RoomCallCameras = .sideBySide

    static let heading = "People on the call see"

    init(kept: String?) { self = kept.flatMap(RoomCallCameras.init(rawValue:)) ?? .usual }

    var title: String {
        switch self {
        case .sideBySide: return "Side by side"
        case .corner: return "In the corner"
        case .firstOnly: return "First camera only"
        }
    }

    /// The same as a segment, a third of a menu wide.
    var short: String {
        switch self {
        case .sideBySide: return "Side by side"
        case .corner: return "Corner"
        case .firstOnly: return "First only"
        }
    }
}

/// What the open room asks for.
struct RoomSecondPick: Equatable {
    var uid = ""
    var call = RoomCallCameras.usual
}

/// A phone that scanned the code on this Mac and has just come in. `remembered`: it came back by itself.
struct RoomPhoneArrival: Equatable {
    var uid: String
    var name: String
    var remembered = false

    /// It is the second camera at once. One back by itself only takes an empty place or its own.
    func mayTake(kept: String?) -> Bool { !remembered || (kept ?? "").isEmpty || kept == uid }
}

/// What the second camera that counts has to show.
enum RoomSecondPicture: Equatable { case coming, there, unusable }

/// The room\u{2019}s look at it, twice a second.
struct RoomSecondWatch: Equatable {
    /// How often one that would not open is tried again.
    static let retryEvery: TimeInterval = 4
    /// How long an open one may be without a picture before that is said.
    static let patience: TimeInterval = 3

    private(set) var uid: String?
    private(set) var picture = RoomSecondPicture.coming
    private var without: TimeInterval?
    private var tried: TimeInterval?
    /// The camera whose picture is here, nil while there is none. Another camera can go straight from one to the next.
    var shows: String? { picture == .there ? uid : nil }

    /// `uid` is the camera that counts. True: try to open it again now.
    mutating func step(uid: String?, open: Bool, hasPicture: Bool, now: TimeInterval) -> Bool {
        if uid != self.uid { self = RoomSecondWatch(); self.uid = uid }
        guard uid != nil else { return false }
        guard open else {
            // It would not open: said at once. The try that just failed counts as the first.
            picture = .unusable
            without = nil
            guard let at = tried else { tried = now; return false }
            guard now - at >= Self.retryEvery else { return false }
            tried = now
            return true
        }
        tried = nil
        if hasPicture {
            picture = .there
            without = nil
        } else {
            // What was said stays until a picture is here.
            let since = without ?? now
            without = since
            if now - since >= Self.patience { picture = .unusable }
        }
        return false
    }
}

/// The engine\u{2019}s side of it, without the engine: what the open room asks for, and what counts now
/// (`CoordinatorController+RoomSecondCamera.swift`). Here so that the random walk runs the same rules.
struct RoomSecondState: Equatable {
    var pick = RoomSecondPick()
    /// The one last acted on.
    var shown: String?
    /// Whether it has a picture, and when to try to open it again.
    var watch = RoomSecondWatch()

    /// Whether `uid` has been seen to have one.
    func hasPicture(_ uid: String?) -> Bool { uid != nil && watch.shows == uid }

    /// The camera that counts now: in an open room, with your camera on, here, and not the first one.
    func uid(owns: Bool, cameraOff: Bool, available: [String], liveWifi: Set<String>, main: String?) -> String? {
        let uid = pick.uid
        guard owns, !uid.isEmpty, !cameraOff, available.contains(uid),
              !Camera2Rules.isWifiPhone(uid) || liveWifi.contains(uid), uid != main else { return nil }
        return uid
    }

    /// What the call\u{2019}s one picture does while there are two (`there`); nil is the first alone.
    func arrangement(there: Bool) -> CameraArrangement? {
        guard there else { return nil }
        switch pick.call {
        case .sideBySide: return .sideBySide
        case .corner: return .corner
        case .firstOnly: return nil
        }
    }

    /// "First camera only" while there are two: nothing that goes to the call may hold the second.
    func keepsFromCall(there: Bool) -> Bool { there && pick.call == .firstOnly }

    /// True when the choice changed.
    mutating func take(_ uid: String?, call: RoomCallCameras) -> Bool {
        let next = RoomSecondPick(uid: uid ?? "", call: call)
        defer { pick = next }
        return next != pick
    }

    /// True when what counts has to be acted on.
    mutating func act(on now: String?, force: Bool) -> Bool {
        guard force || now != shown else { return false }
        shown = now
        return true
    }
}

/// The second camera as the room's screens draw it.
struct RoomSecondCamera: Equatable {
    /// What it can be: every camera and connected phone but the first.
    var choices: [RoomDeviceChoice] = []
    /// What the room keeps; nil is Off.
    var chosen: String? = nil
    var name = ""
    /// It is here now, so it has a tile (while your camera is on).
    var isThere = false
    /// Here, and it will not open or sends nothing (another app may hold it).
    var isBusy = false
    /// A phone that dropped and is waited for: nothing is said of it.
    var isReturning = false
    var call = RoomCallCameras.usual

    var waiting: String? {
        guard chosen != nil, !isReturning else { return nil }
        if !isThere { return "Waiting for \(name)" }
        return isBusy ? "\(name) can\u{2019}t be used right now" : nil
    }
}

enum RoomSecondCameraRules {
    /// Its row in the room's people, when it is a camera and not a phone already listed.
    static let person = "second-camera"
    static let heading = "Second camera"
    static let off = "Off"
    static let phone = "Use a phone"
    static let scanTitle = "Scan to use your phone as the second camera"
    static let unknown = "the second camera"
    /// What its microphone\u{2019}s own voice file is called, wherever a recording lists its voices.
    static func trackName(_ device: String) -> String { "\(heading), \(device)" }

    static func state(kept: String?, keptName: String?, callKept: String?, cameras: [RoomDeviceChoice],
                      away: [RoomDeviceChoice], first: String?) -> RoomSecondCamera {
        var out = RoomSecondCamera()
        out.call = RoomCallCameras(kept: callKept)
        // Kept, but it is the first camera just now: one camera cannot be both, and it is not away. Off until the first changes.
        out.chosen = kept.flatMap { $0.isEmpty || $0 == first ? nil : $0 }
        out.choices = cameras.filter { $0.id != first }.map {
            RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == out.chosen)
        }
        guard let uid = out.chosen else { return out }
        out.isThere = out.choices.contains { $0.id == uid }
        out.name = (cameras + away).first { $0.id == uid }?.name ?? keptName ?? unknown
        return out
    }

    /// One camera cannot be both: taken as the first, it is no longer the second.
    static func chooseFirst(_ uid: String?, _ setup: inout RoomSetup?) {
        guard let uid, setup?.secondCamera == uid else { return }
        setup?.secondCamera = nil
        setup?.secondCameraName = nil
    }
}

/// A phone asked for from the camera\u{2019}s menu or the second camera\u{2019}s choices: the one that then connects becomes
/// the second camera. It stops waiting when the sheet closes with nothing added.
struct RoomPhoneForSecond: Equatable {
    var room: UUID
    /// The phones paired, and connected, when it was asked for.
    var paired: Set<String>
    var connected: Set<String>
    var sheetSeen = false

    enum Step: Equatable { case wait, drop, take(String) }

    mutating func step(paired now: [String], connected live: [String], sheetOpen: Bool) -> Step {
        if sheetOpen { sheetSeen = true }
        // Once the sheet is gone only a newly added phone counts: an old one coming back was added elsewhere.
        if let uid = live.first(where: { !connected.contains($0) && (sheetOpen || !paired.contains($0)) }) { return .take(uid) }
        return sheetSeen && !sheetOpen && paired.isSuperset(of: now) ? .drop : .wait
    }
}

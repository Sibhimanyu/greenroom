//
//  PhoneCameraRules.swift
//  Greenroom
//
//  A phone added in Settings > Devices is a normal camera (docs/specs/studio-recording.md, R42): it can be the main
//  camera, the second camera, or neither, from Devices or from Home's Camera pop-out. These are the pure decisions:
//  where a decoded picture goes, when it is too old to show, what is said when the phone drops while it is the main
//  camera and when it returns, and what Home's camera lists show (R42.3, R42.6). Foundation only (with
//  CameraSourceRules and Camera2Rules); the tests compile this file as it is.
//

import Foundation

enum PhoneCameraRules {

    /// R42.2: a picture older than this no longer counts (the meeting must not freeze on a stale frame). Same as R34.4.
    static let staleAfter: TimeInterval = 2

    static func isFresh(age: TimeInterval?) -> Bool { age.map { $0 < staleAfter } ?? false }

    /// R42.2: where a decoded picture goes. The main camera feeds the Stage; the second camera feeds the program's
    /// second-camera input (R39). A phone never fills both slots (R42.4), so main wins if both were ever saved.
    enum Route: Equatable { case stage, secondCamera, nobody }

    static func route(mainIsPhone: Bool, secondIsPhone: Bool) -> Route {
        if mainIsPhone { return .stage }
        return secondIsPhone ? .secondCamera : .nobody
    }

    /// R42.2: the saved main camera is the first entry of the camera list.
    static func isSavedMain(_ chosen: [String]) -> Bool { Camera2Rules.isWifiPhone(chosen.first) }

    /// R42.2: the phone's "inUse" message: on while the Stage films it as the main camera, or the recording or the
    /// meeting draws it as the second camera; never while no phone is connected.
    static func inUse(mainInUse: Bool, secondNeeded: Bool, connected: Bool) -> Bool {
        connected && (mainInUse || secondNeeded)
    }

    // MARK: Trivial states (R42.4)

    enum MainChange: Equatable { case none, lost, back }

    /// R42.4: the phone is the saved main camera and it connected or went. Falls back to the next camera that is there
    /// (the Mac's own) while it is away and returns by itself when it reconnects; one short line each way.
    static func mainChange(phoneIsSavedMain: Bool, wasConnected: Bool, isConnected: Bool) -> MainChange {
        guard phoneIsSavedMain, wasConnected != isConnected else { return .none }
        return isConnected ? .back : .lost
    }

    static func lostMainLine(phoneName: String, fallbackName: String?) -> String {
        guard let fallbackName else { return "\(phoneName) disconnected. There is no other camera, so the meeting has no picture of you until it connects again." }
        return "\(phoneName) disconnected. Using \(fallbackName) until it connects again."
    }

    static func backMainLine(phoneName: String) -> String { "\(phoneName) is connected and is your main camera again." }

    /// R42.4, R47.5: the pairing sheet says it once.
    static let oneAtATimeLine = "One phone sends at a time. A second phone waits until the first one stops."

    // MARK: Home's camera lists (R42.3, R42.6)

    struct ListRow: Equatable, Identifiable {
        let id: String
        let name: String
        let kind: CameraSourceKind?
        let selected: Bool
    }

    /// R42.6: the main camera list: every camera, the chosen one too (checked), the paired phone last.
    static func mainRows(_ sources: [CameraSource], main: String?) -> [ListRow] {
        sources.map { ListRow(id: $0.id, name: $0.name, kind: $0.kind, selected: $0.id == main) }
    }

    /// R42.6: the facing switch needs somewhere to cut to: two cameras that are devices on this Mac.
    static func showsFacingSwitch(sources: [CameraSource]) -> Bool { sources.filter { $0.kind.isDevice }.count >= 2 }

    /// R42.7, R45.2: Home's camera lists leave out Desk View cameras (owner, 2026-12-13), unless one is in use, so the
    /// tick is never lost. Settings > Devices still lists them.
    static func quickList(_ sources: [CameraSource], inUse: Set<String>) -> [CameraSource] {
        sources.filter { $0.kind != .deskView || inUse.contains($0.id) }
    }

    /// R42.7: Home's camera pop-out ends with "+ Add a phone" while no phone is connected (one phone at a time; a
    /// connected phone is already a row in the list).
    static func homeOffersAddPhone(phoneConnected: Bool) -> Bool { !phoneConnected }
}

/// R49.5: which camera is in use RIGHT NOW, so Home's chip, the pop-out's header, its tick and its one quiet line agree.
/// A paired phone or browser is a camera only while it is connected (Ready or Connected). If the saved choice is one that is
/// away, the stand-in (the Mac's own camera, else the first connected one) is in use and one line says so; the saved choice
/// is kept, so the phone takes over again by itself when it connects (R42.4). Settings > Devices still lists every
/// paired device with its state (R47).
enum CameraInUseRules {
    struct Result: Equatable {
        /// The camera in use now; nil with no camera at all.
        var id: String?
        var name: String?
        /// The quiet line when the saved choice is a phone that is away; nil otherwise.
        var awayNote: String?
    }

    /// Home's list: everything that can be used now. A paired phone that is away is left out.
    static func listable(_ sources: [CameraSource], livePhoneIDs: Set<String>) -> [CameraSource] {
        sources.filter { $0.kind != .phoneOverWiFi || livePhoneIDs.contains($0.id) }
    }

    /// R113: `main` is `CameraSetup.main`, the ONE answer to "which camera is filming"; this only names it and says the
    /// quiet line. `saved` is the first camera of the saved list: a phone that is away there is why the stand-in films.
    static func resolve(main: String?, saved: String?, sources: [CameraSource], livePhoneIDs: Set<String>) -> Result {
        let usable = listable(sources, livePhoneIDs: livePhoneIDs)
        let found = main.flatMap { id in usable.first { $0.id == id } }
        var note: String?
        if let saved, !usable.contains(where: { $0.id == saved }),
           let away = sources.first(where: { $0.id == saved && $0.kind == .phoneOverWiFi }) {
            note = found.map { "\(away.name) isn\u{2019}t connected. Using \($0.name) until it is." } ?? "\(away.name) isn\u{2019}t connected."
        }
        return Result(id: found?.id, name: found?.name, awayNote: note)
    }
}


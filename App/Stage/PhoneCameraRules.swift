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

    /// R42.6: the second camera list: "None" first, then every camera except the one that is the main camera.
    static func secondRows(_ sources: [CameraSource], main: String?, second: String?) -> [ListRow] {
        let none = ListRow(id: "", name: "None", kind: nil, selected: (second ?? "").isEmpty)
        return [none] + sources.filter { $0.id != main }.map { ListRow(id: $0.id, name: $0.name, kind: $0.kind, selected: $0.id == second) }
    }

    /// R42.6: with one camera there is no Second camera section at all (unless one is saved and missing).
    static func showsSecondSection(sources: [CameraSource], main: String?, savedSecond: String) -> Bool {
        sources.contains { $0.id != main } || !savedSecond.isEmpty
    }

    /// R42.6: Home has no "The meeting sees" row. One quiet line, only when the meeting does not see the plain main
    /// camera (a saved camera-only look); nothing otherwise. The choice itself is made in Settings > Studio.
    static func meetingSeesLine(lookName: String?) -> String? {
        lookName.map { "The meeting sees: \($0) \u{00B7} Change in Settings" }
    }

    /// R42.6: the facing switch needs somewhere to cut to: two cameras that are devices on this Mac.
    static func showsFacingSwitch(sources: [CameraSource]) -> Bool { sources.filter { $0.kind.isDevice }.count >= 2 }

    /// R42.7: Home's quick camera list leaves out Desk View cameras (owner, 2026-12-13), unless one is in use, so the
    /// tick is never lost. Settings > Devices still lists them.
    static func quickList(_ sources: [CameraSource], inUse: Set<String>) -> [CameraSource] {
        sources.filter { $0.kind != .deskView || inUse.contains($0.id) }
    }

    /// R42.7: Home's camera pop-out ends with "+ Add a phone" while no phone is connected (one phone at a time; a
    /// connected phone is already a row in the list).
    static func homeOffersAddPhone(phoneConnected: Bool) -> Bool { !phoneConnected }
}

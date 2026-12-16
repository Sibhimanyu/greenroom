//
//  RecordCameraRules.swift
//  Greenroom
//
//  Spec: studio-recording R81. Record mode's Camera pop-out is a plain list of camera sources, each on or off. The
//  number selected is the number of sources (none: camera off; one; two, the most Record mode lays out), and the
//  Recording tile picks the layout for that number (R77). A tap becomes the same `CameraModeRules.Change` the Meeting
//  mode's pop-out writes (Two cameras, auto-switch off), so one coordinator path applies it. The look (background,
//  is one saved setting for the camera picture (Record mode shows no Mirror, R81.4), so each selected row opens the same controls.
//  Foundation only (with CameraModeRules); the tests compile this file as it is.
//
import Foundation

enum RecordCameraRules {
    /// The most cameras one recording lays out.
    static let maxCameras = 2
    /// The reason on a camera switch that is faded because two cameras are on (the app-wide maximum).
    static let twoCamerasReason = "Two cameras at most. Turn one off first."
    static let capNote = "A recording holds up to two cameras. Turn one off to add another."
    static let stageCapNote = "The stage holds up to two cameras. Turn one off to add another."
    static func capNote(session: SessionMode) -> String { session == .stage ? stageCapNote : capNote }

    /// The cameras on, main first. Nothing with the camera off. R113: the cameras in use, not the saved second.
    static func selected(_ state: CameraModeRules.State, off: Bool) -> [String] {
        guard !off else { return [] }
        return [state.main, state.secondInUse].compactMap { $0 }.filter { !$0.isEmpty }
    }

    enum Tap: Equatable {
        case cameraOff
        case change(CameraModeRules.Change)
        /// A third camera was asked for: not taken, with the one calm line.
        case full(String)
    }

    /// R81.2: a row tapped. Off: that camera alone. Selected: turned off (the other, if any, becomes the only camera).
    /// Not selected: the second camera, or the cap line when two are already on.
    /// `hidden`: remembered cameras with no row (a phone that is away). The owner cannot see them, so they never count toward the
    /// cap or block a tap; a change made while one is remembered writes only the visible cameras, so the phone is forgotten and
    /// does not come back on at the next reconnect.
    static func tap(_ uid: String, state: CameraModeRules.State, off: Bool, hidden: Set<String> = [],
                    session: SessionMode = .record) -> Tap {
        let on = selected(state, off: off).filter { !hidden.contains($0) }
        func one(_ id: String) -> Tap {
            .change(.init(autoSwitchOn: false, cameraUIDs: [id], camera2UID: "", arrangement: nil))
        }
        if on.contains(uid) {
            guard let other = on.first(where: { $0 != uid }) else { return .cameraOff }
            return one(other)
        }
        switch on.count {
        case 0: return one(uid)
        case 1: return .change(.init(autoSwitchOn: false, cameraUIDs: [on[0]], camera2UID: uid,
                                     arrangement: state.arrangement ?? .sideBySide))
        default: return .full(capNote(session: session))
        }
    }

    // MARK: The one list (Home's Camera pop-out and the Stage console draw it)

    /// The words under a connected phone's row, before it is in the picture.
    static let phoneConnected = "Connected"

    /// A phone's name as the list shows it: "Sibhi\u{2019}s iPhone \u{00B7} Wi-Fi".
    static func phoneName(_ cardName: String) -> String {
        let tail = " (Wi-Fi)"
        return cardName.hasSuffix(tail) ? String(cardName.dropLast(tail.count)) + " \u{00B7} Wi-Fi" : cardName
    }

    /// The ONE list of camera sources a recording can take: every camera on this Mac, then every paired phone or browser that
    /// is CONNECTED right now (socket live, sending or ready to send), in the order paired. A paired phone that is away has no
    /// row: pairing and managing phones lives in "+ Add camera". Whether it was switched on is the camera choice
    /// (`CameraModeRules.State`), which this list never touches, so the phone comes back on when it reconnects. `devices` are the
    /// Mac's own cameras; any Wi-Fi entry in them is ignored (the paired list is the only truth for those, nothing shows twice).
    static func sources(devices: [CameraSource], phones: [WifiDeviceRow]) -> [CameraSource] {
        let local = devices.filter { $0.kind != .phoneOverWiFi }
        var seen = Set<String>()
        let paired = phones.filter { $0.link != .notConnected && seen.insert($0.uid).inserted }.map { row in
            CameraSource(id: row.uid, name: row.kind == .phone ? phoneName(row.name) : row.name, kind: .phoneOverWiFi,
                         detail: phoneConnected)
        }
        return local + paired
    }

    /// The row's second line: In the picture when on; else Off (a Mac camera) or Connected (a phone).
    static func detail(source: CameraSource, on: Bool) -> String {
        if on { return "In the picture" }
        return source.kind == .phoneOverWiFi ? phoneConnected : "Off"
    }

    // MARK: The look controls

    /// R81.4: a selected row offers the look controls (collapsed until opened); never with the camera off.
    static func showsLook(rowSelected: Bool, cameraOff: Bool) -> Bool { rowSelected && !cameraOff }

    /// The look is one setting, so with two cameras the controls say so.
    static func lookNote(selectedCount: Int, session: SessionMode = .record) -> String? {
        guard selectedCount > 1 else { return nil }
        return session == .stage ? "Looks apply to every camera on the stage." : "Looks apply to every camera in the recording." 
    }

    static func headerValue(selectedNames: [String]) -> String {
        switch selectedNames.count {
        case 0: return "Off"
        case 1: return selectedNames[0]
        default: return "Two cameras"
        }
    }

    static let summary = "Pick the cameras in the recording. The Recording tile picks how they are laid out."
    static let stageSummary = "Pick the cameras on the stage. The Layout tile picks how they are laid out."
    static func summary(session: SessionMode) -> String { session == .stage ? stageSummary : summary }
}

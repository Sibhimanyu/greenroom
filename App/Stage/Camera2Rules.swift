//
//  Camera2Rules.swift
//  Greenroom
//
//  Camera 2 (docs/specs/studio-recording.md, R34): a second local Mac camera (an iPhone through Continuity
//  Camera, a wifi camera app, a USB webcam) that shows beside the main camera in the recording only. These are
//  the pure decisions: which cameras the Settings picker lists, which saved choice still counts, which built-in
//  shots are offered, and when the camera has to be open. Foundation only; the tests compile this file as it is.
//

import Foundation

enum Camera2Rules {

    /// R39.1: the reserved Camera 2 choice "Phone over wifi". No AVCaptureDevice has this id; the frames come from a
    /// phone's browser over the local network (`WifiCam*`), so it is always offered and never competes with the
    /// main or switch cameras for a capture session.
    static let wifiPhoneUID = "greenroom.wifi-phone"
    /// R47.1: every paired device is its own camera id: the reserved one, a dot, the device's id. The bare reserved id is
    /// the one an older build saved; it still counts as "a phone" until it is moved (`WifiDeviceRules.migratedUID`).
    static func wifiDeviceUID(_ deviceID: String) -> String { wifiPhoneUID + "." + deviceID }
    static func isWifiPhone(_ uid: String?) -> Bool {
        guard let uid else { return false }
        return uid == wifiPhoneUID || uid.hasPrefix(wifiPhoneUID + ".")
    }
    /// The device id inside a camera id made by `wifiDeviceUID`; nil for anything else.
    static func wifiDeviceID(fromUID uid: String?) -> String? {
        guard let uid, uid.hasPrefix(wifiPhoneUID + ".") else { return nil }
        return String(uid.dropFirst(wifiPhoneUID.count + 1))
    }

    /// R34.1: one capture session per device, so Camera 2 can be neither the main camera nor any camera in the
    /// camera-switch list (the list counts only while switching is on). Order of `available` is kept.
    static func choiceIDs(available: [String], main: String?, switchList: [String], switchEnabled: Bool) -> [String] {
        var taken = Set(switchEnabled ? switchList : [])
        if let main { taken.insert(main) }
        var seen = Set<String>()
        return available.filter { !taken.contains($0) && seen.insert($0).inserted }
    }

    /// R34.1: the saved choice as it counts right now. Nothing saved, a camera that is not plugged in, or one that
    /// has since become the main camera or a switch camera, is None.
    static func effectiveUID(saved: String, available: [String], main: String?, switchList: [String],
                             switchEnabled: Bool, wifiConnected: Bool = true) -> String? {
        guard !saved.isEmpty else { return nil }
        // R39.1: a phone counts only while it is connected; the choice is kept, so it counts again when it comes back.
        // R42.4: and never while it is the main camera (one phone cannot fill both slots).
        if isWifiPhone(saved) { return wifiConnected && main != saved ? saved : nil }
        let ok = choiceIDs(available: available, main: main, switchList: switchList, switchEnabled: switchEnabled)
        return ok.contains(saved) ? saved : nil
    }

    /// R34.5: the built-in Camera 2 shots (an edited copy where the owner made one), offered only while a Camera 2
    /// is chosen.
    static func offeredBuiltIns(library: ShotLibrary, chosen: Bool) -> [ShotDesign] {
        guard chosen else { return [] }
        return ShotBuiltIns.camera2IDs.compactMap { library.design($0) }
    }

    /// R34.5: whether a shot may be cut to. A shot with a Camera 2 box needs a Camera 2 (it would only fall back
    /// to My stage otherwise).
    static func isOffered(_ shot: Shot, chosen: Bool) -> Bool { chosen || !shot.usesCamera2 }

    /// R34.6: the camera is open only while a Camera 2 is chosen and the live shot, or a shot whose preview is
    /// showing (`previewed`; empty with the panel closed), draws the camera2 role.
    static func needsCamera2(chosen: Bool, live: Shot, previewed: [Shot]) -> Bool {
        guard chosen else { return false }
        return live.usesCamera2 || previewed.contains { $0.usesCamera2 }
    }
}

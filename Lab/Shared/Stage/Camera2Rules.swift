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
}

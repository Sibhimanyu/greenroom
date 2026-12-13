//
//  CameraSourceRules.swift
//  Greenroom
//
//  Camera sources and camera slots (docs/specs/studio-recording.md, R36; GLOSSARY.md "camera source", "camera
//  slot"). A CAMERA SOURCE is anything that gives a picture: a built-in camera, an iPhone through Continuity
//  Camera, a USB camera, Desk View, and later a phone over Wi-Fi. A CAMERA SLOT is where a source is used: Camera 1
//  (the main camera) or Camera 2. Any source can fill any slot, and one source never fills both. The slots are then
//  used anywhere: the meeting camera, the recording's shots. This file is the pure part: kinds, what the list
//  shows, the pick rules and their messages. Foundation only; the tests compile this file as it is.
//

import Foundation

/// R36.1: what a camera source is. `phoneOverWiFi` is the placeholder for the Wi-Fi routing that is being built:
/// the list can hold it, and hides it until a provider exists.
enum CameraSourceKind: String, Equatable, CaseIterable {
    case builtIn, continuity, external, deskView, phoneOverWiFi

    var title: String {
        switch self {
        case .builtIn: return "Built-in camera"
        case .continuity: return "iPhone (Continuity Camera)"
        case .external: return "USB or other camera"
        case .deskView: return "Desk View"
        case .phoneOverWiFi: return "Phone over Wi-Fi"
        }
    }

    /// SF Symbol for a row.
    var symbol: String {
        switch self {
        case .builtIn: return "laptopcomputer"
        case .continuity: return "iphone"
        case .external: return "web.camera"
        case .deskView: return "rectangle.on.rectangle.angled"
        case .phoneOverWiFi: return "iphone.gen3.radiowaves.left.and.right"
        }
    }

    /// Everything but the Wi-Fi placeholder is an AVCaptureDevice on this Mac.
    var isDevice: Bool { self != .phoneOverWiFi }
}

struct CameraSource: Identifiable, Equatable {
    /// AVFoundation's uniqueID for a device; a provider's own id for any other kind.
    let id: String
    let name: String
    let kind: CameraSourceKind
    /// R47.1: a paired device's state in a word ("Connected", "Ready", "Not connected"); nil for a Mac camera.
    var detail: String? = nil
}

/// R36.1: where a camera source is used.
enum CameraSlot: String, CaseIterable, Equatable {
    case camera1, camera2

    var title: String { self == .camera1 ? "Main camera" : "Second camera" }
    var other: CameraSlot { self == .camera1 ? .camera2 : .camera1 }
}

/// R36.1: the future Wi-Fi routing plugs in here. Nothing implements it yet, so the list never shows that kind.
protocol CameraSourceProvider {
    var kind: CameraSourceKind { get }
    func sources() -> [CameraSource]
}

enum CameraSourceRules {

    /// R36.1: the kind of an AVCaptureDevice from its type's raw string and its name (kept pure: no AVFoundation).
    static func classify(deviceTypeRaw: String, name: String) -> CameraSourceKind {
        let type = deviceTypeRaw.lowercased(), label = name.lowercased()
        if type.contains("deskview") || label.contains("desk view") { return .deskView }
        if type.contains("continuity") { return .continuity }
        if type.contains("builtin") { return .builtIn }
        return .external
    }

    /// R36.1: the one list. The Wi-Fi placeholder stays out until a provider exists; the order is kept.
    static func listed(_ sources: [CameraSource], hasWiFiProvider: Bool) -> [CameraSource] {
        var seen = Set<String>()
        return sources.filter { ($0.kind.isDevice || hasWiFiProvider) && seen.insert($0.id).inserted }
    }

    /// R36.1: the sources a slot's picker lists: the other slot's source is taken, and Camera 2 also leaves out the
    /// cameras of the camera-switch list while switching is on (R34.1: one capture session per device).
    static func choices(for slot: CameraSlot, sources: [CameraSource], camera1: String?, camera2: String?,
                        switchList: [String], switchEnabled: Bool) -> [CameraSource] {
        var taken = Set<String>()
        switch slot {
        case .camera1:
            if let camera2, !camera2.isEmpty { taken.insert(camera2) }
        case .camera2:
            if let camera1, !camera1.isEmpty { taken.insert(camera1) }
            if switchEnabled { taken.formUnion(switchList) }
        }
        return sources.filter { !taken.contains($0.id) }
    }

    /// R36.1: Camera 2's rows are hidden (never greyed) when no source could fill the slot: one camera only.
    static func showsCamera2(choices: [CameraSource]) -> Bool { !choices.isEmpty }

    /// R36.1: the result of picking a source for a slot.
    struct Pick: Equatable {
        var camera1: String
        var camera2: String
        /// One plain line when the pick changed the other slot or was refused; nil otherwise.
        var notice: String?
    }

    /// R36.1: the same device never fills both slots. Camera 1 taking Camera 2's device empties Camera 2 (it is
    /// said); Camera 2 picking Camera 1's device changes nothing (the picker does not list it, so this is a guard).
    static func pick(_ uid: String, for slot: CameraSlot, camera1: String, camera2: String, nameOf: (String) -> String? = { _ in nil }) -> Pick {
        let name = nameOf(uid) ?? "That camera"
        switch slot {
        case .camera1:
            if !uid.isEmpty, uid == camera2 {
                return Pick(camera1: uid, camera2: "", notice: "\(name) is now your main camera, so it is no longer the second camera. One camera cannot be both.")
            }
            return Pick(camera1: uid, camera2: camera2, notice: nil)
        case .camera2:
            if !uid.isEmpty, uid == camera1 {
                return Pick(camera1: camera1, camera2: camera2, notice: "\(name) is already your main camera. Pick another camera as the second.")
            }
            return Pick(camera1: camera1, camera2: uid, notice: nil)
        }
    }

    /// R36.1: a saved Camera 2 counts only while it is plugged in and free (the same rule as R34.1, for any source).
    static func effectiveCamera2(saved: String, available: [String], camera1: String?, switchList: [String], switchEnabled: Bool) -> String? {
        guard !saved.isEmpty, available.contains(saved), saved != camera1 else { return nil }
        return switchEnabled && switchList.contains(saved) ? nil : saved
    }

    /// R36.1: Camera 1 is the first chosen camera that is plugged in, else the Mac's own; nil with no camera at all.
    static func effectiveCamera1(chosen: [String], available: [String], fallback: String?) -> String? {
        chosen.first { available.contains($0) } ?? fallback
    }
}

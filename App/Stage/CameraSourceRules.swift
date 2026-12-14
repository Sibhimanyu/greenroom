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
}

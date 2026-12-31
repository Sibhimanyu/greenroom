//
//  RoomPermissions.swift
//  Greenroom Rooms
//
//  The one place rooms asks macOS about the camera, the microphone and screen recording: the setup, the room
//  (`RoomCameraAccess`) and Settings read and ask here, so they cannot disagree. A permission is asked only
//  after a press.
//

import AppKit
import AVFoundation

enum RoomPermissions {
    static var camera: PermissionFlag { flag(AVCaptureDevice.authorizationStatus(for: .video)) }
    static var microphone: PermissionFlag { flag(AVCaptureDevice.authorizationStatus(for: .audio)) }
    /// The engine's own answer (`StageCompositor`): the share asks the same.
    static var screen: Bool { StageCompositor.screenRecordingGranted }

    private static func flag(_ status: AVAuthorizationStatus) -> PermissionFlag {
        switch status {
        case .notDetermined: return .notAsked
        case .authorized: return .allowed
        default: return .denied
        }
    }

    /// The camera, then the microphone: a refused camera asks for no microphone.
    static func askCameraAndMicrophone() async {
        if await AVCaptureDevice.requestAccess(for: .video) { await askMicrophone() }
    }

    static func askMicrophone() async { _ = await AVCaptureDevice.requestAccess(for: .audio) }

    /// macOS\u{2019}s own question, which leads to System Settings. After an answer it asks nothing: `openPane`.
    @MainActor static func askScreen() {
        _ = CGRequestScreenCaptureAccess()
        RoomScreenAccess.kept.readAgain()
    }

    enum Pane: String { case camera = "Privacy_Camera", microphone = "Privacy_Microphone", screen = "Privacy_ScreenCapture" }

    @MainActor static func openPane(_ pane: Pane) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") else { return }
        NSWorkspace.shared.open(url)
    }
}

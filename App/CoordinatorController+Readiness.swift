//
//  CoordinatorController+Readiness.swift
//  Greenroom
//
//  R116 (one-answer audit section 9): what is wrong before a start, once, for Home's pills and the menu bar.
//
import AVFoundation
import Foundation

extension CoordinatorController {
    /// What a start needs, from the same facts the start itself checks: the
    /// Zoom credentials `start()` refuses without, and the camera, microphone
    /// and Screen Recording permissions it would otherwise stall on.
    /// R116: the ONE list of what is wrong before a start, for the mode Home is on. Home's pills and the menu bar's
    /// problems both read it (the menu bar had its own four checks and missed "Finish setup").
    func readinessItems(cameraAccess: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video),
                        screenAllowed: Bool = StageCompositor.screenRecordingGranted) -> [ReadinessItem] {
        let mode = meetingMode
        var items: [ReadinessItem] = []
        if !mode.isRecordStyle {
            let sdk = !zoomSDKReady
            let host = !zoomHostingReady
            let missing = mode == .create ? (sdk || host) : sdk
            items.append(ReadinessItem(id: "zoom", title: "Zoom", problem: missing ? (ZoomRouteWords.homeProblem(zoomRoute) ?? "Zoom: sign in") : zoomRouteAttention))
        }
        // Camera, microphone, Screen Recording and Accessibility are asked and proven in the setup guide: when any
        // of them is not Allowed and working, one "Finish setup" opens the guide on the first of them.
        let gaps = setupGaps
        let covered = Set(gaps)
        if !cameraIsOff, !covered.contains(.camera) {
            let blocked = cameraAccess == .denied || cameraAccess == .restricted
            items.append(ReadinessItem(id: "camera", title: "Camera", problem: blocked ? "Camera: not allowed" : nil))
        }
        // The honest verdict: never-asked is not Ready, and while the recorder's mic runs it must be sending sound.
        if !covered.contains(.microphone) {
            items.append(ReadinessItem(id: "mic", title: "Mic", problem: SoundCheckRules.pillProblem(soundVerdict)))
        }
        if shareTarget.kind.capturesScreen, !covered.contains(.screenRecording) {
            items.append(ReadinessItem(id: "screen", title: "Screen", problem: screenAllowed ? nil : "Screen: permission needed"))
        }
        if !gaps.isEmpty {
            items.append(ReadinessItem(id: "setup", title: "Setup", problem: "Finish setup"))
        }
        return items
    }
}

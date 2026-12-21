//
//  FakeAgent.swift
//
//  The agent that runs inside the host and appears as one device, "This Mac (demo)"
//  (docs/specs/lab.md R20 to R22). It lets the whole host UI be built and tested before the real
//  agent exists, and stays afterwards as a demo and a test fixture. M1: it only reports status
//  and accepts one fixed pairing code. M2 makes it stream this Mac's screen, camera and mic.
//
import Foundation

/// What the host needs from any agent, fake or real. The real one (M3) pairs by PAKE, so the host never
/// learns its code: it can only offer what the person typed.
protocol LabAgent: AnyObject {
    var deviceID: String { get }
    var deviceName: String { get }
    var kind: LabDeviceKind { get }
    func status() -> LabAgentStatus
    /// True when the agent's open pairing window accepts `code`.
    func acceptsPairing(code: String) -> Bool
}

final class FakeAgent: LabAgent {
    static let deviceID = "lab-demo-this-mac"
    static let deviceName = "This Mac (demo)"
    /// R21: always pairable with this code, and shown in the Pair sheet in DEBUG builds only.
    static let pairingCode = "123456"

    /// What the demo device pretends to be doing; DEBUG builds can switch it to see each of the three words.
    enum Availability: String, CaseIterable, Identifiable {
        case linked = "Connected", ready = "Ready", offline = "Not connected"
        var id: String { rawValue }
    }

    var availability: Availability = .linked

    var deviceID: String { Self.deviceID }
    var deviceName: String { Self.deviceName }
    var kind: LabDeviceKind { .demo }

    func status() -> LabAgentStatus {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return LabAgentStatus(reachable: availability != .offline, linked: availability == .linked,
                              system: "macOS \(version.majorVersion)", wiredUp: true)
    }

    func acceptsPairing(code: String) -> Bool {
        LabPairingRules.sanitized(code) == Self.pairingCode
    }
}

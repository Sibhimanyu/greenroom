//
//  HelperQuestions.swift
//
//  macOS's questions besides the five permissions (PROTOCOL.md 6.19), raised one after another from the set-up window
//  so that none comes up during a test, and what macOS says about each, read without making it ask. Needs a person at
//  a real Mac: not run by the build or by any test.
//
import AppKit
import CoreBluetooth
import ScreenCaptureKit

final class HelperQuestions: NSObject, CBCentralManagerDelegate {
    private static let downloadsKey = "questions.downloads"
    private static let systemEvents = "com.apple.loginwindow"

    static var bluetoothAllowed: Bool { CBManager.authorization == .allowedAlways }

    static var downloadsAsked: Bool { UserDefaults.standard.bool(forKey: downloadsKey) }

    static var pasteboard: QuestionRules.Pasteboard {
        guard #available(macOS 15.4, *) else { return .alwaysAllow }          // before it, reading asks nobody
        return switch NSPasteboard.general.accessBehavior {
        case .alwaysAllow: .alwaysAllow
        case .alwaysDeny: .alwaysDeny
        default: .asks
        }
    }

    /// Whether macOS lets the helper tell loginwindow to log out. `asking` false never shows anything.
    static func logOutStatus(asking: Bool) -> Int32 {
        let target = NSAppleEventDescriptor(bundleIdentifier: systemEvents)
        guard let desc = target.aeDesc else { return 0 }
        return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, asking)
    }

    private var bluetooth: CBCentralManager?
    private var bluetoothAnswered: (() -> Void)?

    /// Raises each in turn; `done` on the main thread once all are answered. A box already answered does not come back.
    func ask(done: @escaping () -> Void) {
        askBluetooth {
            DispatchQueue.global(qos: .userInitiated).async {
                if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                    _ = try? FileManager.default.contentsOfDirectory(atPath: downloads.path)          // waits for the answer
                    UserDefaults.standard.set(true, forKey: Self.downloadsKey)
                }
                _ = Self.logOutStatus(asking: true)          // waits for the answer
                Self.touchTheScreen { DispatchQueue.main.async(execute: done) }
            }
        }
    }

    private func askBluetooth(_ done: @escaping () -> Void) {
        guard CBManager.authorization == .notDetermined else { return done() }
        bluetoothAnswered = done
        bluetooth = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard CBManager.authorization != .notDetermined else { return }
        let done = bluetoothAnswered
        bluetoothAnswered = nil
        done?()
    }

    /// macOS 15 asks a second time about screen and audio at the first picture taken. One is taken and thrown away
    /// here, so that it is asked now.
    private static func touchTheScreen(_ done: @escaping () -> Void) {
        guard #available(macOS 15, *), CGPreflightScreenCaptureAccess() else { return done() }
        Task {
            if let display = try? await SCShareableContent.current.displays.first {
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let small = SCStreamConfiguration()
                small.width = 32
                small.height = 32
                small.capturesAudio = false
                _ = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: small)
            }
            done()
        }
    }
}

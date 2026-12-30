//
//  HelperThisMacRules.swift
//
//  `--this-mac --leave-out-pid PID`: the helper bundled in Greenroom Lab, on the control-room Mac itself (spec R54).
//  Lab is on the same screen, so its windows are left out of the picture and its sound out of the sound, and what
//  lands on one of its windows is not the tester's. Pure rules.
//
import CoreGraphics
import Foundation

/// How a this-Mac helper was started.
struct ThisMacLaunch: Equatable {
    var socket: String
    var leaveOutPID: Int32

    var arguments: [String] { ["--socket", socket, "--this-mac", "--leave-out-pid", String(leaveOutPID)] }
    /// Kept in the helper's own defaults: macOS's "Quit & Reopen" starts it again with no arguments.
    var stored: [String: String] { ["socket": socket, "pid": String(leaveOutPID)] }
}

enum ThisMacRules {
    /// The bundled copy's bundle id is the installed helper's with this on the end.
    static let bundleSuffix = ".thismac"

    static func isThisMacBundle(_ bundleID: String?) -> Bool { bundleID?.hasSuffix(bundleSuffix) ?? false }

    /// What to run as: the arguments, or (none given) what was kept, as long as that Lab is still running.
    /// Nil: there is nothing to do, so end.
    static func launch(socket: String?, leaveOutPID: Int32?, stored: [String: String]?, alive: (Int32) -> Bool) -> ThisMacLaunch? {
        if socket != nil || leaveOutPID != nil {
            guard let socket, let leaveOutPID, leaveOutPID > 0 else { return nil }
            return ThisMacLaunch(socket: socket, leaveOutPID: leaveOutPID)
        }
        guard let socket = stored?["socket"], let pid = stored?["pid"].flatMap(Int32.init), pid > 0, alive(pid) else { return nil }
        return ThisMacLaunch(socket: socket, leaveOutPID: pid)
    }

    /// Whether a pointer at `point` is on a window of `leftOut`: the front-most window there, passing over the
    /// helper's own (the overlay covers everything) and what clicks go through (the cursor, and a screen-wide
    /// layer above the ordinary windows, such as the Dock's).
    static func isOnLeftOut(_ point: CGPoint, windows: [ScreenWindow], leftOut: Int32, own: Int32, display: CGRect, cursorLayer: Int) -> Bool {
        for window in windows where window.bounds.contains(point) {
            if window.pid == leftOut { return true }
            if window.pid == own || window.layer >= cursorLayer || (window.layer != 0 && window.bounds.contains(display)) { continue }
            return false
        }
        return false
    }

    /// Keys go to the app in front.
    static func keyIsForLeftOut(front: Int32?, leftOut: Int32) -> Bool { front == leftOut }

    /// The picture may start only once ScreenCaptureKit lists both Lab and the helper, so that neither is recorded.
    static func canCapture(listed: [Int32], leftOut: Int32, own: Int32?) -> Bool {
        listed.contains(leftOut) && own.map(listed.contains) ?? true
    }

    static let pictureWaiting = "Greenroom Lab could not be left out of the picture yet, so nothing is being recorded."
    static let soundWaiting = "Greenroom Lab could not be left out of the sound yet, so no sound is being recorded."
}

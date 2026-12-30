//
//  HelperLeaveOut.swift
//
//  Finds, in ScreenCaptureKit, the applications a this-Mac capture leaves out. Excluding an application covers the
//  windows it opens later too, and its sound.
//
//  Needs a window server and the permission: untested by the build.
//
import Foundation
import ScreenCaptureKit

enum HelperLeaveOut {
    /// Lab (and, for the picture, the helper itself), or nil when ScreenCaptureKit does not list them after a few looks.
    static func applications(leftOut: Int32, andOwn: Bool) async -> [SCRunningApplication]? {
        let own: Int32? = andOwn ? getpid() : nil
        for attempt in 0..<8 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { continue }
            let listed = content.applications.filter { $0.processID == leftOut || $0.processID == own }
            if ThisMacRules.canCapture(listed: listed.map(\.processID), leftOut: leftOut, own: own) { return listed }
        }
        return nil
    }
}

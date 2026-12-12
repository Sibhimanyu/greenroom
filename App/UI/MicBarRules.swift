//
//  MicBarRules.swift
//  Greenroom
//
//  Home's slim microphone bar under the live preview (studio-recording R27): what it says and shows, and when
//  the microphone may be listened to at all. Pure: Foundation only, so the test target compiles it as it is.
//
import Foundation

enum MicBarRules {
    /// The bar spans this many dB below full scale: a voice sits far below 0 dBFS, so a linear bar would be empty.
    static let floorDB = -50.0
    /// Above this fraction (about -2.5 dB) the bar says it is clipping.
    static let clipFraction = 0.95
    /// Shows up in the bar: how long the peak mark holds, then how fast it falls (fractions per second).
    static let peakHold: TimeInterval = 1.0
    static let peakFall = 0.6
    /// The bar redraws this often at most (R27.5), whatever rate the audio tap delivers.
    static let updateInterval: TimeInterval = 0.05

    /// dBFS to a bar fraction, 0...1.
    static func fraction(db: Double) -> Double {
        max(0, min(1, (db - floorDB) / -floorDB))
    }

    static func clipping(_ level: Double) -> Bool { level >= clipFraction }

    /// A peak mark that holds the highest level for `peakHold` seconds, then falls.
    struct Peak: Equatable {
        private(set) var value = 0.0
        private var raisedAt: TimeInterval = 0

        mutating func update(level: Double, at now: TimeInterval) {
            if level >= value {
                value = level
                raisedAt = now
            } else if now - raisedAt > MicBarRules.peakHold {
                let fallen = value - MicBarRules.peakFall * (now - raisedAt - MicBarRules.peakHold)
                value = max(level, fallen)
                raisedAt = now - MicBarRules.peakHold
            }
        }
    }

    enum Permission: Equatable { case granted, notAsked, denied }

    enum Face: Equatable {
        case noMicrophone
        case muted
        /// The person has not allowed the microphone: the bar never asks, Setup does.
        case needsPermission
        /// A device is chosen that the bar cannot meter (only the system microphone is tapped).
        case named
        case listening
    }

    static func face(hasDevice: Bool, muted: Bool, permission: Permission, metersThisDevice: Bool) -> Face {
        if !hasDevice { return .noMicrophone }
        if muted { return .muted }
        if permission != .granted { return .needsPermission }
        return metersThisDevice ? .listening : .named
    }

    /// Whether the microphone is tapped. Only while Home is showing, the window can be seen, and no meeting is
    /// running (its own audio owns the microphone then), never before the person allowed it.
    static func shouldListen(homeShown: Bool, windowSeen: Bool, sessionRunning: Bool, face: Face) -> Bool {
        homeShown && windowSeen && !sessionRunning && face == .listening
    }

    /// The bar shows before Start only; the meeting has its own meters.
    static func showsBar(homeShown: Bool, sessionRunning: Bool) -> Bool { homeShown && !sessionRunning }

    static func caption(face: Face, deviceName: String) -> String {
        switch face {
        case .noMicrophone: return MicPanelRules.noMicrophone
        case .muted: return "\(deviceName) \u{00B7} muted"
        case .needsPermission: return "\(deviceName) \u{00B7} not allowed yet"
        case .named, .listening: return deviceName
        }
    }
}

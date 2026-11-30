//
//  AppLog.swift
//  Greenroom
//
//  Greenroom's own logs are files (~/Library/Logs/Greenroom-*.log), which no
//  tool of Heresay's can see. Every line written to them is also handed here,
//  redacted, and goes into the unified log under the bundle id: trouble at
//  `.error`, which Heresay's black box collects into a report's trail, the
//  rest at `.info`, which only Console shows. Spec: docs/specs/crash-reports.md R1.
//
import Foundation
import os

enum AppLog {
    enum Channel {
        case session, video, menubar
    }

    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.sibhimanyu.greenroom"
    private static let session = Logger(subsystem: subsystem, category: "session")
    private static let video = Logger(subsystem: subsystem, category: "video")
    private static let menubar = Logger(subsystem: subsystem, category: "menubar")

    /// Safe to call from any thread.
    static func mirror(_ message: String, to channel: Channel) {
        let text = LogRedaction.redactMessage(message)
        let logger: Logger
        switch channel {
        case .session: logger = session
        case .video: logger = video
        case .menubar: logger = menubar
        }
        switch LogSeverityRules.severity(of: message) {
        case .problem: logger.error("\(text, privacy: .public)")
        case .info: logger.info("\(text, privacy: .public)")
        }
    }
}

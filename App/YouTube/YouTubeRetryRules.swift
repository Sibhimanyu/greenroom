//
//  YouTubeRetryRules.swift
//  Greenroom
//
//  An upload that failed because YouTube was not connected, or its sign-in ran out, is tried again by itself once the channel is
//  connected (docs/specs/connect-when-needed.md CM20; Tests/YouTubeRetryTests.swift). Once: a second failure stops and shows the way
//  on, so a connection that keeps failing never loops. Foundation only.
//
import Foundation

enum ConnectRetryRules {
    /// Remembers which uploads were already tried again by themselves.
    struct Gate: Equatable {
        private var tried = Set<String>()
        /// True the first time for `key`; false until `reset(key)`.
        mutating func take(_ key: String) -> Bool { tried.insert(key).inserted }
        mutating func reset(_ key: String) { tried.remove(key) }
    }

    /// A failure with a Connect or Reconnect button is one a connection fixes; any other failure is not retried.
    static func wantsRetry(needsConnect: Bool) -> Bool { needsConnect }

    /// The words when the retry starts.
    static let toastTitle = "YouTube is connected"
    static func toastDetail(title: String) -> String { "Uploading \u{201C}\(title)\u{201D} again, as you asked before." }
}

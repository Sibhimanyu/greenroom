//
//  HostVideoRules.swift
//  Greenroom
//
//  Greenroom always sends its own picture, so a meeting set to start with the
//  host's video off only makes Zoom start without video and Greenroom turn it
//  on; Zoom then sends no size change and the picture went out zoomed in
//  (docs/specs/meeting-video-size.md R6). Before a meeting is started from
//  Greenroom its `host_video` setting is made true. Foundation only.
//
import Foundation

enum HostVideoRules {
    /// True unless the meeting's settings already say `host_video: true`
    /// (a missing key reads as off, as the edit sheets do).
    static func needsTurningOn(_ details: [String: Any]) -> Bool {
        ((details["settings"] as? [String: Any])?["host_video"] as? Bool) != true
    }

    /// PATCH /meetings/{id}: only this setting.
    static var patchBody: [String: Any] { ["settings": ["host_video": true]] }

    /// The meeting id from the start's digits (the personal room's number is its PMI id).
    static func meetingID(_ digits: String) -> Int64? {
        let d = digits.filter(\.isNumber)
        return d.isEmpty ? nil : Int64(d)
    }

    static let turnedOnLine = "Set the meeting to start with your video on, because Greenroom always sends your picture."
    static let alreadyOnLine = "The meeting already starts with your video on."
    static func failedLine(_ why: String) -> String { "Couldn\u{2019}t set the meeting to start with video on (\(why)); starting anyway." }
}

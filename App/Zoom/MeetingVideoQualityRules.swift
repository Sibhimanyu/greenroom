//
//  MeetingVideoQualityRules.swift
//  Greenroom
//
//  When Zoom holds the meeting's picture to low quality, say so once (meeting-video-size R8).
//  Zoom decides the largest size it will take from our video source (its offer); after
//  joining it often takes back HD and allows 640x480 at most, so everyone sees the shared
//  screen soft. That limit comes from the Zoom account's HD setting, not from Greenroom,
//  so the warning names where to turn it on. Pure: Foundation only, compiled by the tests.
//
import Foundation

enum MeetingVideoQualityRules {
    /// The tallest size HD starts at. An offer with nothing this tall is "held low".
    static let hdHeight = 720

    /// The offer's tallest size is under HD. nil (no offer yet) is not held low.
    static func isHeldLow(tallestOffered: Int?) -> Bool {
        guard let tallest = tallestOffered, tallest > 0 else { return false }
        return tallest < hdHeight
    }

    /// Warn once per meeting: when the offer is held low and no warning went out yet.
    static func shouldWarn(tallestOffered: Int?, inMeeting: Bool, alreadyWarned: Bool) -> Bool {
        inMeeting && !alreadyWarned && isHeldLow(tallestOffered: tallestOffered)
    }

    static let title = "Zoom is sending your picture at low quality"
    static let detail = "Everyone sees your screen blurry. Turn on HD video in your Zoom account: zoom.us \u{2192} Settings \u{2192} Meeting \u{2192} In Meeting (Advanced) \u{2192} HD video."

    /// One line for the session log, with the size Zoom allows.
    static func logLine(tallestOffered: Int) -> String {
        "Zoom allows the meeting's picture only up to \(tallestOffered) pixels tall (HD is \(hdHeight)), so everyone sees it soft. The Zoom account's HD video setting decides this (meeting-video-size R8)."
    }
}

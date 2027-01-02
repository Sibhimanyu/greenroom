//
//  LabTime.swift
//
//  Every time of day a person reads or picks (docs/specs/lab-same.md, "Times of day"): 12-hour with AM or PM whatever this
//  Mac's setting, no leading zero, always minutes, never broken from its AM or PM; a day's end is "midnight". Lengths and
//  recording clocks are not times of day. Tested in Lab/Tests/LabTimeTests.swift.
//
import Foundation

enum LabTime {
    /// Between the time and AM/PM, so a line never breaks there.
    static let space = "\u{00A0}"

    /// A time of a day, in minutes after its midnight. 1440 is that day's end, and so is 23:59, the last the hours lists
    /// offer (as on the website); `end` says that 0 is one too.
    static func words(minutes: Int, end: Bool = false) -> String {
        if minutes == 24 * 60 || minutes == 24 * 60 - 1 || (end && minutes % (24 * 60) == 0) { return "midnight" }
        let m = ((minutes % (24 * 60)) + 24 * 60) % (24 * 60)
        let hour = m / 60 % 12
        return "\(hour == 0 ? 12 : hour):" + String(format: "%02d", m % 60) + space + (m < 12 * 60 ? "AM" : "PM")
    }

    static func words(_ date: Date, calendar: Calendar = .current, end: Bool = false) -> String {
        let p = calendar.dateComponents([.hour, .minute], from: date)
        return words(minutes: (p.hour ?? 0) * 60 + (p.minute ?? 0), end: end)
    }

    /// For a name made from a time: a file name cannot hold a colon.
    static func fileWords(_ date: Date, calendar: Calendar = .current) -> String {
        words(date, calendar: calendar).replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: space, with: " ")
    }
}

//
//  YouTubeChapterRules.swift
//  Greenroom
//
//  The chapter list that starts a YouTube upload's description, built from a
//  session's audience questions and clips. YouTube turns timestamp lines into
//  chapters only when ALL its rules hold (first line 0:00, at least three
//  lines, each chapter at least 10 seconds, ascending), so this only ever
//  returns a list that passes them, else nothing.
//
//  Pure: Foundation only; the tests compile this file as it is.
//
import Foundation

/// One thing that happened in the video, as a chapter candidate. `time` is seconds into the uploaded video.
struct YouTubeChapterMarker: Equatable {
    enum Kind: Equatable { case question, clip }
    var time: Double
    var kind: Kind
    /// A question's words (ignored for a clip).
    var text: String
    /// Who asked; empty when unknown.
    var asker: String
}

enum YouTubeChapterRules {

    static let minimumGap = 10.0
    static let minimumLines = 3
    static let titleLimit = 90
    static let descriptionLimit = 5000

    struct Chapter: Equatable { var time: Double; var title: String }

    /// The valid chapters, "0:00 Intro" first; empty when fewer than three would remain.
    static func chapters(markers: [YouTubeChapterMarker], duration: Double) -> [Chapter] {
        guard duration.isFinite, duration >= minimumGap * 2 else { return [] }
        let sorted = markers.enumerated().filter { $0.element.time.isFinite && $0.element.time >= 0 }.sorted { a, b in
            if a.element.time != b.element.time { return a.element.time < b.element.time }
            if a.element.kind != b.element.kind { return a.element.kind == .question }
            return a.offset < b.offset
        }.map(\.element)
        var out = [Chapter(time: 0, title: "Intro")]
        for m in sorted {
            guard m.time - out[out.count - 1].time >= minimumGap, duration - m.time >= minimumGap else { continue }
            out.append(Chapter(time: m.time, title: title(for: m)))
        }
        return out.count >= minimumLines ? out : []
    }

    /// The timestamp lines, one per line, no heading; "" when the list is not valid or does not fit in `budget` characters.
    static func descriptionBlock(markers: [YouTubeChapterMarker], duration: Double, budget: Int = descriptionLimit) -> String {
        var list = chapters(markers: markers, duration: duration)
        while list.count >= minimumLines {
            let text = render(list, hours: duration >= 3600)
            if text.count <= budget { return text }
            list.removeLast()
        }
        return ""
    }

    /// `base`, then a blank line and a "Chapters" heading and the list, when there is a valid list that fits under
    /// YouTube's 5000 characters; else `base` as it is.
    static func description(base: String, markers: [YouTubeChapterMarker], duration: Double) -> String {
        let heading = "\n\nChapters\n"
        let room = descriptionLimit - base.count - heading.count
        let block = descriptionBlock(markers: markers, duration: duration, budget: room)
        return block.isEmpty ? base : base + heading + block
    }

    // MARK: Words

    static func title(for marker: YouTubeChapterMarker) -> String {
        guard marker.kind == .question else { return "Clip" }
        let asker = clean(marker.asker)
        let text = clean(marker.text)
        let full = "Q: " + text + (asker.isEmpty ? "" : " (\(asker))")
        guard full.count > titleLimit else { return full }
        return String(full.prefix(titleLimit - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func stamp(_ seconds: Double, hours: Bool) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return hours ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", total / 60, s)
    }

    private static func render(_ list: [Chapter], hours: Bool) -> String {
        list.map { "\(stamp($0.time, hours: hours)) \($0.title)" }.joined(separator: "\n")
    }
}

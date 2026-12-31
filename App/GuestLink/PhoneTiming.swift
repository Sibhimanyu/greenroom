//
//  PhoneTiming.swift
//  Greenroom Rooms
//
//  Your phone as the second camera: its sound and picture kept together, and what the connection says about how late
//  they are. Pure.
//

import Foundation

enum PhoneTiming {
    static let stream = "greenroom-phone"

    /// WebRTC holds a sound and a picture together (by the phone\u{2019}s own clock, from its sender reports) only when
    /// both say they belong to one stream. The page names none, so the offer is given one here: its first sound and
    /// its first picture (the camera).
    static func oneStream(offer sdp: String) -> String {
        let lines = sdp.components(separatedBy: "\r\n")
        var sections: [[String]] = [[]]
        for line in lines {
            if line.hasPrefix("m=") { sections.append([line]) } else { sections[sections.count - 1].append(line) }
        }
        var seen: Set<String> = []
        for index in sections.indices.dropFirst() {
            guard let kind = sections[index].first?.dropFirst(2).split(separator: " ").first.map(String.init),
                  kind == "audio" || kind == "video", seen.insert(kind).inserted else { continue }
            var named = false
            sections[index] = sections[index].map { line in
                if line.hasPrefix("a=msid:") {
                    let parts = line.dropFirst("a=msid:".count).split(separator: " ")
                    named = true
                    return "a=msid:\(stream) \(parts.count > 1 ? String(parts[1]) : "phone-" + kind)"
                }
                if line.hasPrefix("a=ssrc:"), let at = line.range(of: " msid:") {
                    let parts = line[at.upperBound...].split(separator: " ")
                    return line[..<at.upperBound] + stream + (parts.count > 1 ? " " + parts[1] : "")
                }
                return line
            }
            if !named, let mid = sections[index].firstIndex(where: { $0.hasPrefix("a=mid:") }) {
                sections[index].insert("a=msid:\(stream) phone-\(kind)", at: mid + 1)
            }
        }
        return sections.flatMap { $0 }.joined(separator: "\r\n")
    }

    /// One reading of the connection\u{2019}s statistics. Delays and counts are running totals, as WebRTC keeps them.
    struct Sample: Equatable {
        /// `jitterBufferDelay` (seconds, added up) and `jitterBufferEmittedCount`.
        var soundDelay = 0.0, soundCount = 0.0, pictureDelay = 0.0, pictureCount = 0.0
        /// `currentRoundTripTime`, seconds.
        var roundTrip: Double?
        /// `estimatedPlayoutTimestamp` of the picture less the sound\u{2019}s, milliseconds on the phone\u{2019}s clock.
        var apart: Double?
    }

    /// One take\u{2019}s readings, as one line.
    struct Take {
        private var last: Sample?
        private var sound = (delay: 0.0, count: 0.0), picture = (delay: 0.0, count: 0.0)
        private var roundTrips: [Double] = [], aparts: [Double] = []

        mutating func add(_ now: Sample) {
            // A new connection starts its totals again: that step counts for nothing.
            if let last, now.soundCount >= last.soundCount, now.pictureCount >= last.pictureCount {
                sound.delay += now.soundDelay - last.soundDelay
                sound.count += now.soundCount - last.soundCount
                picture.delay += now.pictureDelay - last.pictureDelay
                picture.count += now.pictureCount - last.pictureCount
            }
            last = now
            if let trip = now.roundTrip { roundTrips.append(trip) }
            if let apart = now.apart { aparts.append(apart) }
        }

        /// Nil when nothing was measured. Later than the phone\u{2019}s own sending only: what it takes to capture and
        /// encode is not known here.
        var line: String? {
            guard sound.count > 0 || picture.count > 0 else { return nil }
            func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
            let way = (mean(roundTrips) ?? 0) / 2
            func ms(_ part: (delay: Double, count: Double)) -> Int? {
                part.count > 0 ? Int(((part.delay / part.count + way) * 1_000).rounded()) : nil
            }
            let heard = ms(sound), seen = ms(picture)
            func words(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "unknown" }
            var line = "Second camera timing: picture \(words(seen)) late, sound \(words(heard)) late, difference "
                + words(heard.flatMap { h in seen.map { $0 - h } })
            if let apart = mean(aparts) { line += ", by the phone\u{2019}s clock \(Int(apart.rounded())) ms apart" }
            return line + "."
        }
    }
}

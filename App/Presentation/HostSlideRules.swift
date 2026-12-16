//
//  HostSlideRules.swift
//  Greenroom
//
//  Stage S15.10 (docs/specs/stage-mode.md) and "The host's slide" in docs/specs/stage-webrtc.md: while one of the host's own
//  slides is on air, the presenter's page shows it full bleed too. Every decision of the Mac's side is here, as pure values:
//  what is said on `control`, what each connection has been told (so the same picture is not sent twice and a reconnect or a
//  reload brings the state back), how big the picture goes, how it is cut into chunks, and when the Mac must not trust the
//  presenter's video (the capture may hold the host's own slide). Foundation only, so the test target compiles it as it is.
//
import Foundation

enum HostSlideRules {
    /// The long side of the picture sent to the page, in pixels (never scaled up).
    static let maxLongSide = 1920
    /// Chunk size on the data channel (the page's own upload and slide chunks are the same size).
    static let chunkSize = 16 * 1024
    /// After the slide comes off air the page fades it out; frames from the presenter's capture in that time may still hold it.
    static let settle: TimeInterval = 0.6

    // MARK: Picture

    /// The size to send: the whole picture when it fits, else scaled so the long side is `maxLongSide`. Never zero.
    static func scaledSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let w = max(1, width), h = max(1, height)
        let long = max(w, h)
        guard long > maxLongSide else { return (w, h) }
        let k = Double(maxLongSide) / Double(long)
        return (max(1, Int((Double(w) * k).rounded())), max(1, Int((Double(h) * k).rounded())))
    }

    /// `[0, n)` cut into chunk-sized ranges, in order, covering every byte once.
    static func chunkRanges(count: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        return stride(from: 0, to: count, by: chunkSize).map { $0..<min($0 + chunkSize, count) }
    }

    /// A slide's id as the page accepts it (letters, digits, `_`, `-`, 1 to 64 long). Anything else is never sent.
    static func isWireID(_ id: String) -> Bool {
        guard (1...64).contains(id.utf8.count) else { return false }
        return id.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 }
    }

    // MARK: Words on `control`

    /// "Show this one" (`id`), or "take it off" (nil).
    static func showMessage(id: String?) -> String {
        guard let id else { return #"{"type":"hostslide","id":null}"# }
        return #"{"type":"hostslide","id":"\#(id)"}"#
    }

    /// The header of one picture; the chunks follow it, `size` bytes in all.
    static func dataMessage(id: String, mime: String, size: Int) -> String {
        #"{"type":"hostslideData","id":"\#(id)","mime":"\#(mime)","size":\#(size)}"#
    }

    /// What the page says about the host's slide.
    enum Incoming: Equatable {
        /// The page can show the host's slide (said once on every connection).
        case features
        /// The page does not have the picture of this slide yet.
        case need(String)
        case other
    }

    static func parse(_ text: String) -> Incoming {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return .other }
        switch type {
        case "features": return (obj["hostSlide"] as? Bool) == true ? .features : .other
        case "hostslideNeed":
            guard let id = obj["id"] as? String, isWireID(id) else { return .other }
            return .need(id)
        default: return .other
        }
    }

    // MARK: What one connection has been told

    /// One page connection. A new connection (reconnect, reload) starts with a new value, so the state is sent again.
    struct Link: Equatable {
        enum Action: Equatable { case show(String), clear }
        private(set) var pageShows = false
        private var told: String?

        /// The page said it can show slides: bring it up to date.
        mutating func pageCanShow(current: String?) -> Action? {
            pageShows = true; return catchUp(current)
        }

        /// The slide on air changed (nil: none). Nothing for a page that never said it can show one.
        mutating func slideChanged(to current: String?) -> Action? { catchUp(current) }

        private mutating func catchUp(_ current: String?) -> Action? {
            guard pageShows, current != told else { return nil }
            told = current
            return current.map(Action.show) ?? .clear
        }

        /// The page asked for a picture: send it only if it is still the slide on air (a click since makes it stale).
        func shouldSendPicture(for id: String, current: String?) -> Bool { pageShows && id == current }
    }

    // MARK: The presenter's video while a slide is on air

    /// The presenter's capture may hold the very slide the Mac drew (the page shows it above its own content, and a tab, a
    /// window or the room screen is captured). While the slide is on air, and just after, its frames and stills are not
    /// kept, so the recording never gets the slide twice and switching back never shows a frame with the slide in it.
    /// `clearedAgo`: seconds since the slide came off air (nil: it has not, or never was on air). A page that cannot show
    /// the slide (older) never has it in a capture.
    static func ignoresPresenterVideo(ownSlideOnAir: Bool, pageShowsSlide: Bool, clearedAgo: TimeInterval?) -> Bool {
        guard pageShowsSlide else { return false }
        if ownSlideOnAir { return true }
        if let clearedAgo { return clearedAgo < settle }
        return false
    }
}

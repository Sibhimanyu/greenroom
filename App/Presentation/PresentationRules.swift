//
//  PresentationRules.swift
//  Greenroom
//
//  The decisions of Stage mode's Presentation source with no AppKit (docs/specs/stage-mode.md S2, S3, S5): which slide
//  a request lands on, how big a page is drawn, where a picture sits inside the screen slot, and what the status
//  line says. Foundation and CoreGraphics only, so the test target compiles this file as it is.
//
import CoreGraphics
import Foundation

enum PresentationRules {

    // MARK: Slides

    /// The width every slide is drawn at for the screen slot.
    static let screenSlotWidth = 1920

    /// The slide a request lands on: 0-based, never outside the deck. An empty deck has no slide (nil).
    static func clampedSlide(_ index: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        return min(max(index, 0), count - 1)
    }

    /// The pixel size a page is drawn at for a given width: the page's own shape, whole pixels, at least 1x1.
    /// A page with no size draws as 16:9.
    static func drawSize(page: CGSize, width: Int) -> CGSize {
        let w = max(width, 1)
        guard page.width > 0, page.height > 0 else { return CGSize(width: w, height: max(Int((Double(w) * 9 / 16).rounded()), 1)) }
        let h = max(Int((Double(w) * Double(page.height / page.width)).rounded()), 1)
        return CGSize(width: w, height: h)
    }

    /// A width the presenter's page asked for, kept to a sane range (the page never needs more than the screen slot's).
    static func requestedWidth(_ maxPixelWidth: Int) -> Int {
        min(max(maxPixelWidth, 64), 4096)
    }

    /// S8: the widths slide pictures are made at. A request snaps UP to the nearest one (the biggest for anything larger),
    /// so many window sizes share a few cached pictures.
    static let widthBuckets = [960, 1280, 1920, 2560, 3840]

    static func widthBucket(_ requested: Int) -> Int {
        widthBuckets.first { $0 >= requested } ?? widthBuckets[widthBuckets.count - 1]
    }

    /// S8: at most this many drawn slides are kept (per cache).
    static let maxCachedSlides = 12

    // MARK: Where the picture sits

    /// The picture scaled to fit inside `box`, centred, never cropped (letterboxed or pillarboxed).
    static func fitRect(content: CGSize, in box: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let scale = min(box.width / content.width, box.height / content.height)
        let w = content.width * scale, h = content.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    // MARK: The status line (S5)

    enum Phase: Equatable {
        case waiting
        /// 1-based position, as the person reads it.
        case slides(current: Int, count: Int)
        case streaming
        case presenterLeft
    }

    static func statusText(_ phase: Phase) -> String {
        switch phase {
        case .waiting: return "Waiting for the presenter"
        case .slides(let current, let count): return "Slide \(current) of \(count)"
        case .streaming: return "Streaming from the presenter\u{2019}s browser"
        case .presenterLeft: return "Presenter left \u{2014} last slide stays on screen"
        }
    }

    /// Before the server listens there is no address yet.
    static let startingText = "Starting\u{2026}"

    /// The link line under the QR code: the address, or "Starting…".
    static func linkText(_ url: URL?) -> String { url?.absoluteString ?? startingText }

    /// The dock value for the Screen tile while the presentation is the source.
    static let tileTitle = "Presentation"

    /// Stage's Presenter button (stage-mode S2.1): its title, and the short value under it.
    static let presenterTitle = "Presenter"
    static func presenterChipValue(_ phase: Phase) -> String {
        switch phase {
        case .waiting: return "Waiting"
        case .slides(let current, let count): return "Slide \(current)/\(count)"
        case .streaming: return "Live"
        case .presenterLeft: return "Left"
        }
    }
}


/// A small least-recently-used cache: reading or writing a key makes it the newest; over `capacity` the oldest goes.
struct LRUCache<Key: Hashable, Value> {
    let capacity: Int
    private var items: [Key: Value] = [:]
    private var order: [Key] = []   // oldest first

    init(capacity: Int) { self.capacity = max(1, capacity) }

    var count: Int { items.count }

    mutating func value(for key: Key) -> Value? {
        guard let v = items[key] else { return nil }
        touch(key)
        return v
    }

    mutating func set(_ value: Value, for key: Key) {
        items[key] = value
        touch(key)
        while order.count > capacity { items[order.removeFirst()] = nil }
    }

    mutating func removeAll() { items = [:]; order = [] }

    private mutating func touch(_ key: Key) {
        if let i = order.firstIndex(of: key) { order.remove(at: i) }
        order.append(key)
    }
}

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

    /// The presenter's page came back (`joined`): whether the screen slot keeps what it shows. A stopped or waiting card
    /// stays; a slide that is drawn stays only when no status card is up, so "The presenter disconnected" goes away when a
    /// PDF presenter comes back (the card, not the slide, is what is on the screen).
    static func keepsStateOnRejoin(card: StatusCard?, slideDrawn: Bool) -> Bool {
        switch card {
        case .stopped, .waiting, .blank: return true
        case .disconnected: return false
        // The blip card is not a verdict on the slide under it: a Mac-drawn PDF slide stays.
        case .reconnecting, nil: return slideDrawn
        }
    }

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
        /// The presenter pressed Stop (S13.4): the screen slot shows a card, not the last frame.
        case stopped
        /// The presenter said bye or the link was lost (S13.5): same, with other words.
        case disconnected
        /// A presenter is connected and has not started (or has stopped sharing): choosing what to present (`PresenterRules`).
        case connected
        /// The link dropped for a moment and is coming back (`PresenterRules`).
        case reconnecting
    }

    static func statusText(_ phase: Phase) -> String {
        switch phase {
        case .waiting: return "Waiting for the presenter"
        case .slides(let current, let count): return "Slide \(current) of \(count)"
        case .streaming: return "Streaming from the presenter\u{2019}s browser"
        case .stopped: return "Presenter stopped the presentation"
        case .disconnected: return "Presenter disconnected"
        case .connected: return "Presenter connected \u{00B7} choosing what to present"
        case .reconnecting: return "Presenter reconnecting\u{2026}"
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
        case .stopped: return "Stopped"
        case .disconnected: return "Disconnected"
        case .connected: return "Connected"
        case .reconnecting: return "Reconnecting\u{2026}"
        }
    }

    // MARK: The card on the screen slot after Stop or a lost presenter (S13.5)

    /// Which card the screen slot shows in place of the last picture.
    enum StatusCard: Equatable {
        case stopped
        case disconnected
        /// Connected and not sharing (a rejoin after the picture was gone).
        case waiting
        /// The link dropped for a moment while a picture was up (ICE `disconnected`): a card, never a frozen last frame (S13.5).
        case reconnecting
        /// The presenter's screen went away (display unplugged, capture ended or muted): nothing is showing (stage-webrtc S29.9).
        case blank

        var line: String {
            self == .reconnecting ? PresentationRules.reconnectingCardLine : PresentationRules.statusCardLine
        }

        var title: String {
            switch self {
            case .reconnecting: return "The presenter is reconnecting"
            case .waiting: return "Waiting for the presenter"
            case .stopped: return "The presentation has stopped"
            case .disconnected: return "The presenter disconnected"
            case .blank: return "Nothing is showing"
            }
        }
    }

    /// What the screen slot LOOKS like under any status card (owner 2026-12-20, "what the people see is what the recording should see"):
    /// black, never a held picture and never a stand-in card in the recording. The words ("Presenter stopped...", `noScreenLine`) live
    /// in the console's status line, which is UI and not the recording.
    enum SlotLook: Equatable { case black }
    static func slotLook(for card: StatusCard) -> SlotLook { .black }

    /// The console's line while the presenter's screen is not showing (display gone, capture ended or muted).
    static let noScreenLine = "Presenter\u{2019}s screen: nothing showing"

    // MARK: The slot with no presenter yet (stage-mode S2.6)

    /// Stage's screen slot is never an empty hole: the layout the host chose (Side by side, Camera large) is drawn whole, so
    /// Home's preview, the console and the program all show the same picture before any presenter has shared. The slot holds
    /// this card until a picture, a still, a status card or the host's own slide takes it.
    static let noPresenterTitle = "Waiting for a presenter"
    static let noPresenterLine = "Their screen shows here once they start sharing."

    /// Whether the screen slot has nothing in it and so shows the card above. Pure, so the one rule is pinned by a test.
    static func slotShowsNoPresenterCard(ownSlide: Bool, statusCard: Bool, still: Bool, image: Bool) -> Bool {
        !(ownSlide || statusCard || still || image)
    }

    /// The small line under the title, the same for both cards.
    static let statusCardLine = "It comes back when they start again."
    static let reconnectingCardLine = "It comes back by itself."

    /// The card is drawn at the screen slot's size, 16:9, like a slide.
    static var statusCardSize: CGSize { drawSize(page: .zero, width: screenSlotWidth) }

    /// Measures as fractions of the card's width, so the look is the same at any size.
    static let statusCardTitleFont: CGFloat = 0.034
    static let statusCardLineFont: CGFloat = 0.0185
    static let statusCardGap: CGFloat = 0.014
    static let statusCardLineHeight: CGFloat = 1.25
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

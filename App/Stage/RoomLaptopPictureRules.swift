//
//  RoomLaptopPictureRules.swift
//  Greenroom Rooms
//
//  The audience screen on a presenter\u{2019}s laptop is the room\u{2019}s audience screen (plans/rooms/briefs/day-29-same-on-laptop.md).
//  Three ways: the laptop\u{2019}s own screen as today; this Mac\u{2019}s picture around the laptop\u{2019}s own screen, which the page
//  draws itself, sharp; or this Mac\u{2019}s finished picture. Here: which of the three, the mark each picture carries (so the
//  place and the picture change in one frame), how much is sent on a weak link, and when the page gives up.
//
//  Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

/// Where the laptop draws its own screen: shares of the page from its top left.
struct RoomLaptopPlace: Equatable {
    var rect: CGRect
    /// Corner radius as a share of the page\u{2019}s width.
    var radius: CGFloat = 0
    /// The whole screen shows inside the place; off: it fills it, cropped.
    var fit = true

    init(rect: CGRect, radius: CGFloat = 0, fit: Bool = true) {
        self.rect = rect
        self.radius = radius
        self.fit = fit
    }

    /// From page pixels, top left.
    init(pixels: CGRect, radius: CGFloat, fit: Bool, page: CGSize) {
        rect = CGRect(x: pixels.minX / page.width, y: pixels.minY / page.height,
                      width: pixels.width / page.width, height: pixels.height / page.height)
        self.radius = radius / page.width
        self.fit = fit
    }
}

enum RoomLaptopMode: Equatable {
    /// Nothing is sent: today\u{2019}s picture.
    case own
    case around(RoomLaptopPlace)
    /// `holdsYours`: this laptop\u{2019}s screen is somewhere in the picture, so "Hide my screen" covers all of it.
    case whole(holdsYours: Bool)
}

/// What is on the audience screen, as far as the choice needs it.
struct RoomLaptopFacts: Equatable {
    struct Screen: Equatable {
        var yours: Bool
        /// Page pixels, top left.
        var pixels: CGRect
        var radius: CGFloat = 0
        var fit = true
        /// A circle or a cutout: the page does not draw those.
        var odd = false
        var faded = false
    }
    /// The page said `big.picture`.
    var pageCan = true
    /// The display they share is the one the audience screen is on.
    var sharesThatDisplay = false
    var page = CGSize(width: 1920, height: 1080)
    /// The shared screens with a place of their own.
    var screens: [Screen] = []
    /// Anything else besides the screen: other parts, a coloured ground with a margin.
    var others = false
    /// Places of what is drawn over the screens, page pixels, top left.
    var over: [CGRect] = []
    /// Their screen is part of another picture here (the recording\u{2019}s, the room\u{2019}s).
    var yoursInside = false
}

/// Whether one laptop\u{2019}s sender stays. The Mac\u{2019}s own word (not on the audience screen) is taken at once; a report
/// from the page that is suddenly not live has to stay so for `grace`, so that one odd report does not end the line.
struct RoomLaptopLinks: Equatable {
    static let grace: TimeInterval = 3
    private var up = false
    private var since: TimeInterval?

    struct Step { var up: Bool; var waiting = false; var again = false }

    mutating func follow(wanted: Bool, report: StageBigReport?, now: TimeInterval) -> Step {
        guard wanted else { up = false; since = nil; return Step(up: false) }
        if RoomLaptopPictureRules.links(wanted: wanted, report: report) {
            // Back after a moment of not live: the page may have let its end of the line go.
            let again = up && since != nil
            up = true; since = nil
            return Step(up: true, again: again)
        }
        guard up, now - (since ?? now) < Self.grace else { up = false; since = nil; return Step(up: false) }
        since = since ?? now
        return Step(up: true, waiting: true)
    }
}

enum RoomLaptopPictureRules {
    static func mode(_ f: RoomLaptopFacts) -> RoomLaptopMode {
        guard f.pageCan, !f.sharesThatDisplay else { return .own }
        let holds = f.yoursInside || f.screens.contains { $0.yours }
        guard f.screens.count == 1, let screen = f.screens.first, screen.yours, !f.yoursInside else {
            return .whole(holdsYours: holds)
        }
        if !f.others && f.over.isEmpty { return .own }
        let covered = f.over.contains { overlaps($0, screen.pixels) }
        guard !covered, !screen.odd, !screen.faded, f.page.width > 0, f.page.height > 0,
              screen.pixels.width >= 1, screen.pixels.height >= 1 else { return .whole(holdsYours: true) }
        return .around(RoomLaptopPlace(pixels: screen.pixels, radius: screen.radius, fit: screen.fit, page: f.page))
    }

    /// More than a touching edge.
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let both = a.intersection(b)
        return !both.isNull && both.width > 1 && both.height > 1
    }

    /// A sender runs only for the chosen laptop, whose page is on the screen and can show this Mac\u{2019}s picture.
    static func links(wanted: Bool, report: StageBigReport?) -> Bool {
        wanted && report?.picture == true && report?.can == true && report?.state == .live
    }

    /// Sent only while that laptop really has the audience screen.
    static func sends(_ mode: RoomLaptopMode, onTheirScreen: Bool) -> Bool { onTheirScreen && mode != .own }

    /// The page keeps the last picture this long without a new one, their screen live all along; then `own`.
    static let hold: TimeInterval = 5
    static func pageGivesUp(lastPicture: TimeInterval?, now: TimeInterval) -> Bool {
        lastPicture.map { now - $0 > hold } ?? true
    }
}

/// How much is sent. The share going up comes first: a weak link lowers this, a step at a time.
struct RoomLaptopRate: Equatable {
    enum Step: Int, Equatable { case full, slow, small }
    private(set) var step = Step.full
    private var weakSince: TimeInterval?
    private var goodSince: TimeInterval?

    static let downAfter: TimeInterval = 2
    static let upAfter: TimeInterval = 10

    /// Lines of the page sent.
    var height: Int { step == .small ? 720 : 1080 }
    /// 30 only with a person or a moving picture in it, on a good link.
    func fps(moving: Bool) -> Int { step == .full && moving ? 30 : 15 }

    mutating func heard(weak: Bool, now: TimeInterval) {
        if weak {
            goodSince = nil
            guard let since = weakSince else { weakSince = now; return }
            if now - since >= Self.downAfter, let lower = Step(rawValue: step.rawValue + 1) {
                step = lower
                weakSince = now
            }
        } else {
            weakSince = nil
            guard let since = goodSince else { goodSince = now; return }
            if now - since >= Self.upAfter, let higher = Step(rawValue: step.rawValue - 1) {
                step = higher
                goodSince = now
            }
        }
    }
}

/// Carried in eight extra lines under each picture, as black and white cells: whatever frame the page shows says
/// itself where its own screen goes. Nothing can arrive early or late.
struct RoomLaptopMark: Equatable {
    var whole = false
    var holdsYours = false
    var fit = true
    /// Shares of the page, in 4096ths.
    var x = 0, y = 0, w = 0, h = 0
    var radius = 0
    /// Changes with the layout.
    var picture = 0
    /// Counts the pictures sent.
    var frame = 0

    static let cells = 96
    static let lines = 8
    private static let magic = 0b101, version = 1
    private static let widths = [3, 2, 1, 1, 1, 12, 12, 12, 12, 8, 8, 16]

    init() {}

    init?(_ mode: RoomLaptopMode, picture: Int, frame: Int) {
        switch mode {
        case .own: return nil
        case .whole(let yours): whole = true; holdsYours = yours
        case .around(let place):
            holdsYours = true
            fit = place.fit
            func part(_ v: CGFloat, _ most: Int = 4095) -> Int { min(most, max(0, Int((v * 4096).rounded()))) }
            x = part(place.rect.minX); y = part(place.rect.minY)
            // A place that reaches the far edge is 4096 wide: kept as 4095, under half a line off.
            w = part(place.rect.width); h = part(place.rect.height)
            radius = part(place.radius, 255)
        }
        self.picture = picture & 0xFF
        self.frame = frame & 0xFFFF
    }

    var place: RoomLaptopPlace? {
        guard !whole else { return nil }
        return RoomLaptopPlace(rect: CGRect(x: CGFloat(x) / 4096, y: CGFloat(y) / 4096,
                                            width: CGFloat(w) / 4096, height: CGFloat(h) / 4096),
                               radius: CGFloat(radius) / 4096, fit: fit)
    }

    /// Left to right; true is white.
    var bits: [Bool] {
        let values = [Self.magic, Self.version, whole ? 1 : 0, holdsYours ? 1 : 0, fit ? 1 : 0, x, y, w, h, radius, picture, frame]
        var out: [Bool] = []
        for (value, width) in zip(values, Self.widths) {
            for bit in stride(from: width - 1, through: 0, by: -1) { out.append((value >> bit) & 1 == 1) }
        }
        let check = Self.crc(out)
        for bit in stride(from: 7, through: 0, by: -1) { out.append((check >> bit) & 1 == 1) }
        return out
    }

    /// Nil: not a mark, or one that did not come through whole. The page then keeps what it had.
    init?(bits: [Bool]) {
        guard bits.count == Self.cells else { return nil }
        let body = Array(bits.dropLast(8))
        guard bits.suffix(8).reduce(0, { $0 << 1 | ($1 ? 1 : 0) }) == Self.crc(body) else { return nil }
        var at = 0
        let v = Self.widths.map { width -> Int in
            defer { at += width }
            return body[at..<at + width].reduce(0) { $0 << 1 | ($1 ? 1 : 0) }
        }
        guard v[0] == Self.magic, v[1] == Self.version else { return nil }
        whole = v[2] == 1; holdsYours = v[3] == 1; fit = v[4] == 1
        x = v[5]; y = v[6]; w = v[7]; h = v[8]; radius = v[9]; picture = v[10]; frame = v[11]
    }

    /// CRC-8, polynomial 0x07, over the bits as they come.
    static func crc(_ bits: [Bool]) -> Int {
        var c = 0
        for bit in bits {
            let top = ((c >> 7) & 1) ^ (bit ? 1 : 0)
            c = (c << 1) & 0xFF
            if top == 1 { c ^= 0x07 }
        }
        return c
    }
}

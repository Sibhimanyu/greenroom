//
//  RoomLaptopSend.swift
//  Greenroom Rooms
//
//  Sending the audience screen to the presenter\u{2019}s laptop that has it (plans/rooms/briefs/day-29-same-on-laptop.md).
//  `RoomLaptopFeed` holds what is on that screen, told by `LiveAudiencePicture` (a page of parts) or the program (a
//  layout of the room\u{2019}s own). `RoomLaptopSend` is one laptop\u{2019}s sender: it opens a second line only while
//  `RoomLaptopPictureRules` says this Mac\u{2019}s picture is wanted, draws the picture with its mark, and closes it again.
//  The line itself is behind `RoomLaptopWire`. Audience content only: no own view, private message or team chat is
//  ever a source here.
//

import CoreImage
import CoreVideo
import Foundation
import Metal

/// The live pictures a page takes, any thread.
struct RoomLaptopSources {
    var screen: () -> CIImage?
    var people: () -> [UInt32: PeopleFrame]
    var second: () -> CVPixelBuffer?
}

final class RoomLaptopFeed: @unchecked Sendable {
    static let shared = RoomLaptopFeed()

    struct Picture { var image: CIImage; var mode: RoomLaptopMode; var moving: Bool }

    private let lock = NSLock()
    private var parts: (content: RoomAudienceFeed.Content, onlyScreen: Bool)?
    private var own = false
    private var yours = false
    /// The own layout as the program last drew it.
    private var shot: (mode: RoomLaptopMode, image: CIImage)?
    private var sources: RoomLaptopSources?
    private var senders = 0
    private var guests: [UInt32: (time: Int64, picture: CIImage)] = [:]

    /// A sender is running: only then is a second picture of an own layout made.
    var wanted: Bool { lock.lock(); defer { lock.unlock() }; return senders > 0 }
    func join() { lock.lock(); senders += 1; lock.unlock() }
    func leave() { lock.lock(); senders = max(0, senders - 1); if senders == 0 { shot = nil; guests = [:] }; lock.unlock() }

    /// A page of chosen parts. `yours`: the shared screen is that laptop\u{2019}s. Reactions are the page\u{2019}s to draw.
    func show(_ content: RoomAudienceFeed.Content, onlyScreen: Bool, yours: Bool, sources: RoomLaptopSources) {
        var content = content
        content.rising = nil
        lock.lock(); defer { lock.unlock() }
        parts = (content, onlyScreen); own = false; shot = nil
        self.yours = yours; self.sources = sources
    }

    /// A layout of the room\u{2019}s own: the program offers each picture of it.
    func showOwn(yours: Bool, sources: RoomLaptopSources) {
        lock.lock(); defer { lock.unlock() }
        if !own || self.yours != yours { shot = nil }
        parts = nil; own = true
        self.yours = yours; self.sources = sources
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        parts = nil; own = false; shot = nil; sources = nil; yours = false; guests = [:]
    }

    /// From the program\u{2019}s queue. `made` nil: the layout waits and `full` stands in. `draw` draws a shot as `full` was.
    func offer(_ made: ResolvedShot?, on page: CGSize, full: CIImage, draw: (ResolvedShot) -> CIImage) {
        lock.lock()
        let wanted = own && senders > 0, yours = self.yours
        lock.unlock()
        guard wanted else { return }
        var mode = RoomLaptopMode.whole(holdsYours: false)
        var image = full
        if let made {
            mode = RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(made, on: page, yours: yours))
            if case .around = mode { image = draw(RoomLaptopPictureDraw.withoutScreen(made)) }
        }
        lock.lock(); if own { shot = (mode, image) }; lock.unlock()
    }

    /// Cheap: nothing is drawn. Nil: not known yet, a layout of the room\u{2019}s own that has not been drawn since it
    /// changed. That is never `own`: whose screen is where is not guessed.
    func mode() -> RoomLaptopMode? {
        lock.lock(); defer { lock.unlock() }
        if own { return shot?.mode }
        guard let parts else { return .own }
        return RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(parts.content, onlyScreen: parts.onlyScreen, yours: yours))
    }

    /// The picture to send now, nil while none is.
    func picture() -> Picture? {
        guard let mode = mode(), mode != .own else { return nil }
        lock.lock()
        let parts = parts, shot = own ? shot : nil, sources = sources
        var held = guests
        lock.unlock()
        if let shot { return Picture(image: shot.image, mode: shot.mode, moving: true) }
        guard let parts, let sources else { return nil }
        let content = ProjectorRenderer.withGuests(parts.content, frames: sources.people(), held: &held, second: sources.second)
        lock.lock(); if senders > 0 { guests = held }; lock.unlock()
        let recording = content.slots.contains { if case .recording = $0.source { return true } else { return false } }
        let image: CIImage
        var moving = content.moves || recording
        if case .around = mode {
            image = RoomLaptopPictureDraw.withoutScreen(content, me: content.ownCamera?())
        } else {
            image = RoomAudienceFeed.compose(content, screen: content.wantsScreen ? sources.screen() : nil, me: content.ownCamera?())
            moving = moving || content.wantsScreen
        }
        return Picture(image: image, mode: mode, moving: moving)
    }
}

/// The second line to one laptop\u{2019}s page. Every call comes on the sender\u{2019}s queue.
protocol RoomLaptopWire: AnyObject {
    /// The page has its end: pictures may go.
    var ready: Bool { get }
    /// It failed: another is made.
    var dead: Bool { get }
    /// The network can\u{2019}t take what is sent.
    var weak: Bool { get }
    func heard(_ word: StagePictureWord)
    func send(_ buffer: CVPixelBuffer)
    func close()
}

final class RoomLaptopSend: @unchecked Sendable {
    private let feed: RoomLaptopFeed
    private let make: () -> RoomLaptopWire
    private let say: (String) -> Void
    private let log: (String) -> Void
    /// The page may hold a picture, from this sender or an earlier one: only an \u{201C}off\u{201D} takes it away.
    private var told = true
    private var up = false
    private var size = ""
    private let queue = DispatchQueue(label: "greenroom.stage.laptoppicture", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var wire: RoomLaptopWire?
    private var joined = false
    private var rate = RoomLaptopRate()
    private var retryAt: TimeInterval = 0
    private var last: TimeInterval = 0
    private var mode = RoomLaptopMode.own
    private var picture = 0, frame = 0
    private var pool: (size: CGSize, pool: StageBufferPool?)?
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB]
        return MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }()
    static let retry: TimeInterval = 2

    init(feed: RoomLaptopFeed = .shared, make: @escaping () -> RoomLaptopWire, say: @escaping (String) -> Void,
         log: @escaping (String) -> Void = { _ in }) {
        self.feed = feed
        self.make = make
        self.say = say
        self.log = log
    }

    func start() {
        queue.sync {
            guard timer == nil else { return }
            join()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / 30, leeway: .milliseconds(4))
            t.setEventHandler { [weak self] in self?.tick(ProcessInfo.processInfo.systemUptime) }
            t.resume()
            timer = t
        }
    }

    /// The presenter left, the room closed, or the screen is no longer theirs: no timer, no line, nothing encoded.
    func stop(_ why: String = "the sender stopped") {
        queue.sync {
            timer?.cancel(); timer = nil
            off(why)
            if joined { joined = false; feed.leave() }
        }
    }

    /// A new line, the page keeping the picture it has.
    func relink() { queue.async { [self] in if wire != nil { close(); retryAt = 0; log("line made again") } } }

    func heard(_ word: StagePictureWord) { queue.async { [self] in wire?.heard(word) } }

    /// The tests\u{2019}: one turn of the timer, and what is running.
    func step(at now: TimeInterval) { queue.sync { join(); tick(now) } }
    var isTicking: Bool { queue.sync { timer != nil } }
    var isEncoding: Bool { queue.sync { wire != nil } }

    private func join() { if !joined { joined = true; feed.join() } }

    /// The line alone. The page is told nothing: it keeps the last picture until another line brings a new one.
    private func close() {
        wire?.close()
        wire = nil
        up = false
    }

    /// On purpose: the line goes and so does the page\u{2019}s picture.
    private func off(_ why: String) {
        close()
        guard told else { return }
        told = false
        say(StageControlWords.picture(on: false))
        log("off: " + why)
    }

    private func tick(_ now: TimeInterval) {
        // Not known yet: the line and the picture the page has stay, and nothing new is made or sent.
        guard let next = feed.mode() else { return }
        if next != mode {
            if Self.name(next) != Self.name(mode) { log("mode " + Self.name(next)) }
            mode = next; picture += 1; last = 0
        }
        if next == .own { off("their own screen alone"); return }
        if wire?.dead == true { close(); retryAt = now + Self.retry; log("line dead, another in \(Int(Self.retry)) s; the page keeps the last picture") }
        guard let wire else {
            guard now >= retryAt else { return }
            self.wire = make()
            rate = RoomLaptopRate()
            told = true
            say(StageControlWords.picture(on: true))
            log("on: a line opened")
            return
        }
        guard wire.ready else { return }
        if !up { up = true; log("line up") }
        rate.heard(weak: wire.weak, now: now)
        let sized = "\(rate.height) lines\(wire.weak ? ", weak link" : "")"
        if sized != size { size = sized; log("sending " + sized) }
        // A timer\u{2019}s turn is a little early or late: within a quarter of a turn it is due.
        guard now - last >= 1.0 / Double(rate.fps(moving: true)) - 0.008, let shown = feed.picture() else { return }
        if !shown.moving, now - last < 1.0 / Double(rate.fps(moving: false)) - 0.008 { return }
        guard let buffer = buffer(for: shown, height: rate.height) else { return }
        last = now
        wire.send(buffer)
    }

    private static func name(_ mode: RoomLaptopMode) -> String {
        switch mode {
        case .own: return "own"
        case .around: return "around"
        case .whole: return "whole"
        }
    }

    /// The picture with its mark, at the size sent.
    func buffer(for shown: RoomLaptopFeed.Picture, height: Int) -> CVPixelBuffer? {
        frame += 1
        guard let mark = RoomLaptopMark(shown.mode, picture: picture, frame: frame) else { return nil }
        let size = RoomLaptopPictureDraw.sent(shown.image.extent.size, height: height)
        if pool?.size != size { pool = (size, StageBufferPool(size: size)) }
        guard let buffer = pool?.pool?.make() else { return nil }
        context.render(RoomLaptopPictureDraw.marked(shown.image, mark: mark, size: size), to: buffer,
                       bounds: CGRect(origin: .zero, size: size), colorSpace: sRGB)
        PictureKit.saysItsColours(buffer, true)
        return buffer
    }
}

/// The reactions rising over the audience screen, as the page is told to draw them (`RoomFloatRules`\u{2019} numbers).
enum RoomLaptopFloats {
    /// Places and sizes are shares of the page from its top left; `wait` is seconds until one starts.
    static func words(_ floats: [RoomFloat], at now: Double, page: CGSize, parts: RoomFloatParts, still: Bool) -> String? {
        let lanes = RoomFloatRules.lanes(canvas: page, parts: parts)
        let list: [[String: Any]] = floats.compactMap { one in
            guard one.t + RoomFloatRules.life > now, let x = lanes.x(one.u) else { return nil }
            func within(_ r: ClosedRange<Double>, _ salt: Int) -> Double {
                r.lowerBound + (r.upperBound - r.lowerBound) * RoomFloatRules.unit(one.id, salt)
            }
            return ["id": one.id, "emoji": one.emoji, "x": Double(x / page.width), "bottom": Double(lanes.bottom / page.height),
                    "size": RoomFloatRules.size * within(RoomFloatRules.sizes, 101), "sway": within(RoomFloatRules.sway, 104),
                    "phase": 6.28 * RoomFloatRules.unit(one.id, 103), "stillUp": 0.5 * RoomFloatRules.unit(one.id, 102),
                    "wait": one.t - now]
        }
        guard !list.isEmpty else { return nil }
        return StageControlWords.json(["type": "floats", "list": list, "still": still, "aspect": Double(page.width / page.height), "life": RoomFloatRules.life,
                                       "rise": RoomFloatRules.rise, "foot": RoomFloatRules.foot, "slowing": RoomFloatRules.slowing,
                                       "opacity": RoomFloatRules.opacity, "fadeIn": RoomFloatRules.fadeIn,
                                       "fadeFrom": RoomFloatRules.fadeFrom])
    }
}

extension StageControlWords {
    /// The second picture: the page is to open its line, or to put today\u{2019}s picture back.
    static func picture(on: Bool) -> String { json(["type": "picture", "on": on]) }
    static func picture(answer sdp: String) -> String { json(["type": "picture", "answer": sdp]) }
    static func picture(ice candidate: String, mid: String?, line: Int) -> String {
        json(["type": "picture", "ice": ["candidate": candidate, "sdpMid": mid ?? "0", "sdpMLineIndex": line]])
    }
}

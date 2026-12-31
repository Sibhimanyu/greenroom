//
//  PersonMatte.swift
//  Greenroom
//
//  THE one owner of cutting you out, one per camera: a frame in; a mask and the picture to show it on out, and which way
//  it was made. The two ways live behind it:
//
//   - a green screen behind you, whenever there is one: the key decides inside the screen, on this very frame, and person
//     finding only speaks for what is outside the screen's edges. A screen that fills the picture is removed plainly
//     (R67.9, `ScreenFill`): the key alone, so hands and things held far from the body are kept, and no person finding;
//   - else person finding, its mask of this frame fitted to this frame's picture. Nothing is mixed over time (only where
//     the picture did not move, against flicker), so nothing trails.
//
//  The person is looked for at most 15 times a second (10 while a look costs over 20 ms), and the last look's mask is
//  fitted to each frame between, to that frame's own edges. The frame queue is held while a frame is worked: a camera
//  drops what arrives meanwhile. Used from one queue only.
//

import CoreVideo
import Foundation

/// What `PersonMatte` asks of person finding (`PersonFinder`; a test gives its own).
protocol PersonFinding: AnyObject {
    func find(_ frame: CVPixelBuffer) -> CVPixelBuffer?
    func reset()
}

extension PersonFinder: PersonFinding {}

final class PersonMatte {

    enum Way: Equatable { case greenScreen, personFinding }

    struct Result {
        /// The picture the mask belongs to: the frame itself, or the frame with the screen's light taken off your edge.
        let picture: CVPixelBuffer
        /// One component, 8 bits, to be read through `CameraEffects.softMask`. Nil: nothing could be made of this frame.
        let mask: CVPixelBuffer?
        let way: Way
    }

    /// The screen last seen by each camera, so that a room opens with it.
    struct Memory {
        var load: (String) -> ScreenModel.Key?
        var save: (String, ScreenModel.Key?) -> Void

        static let none = Memory(load: { _ in nil }, save: { _, _ in })
        static let standard = Memory(
            load: { id in
                guard let v = UserDefaults.standard.array(forKey: "greenScreen.\(id)") as? [Double], v.count == 3 else { return nil }
                return ScreenModel.Key(chroma: .init(r: Float(v[0]), b: Float(v[1])), spread: Float(v[2]))
            },
            save: { id, key in
                UserDefaults.standard.set(key.map { [Double($0.chroma.r), Double($0.chroma.b), Double($0.spread)] }, forKey: "greenScreen.\(id)")
            })
    }

    /// "Camera 1" / "Camera 2", for the log.
    let label: String
    private let cameraID: String
    private let log: (String) -> Void
    private let memory: Memory
    /// Nil for a phone, which has the screen's way only (R67.6).
    private let finder: PersonFinding?
    private lazy var gpu = MatteGPU()
    private var watch = GreenScreenWatch()
    private var model: ScreenModel?
    private var lookGate = IntervalGate()
    private var fill = ScreenFill()
    private var coverageGate = IntervalGate()
    private var costMeter = SegmentationCostMeter()

    /// The last mask found and the size of the frame it was found in, reused until the next look is due.
    private var lastFound: (mask: CVPixelBuffer, width: Int, height: Int)?
    private var findGate = IntervalGate()
    private var findTook: TimeInterval = 0
    /// What a look is timed with; a test sets its own.
    var clock: () -> TimeInterval = { CFAbsoluteTimeGetCurrent() }
    /// Looks no closer together than this; the slack lets a camera's own clock wobble without losing a turn.
    static let findInterval: TimeInterval = 1.0 / 15 - 0.005, slowFindInterval: TimeInterval = 1.0 / 10 - 0.005
    static let slowFind: TimeInterval = 0.020

    init(label: String, cameraID: String, findsPerson: Bool = true, finder: PersonFinding? = nil, memory: Memory = .standard,
         log: @escaping (String) -> Void) {
        self.label = label
        self.cameraID = cameraID
        self.memory = memory
        self.log = log
        self.finder = findsPerson ? finder ?? PersonFinder() : nil
        // The kernels compile once; not on the first frame's time.
        DispatchQueue.global(qos: .userInitiated).async { MatteGPU.warmUp() }
    }

    /// A green screen is in use for this camera now.
    var greenScreenInUse: Bool { watch.isFound }
    /// R67.9: the screen fills the picture, so it is removed plainly.
    var removingPlainly: Bool { fill.plain }

    /// Nothing asked for a mask any more, or the camera restarted: start again (from what is remembered).
    func reset() {
        if watch.isFound { log("\(label): green screen forgotten (nothing uses the mask now).") }
        watch.reset(); model = nil; lookGate.reset(); costMeter.reset(); fill.reset(); coverageGate.reset()
        forgetFound()
        finder?.reset(); gpu?.reset()
    }

    func matte(_ frame: CVPixelBuffer, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Result {
        let began = CFAbsoluteTimeGetCurrent()
        let way: Way = watch.isFound ? .greenScreen : .personFinding
        guard let gpu else { return Result(picture: frame, mask: nil, way: way) }
        // R67.9: a plain picture asks nobody where the person is.
        let asked = fill.findsPerson
        var found = asked ? maskOfPerson(in: frame, now: now) : nil
        var person = found.flatMap(Self.plane(from:))
        let width = ScreenModel.width
        let height = ScreenModel.height(for: CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame))
        // With a screen every frame is read; without one, ten times a second. A plain picture is looked over for the
        // screen's going as rarely.
        let due = lookGate.due(now: now, interval: watch.isFound && fill.findsPerson ? 0 : GreenScreenRules.lookInterval)
        let small = (watch.isFound || due) ? gpu.shrink(frame, width: width, height: height) : nil
        if let small, due { decide(small, width, height, person: person, now: now) }
        var plain: Float = 0
        if watch.isFound, finder != nil {
            if let small, coverageGate.due(now: now, interval: GreenScreenRules.coverageInterval) {
                cover(small, width, height, person: person, now: now)
            }
            plain = fill.step(now: now)
        }
        // The guard is wanted again (the room shows, or the screen has gone): on this very frame, with a fresh memory.
        if !asked, fill.findsPerson {
            finder?.reset()
            forgetFound()
            found = maskOfPerson(in: frame, now: now)
            person = found.flatMap(Self.plane(from:))
        }

        var screen: MatteGPU.Screen?
        if watch.isFound, let small, var current = model {
            let flags = current.update(bgra: small, width: width, height: height, person: person, plain: plain >= 1)
            model = current
            screen = MatteGPU.Screen(colours: current.colours, flags: flags.bytes, tolerance: current.key.tolerance, plain: plain)
        }
        // A phone without a screen has no mask at all.
        guard screen != nil || finder != nil, let made = gpu.matte(frame, found: found, screen: screen) else {
            return Result(picture: frame, mask: nil, way: .personFinding)
        }
        if screen != nil {
            if let average = costMeter.add(CFAbsoluteTimeGetCurrent() - began), costMeter.due(now: began, every: 300) {
                log("\(label): the green screen key costs \(String(format: "%.1f", average)) ms a frame (average of \(SegmentationCostMeter.window)).")
            }
        } else { costMeter.reset() }
        return Result(picture: made.picture, mask: made.mask, way: screen == nil ? .personFinding : .greenScreen)
    }

    /// The person's mask for this frame: found now, or the last one while the next look is not due.
    private func maskOfPerson(in frame: CVPixelBuffer, now: TimeInterval) -> CVPixelBuffer? {
        guard let finder else { return nil }
        let width = CVPixelBufferGetWidth(frame), height = CVPixelBufferGetHeight(frame)
        let due = findGate.due(now: now, interval: findTook > Self.slowFind ? Self.slowFindInterval : Self.findInterval)
        if !due, let last = lastFound, last.width == width, last.height == height { return last.mask }
        let began = clock()
        let found = finder.find(frame)
        findTook = clock() - began
        RoomPictureCount.shared.add(.matte)
        lastFound = found.map { ($0, width, height) }
        return found
    }

    private func forgetFound() {
        lastFound = nil; findGate.reset(); findTook = 0
    }

    /// Found, lost, or as before.
    private func decide(_ small: [UInt8], _ width: Int, _ height: Int, person: GreenScreenRules.Plane?, now: TimeInterval) {
        // On the first look at a camera, what it saw last time is checked first: no waiting if it is still there.
        if !watch.looked, let known = memory.load(cameraID) {
            let look = ScreenModel.look(bgra: small, width: width, height: height, person: person, known: known)
            if look.share >= GreenScreenRules.rememberedAt {
                watch.take()
                use(known)
                return
            }
        }
        let look = ScreenModel.look(bgra: small, width: width, height: height, person: person, known: model?.key)
        switch watch.ingest(found: look.found, gone: look.share <= GreenScreenRules.lostAt, now: now) {
        case .found?:
            if let key = look.key { use(key) }
        case .lost?:
            model = nil
            fill.reset(); coverageGate.reset()
            memory.save(cameraID, nil)
            log("\(label): green screen gone; finding the person instead.")
        case nil:
            break
        }
    }

    /// R67.9: does the screen fill the picture? Going plain takes a look round the person; staying plain only a look at
    /// the edges, since nobody is looked for then. The edges go first: a screen that fills only part fails there.
    private func cover(_ small: [UInt8], _ width: Int, _ height: Int, person: GreenScreenRules.Plane?, now: TimeInterval) {
        let full: Bool
        if fill.plain {
            full = GreenScreenRules.fillsEdges(bgra: small, width: width, height: height, share: GreenScreenRules.edgeStaysAt)
        } else {
            full = GreenScreenRules.fillsEdges(bgra: small, width: width, height: height, share: GreenScreenRules.edgeFillsAt)
                && person.map { GreenScreenRules.fillsAround(bgra: small, width: width, height: height, person: $0) } == true
        }
        if fill.ingest(full: full, now: now) {
            log(full ? "\(label): the green screen fills the picture; person finding is off."
                     : "\(label): the green screen no longer fills the picture; person finding helps again.")
        }
    }

    private func use(_ key: ScreenModel.Key) {
        model = ScreenModel(key: key)
        gpu?.reset()
        memory.save(cameraID, key)
        log("\(label): green screen found; cutting out with it.")
    }

    /// A one-component mask buffer as a plane, rows as stored (top first for Vision).
    static func plane(from buffer: CVPixelBuffer) -> GreenScreenRules.Plane? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        var plane = GreenScreenRules.Plane(width: w, height: h)
        plane.bytes.withUnsafeMutableBufferPointer { out in
            for y in 0..<h { (out.baseAddress! + y * w).update(from: base + y * row, count: w) }
        }
        return plane
    }
}

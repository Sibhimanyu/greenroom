//
//  ProjectorRenderer.swift
//  Greenroom
//
//  The Projector's picture (docs/specs/studio-recording.md R54.4): the screen alone, aspect-fit and centred on
//  pure black, corner to corner of the 1920x1080 buffer, like a native HDMI feed. No frame, rounding, blur,
//  background design, overlay or camera. The picture is the program's screen slot (`ShotDrawing.screenPicture`
//  from `ProgramCompositor.previewInputs`; in Stage that is the presentation feed, cards included). It draws on
//  its OWN serial queue, on arrival of a new screen picture, up to 60 fps (S18, R54.8; a slow 2/s fallback keeps cards and
//  the waiting card fresh), so it never touches the Stage's or the program's queue. It exists only
//  while a Projector window is placed and a session runs (the coordinator hands the program to `RoomScreen`,
//  which owns this); with no screen picture it draws a calm "waiting" card, with no program the window
//  shows its placeholder instead.
//
import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class ProjectorRenderer {
    private weak var program: ProgramCompositor?
    private let queue = DispatchQueue(label: "greenroom.stage.projector", qos: .userInitiated)
    private let context: CIContext
    private let drawing = ShotDrawing()   // queue only
    private let pool: StageBufferPool?
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var timer: DispatchSourceTimer?   // main/caller side: its handler runs on the queue
    /// Called on the render queue with each finished frame.
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?

    init(program: ProgramCompositor) {
        self.program = program
        pool = StageBufferPool(size: DirectorRules.programSize)
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB]
        if let device = MTLCreateSystemDefaultDevice() { context = CIContext(mtlDevice: device, options: options) }
        else { context = CIContext(options: options) }
    }

    // MARK: Pacing (S18, R54.8)

    private let flagLock = NSLock()
    private var arrivalQueued = false            // flagLock
    private var lastDraw: TimeInterval?          // queue only
    private var arrivedSinceDraw = false         // queue only
    private var waitTimer: DispatchSourceTimer?  // queue only
    private var running = false                  // queue only
    private var drawn = 0, drawnSince = ProcessInfo.processInfo.systemUptime   // flagLock: achieved fps, for the health log

    /// Draws on arrival of a new screen picture (the program's feed tells it), at most 60 times a second, plus a slow
    /// fallback tick for cards and placeholders. While running, the owner's screen is captured at up to 60 fps.
    func start() {
        guard timer == nil else { return }
        queue.async { [self] in running = true }   // first on the queue: the timer's first event follows it
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: ProjectorPacing.fallbackInterval, leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.fallbackTick() }
        t.resume()
        timer = t
        program?.startProjectorFeed { [weak self] in self?.arrived() }
    }

    func stop() {
        program?.stopProjectorFeed()
        timer?.cancel(); timer = nil
        queue.async { [self] in running = false; waitTimer?.cancel(); waitTimer = nil }
    }

    deinit { timer?.cancel() }

    /// Any thread, on every new picture: one flag and one hop, however many arrive before the queue runs.
    private func arrived() {
        flagLock.lock()
        let hop = !arrivalQueued
        arrivalQueued = true
        flagLock.unlock()
        if hop { queue.async { [self] in handleArrival() } }
    }

    private func handleArrival() {
        flagLock.lock(); arrivalQueued = false; flagLock.unlock()
        guard running else { return }
        arrivedSinceDraw = true
        pace()
    }

    private func fallbackTick() {
        guard running else { return }
        pace()
    }

    private func pace() {
        let now = ProcessInfo.processInfo.systemUptime
        switch ProjectorPacing.decide(now: now, lastDraw: lastDraw, arrived: arrivedSinceDraw) {
        case .now: draw(at: now)
        case .idle: break
        case .wait(let seconds):
            guard waitTimer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + seconds, leeway: .microseconds(500))
            t.setEventHandler { [weak self] in
                guard let self else { return }
                self.waitTimer?.cancel(); self.waitTimer = nil
                if self.running { self.draw(at: ProcessInfo.processInfo.systemUptime) }
            }
            t.resume()
            waitTimer = t
        }
    }

    /// Frames per second drawn since the last call (any thread, never waits on a draw; the health log, every 5 s).
    func takeAchievedFPS() -> Double {
        flagLock.lock(); defer { flagLock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let fps = drawn > 0 ? Double(drawn) / max(now - drawnSince, 0.001) : 0
        drawn = 0; drawnSince = now
        return fps
    }

    private func draw(at now: TimeInterval) {
        lastDraw = now; arrivedSinceDraw = false
        flagLock.lock(); drawn += 1; flagLock.unlock()
        waitTimer?.cancel(); waitTimer = nil   // a draw already served the picture a pending wait was for
        guard let program, var raw = program.previewInputs(), let buffer = pool?.make() else { return }
        // The picture comes from the Stage now, not from the tick that built `raw` (up to 33 ms older); the layout still
        // decides whether a screen shows at all.
        if raw.layers?.screen != nil, let fresh = program.projectorScreen() { raw.layers?.screen = fresh }
        let size = DirectorRules.programSize
        let canvas = CGRect(origin: .zero, size: size)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        let image: CIImage
        // S15.8: an own slide on air in the recording is the room screen's picture too, read from the same feed.
        // The cards are on top of it, and they show even when the layout has no screen (owner, 2026-12-16).
        let layoutScreen = drawing.screenPicture(raw)
        let fromFeed = PresentationFeed.shared.projectorPicture(layoutShowsScreen: layoutScreen != nil)
        let choice = RoomScreenRules.picture(feedPictureFirst: fromFeed != nil, layoutShowsScreen: layoutScreen != nil)
        let picked = choice == .feed ? fromFeed : (choice == .screen ? layoutScreen : nil)
        if let screen = picked, screen.extent.width > 0, screen.extent.height > 0 {
            let fit = RoomScreenRules.fitRect(content: screen.extent.size, in: size)
            let k = fit.width / screen.extent.width
            image = screen
                .transformed(by: CGAffineTransform(translationX: -screen.extent.minX, y: -screen.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: k, y: k))
                .transformed(by: CGAffineTransform(translationX: fit.minX, y: fit.minY))
                .composited(over: black)
        } else {
            image = waiting ?? black
        }
        context.render(image, to: buffer, bounds: canvas, colorSpace: sRGB)
        onFrame?(buffer, CMClockGetTime(CMClockGetHostTimeClock()))
    }

    /// The calm card for a session with no screen picture yet (made once).
    private lazy var waiting: CIImage? = Self.card(caption: "Waiting for the screen.").map { CIImage(cvPixelBuffer: $0) }

    /// R54: what the Projector shows with no session running: a calm card on the ink backdrop, never the desktop
    /// (an own capture of the shared display could show notes). DESIGN.md neutrals only.
    static func placeholder() -> CVPixelBuffer? { card(caption: "The screen shows here while a meeting runs.") }

    private static func card(caption text: String) -> CVPixelBuffer? {
        guard let buffer = StageBufferPool(size: DirectorRules.programSize, minimumBuffers: 1)?.make() else { return nil }
        let size = DirectorRules.programSize
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                 bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(srgbRed: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        let title = NSAttributedString(string: "Audience screen", attributes: [
            .font: NSFont.systemFont(ofSize: 64, weight: .semibold), .foregroundColor: NSColor.white])
        let caption = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor(srgbRed: 152.0 / 255, green: 162.0 / 255, blue: 179.0 / 255, alpha: 1)])
        title.draw(at: NSPoint(x: (size.width - title.size().width) / 2, y: size.height / 2 + 4))
        caption.draw(at: NSPoint(x: (size.width - caption.size().width) / 2, y: size.height / 2 - 48))
        return buffer
    }
}

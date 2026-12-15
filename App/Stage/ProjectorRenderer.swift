//
//  ProjectorRenderer.swift
//  Greenroom
//
//  The Projector's picture (docs/specs/studio-recording.md R54.4): the screen alone, aspect-fit and centred on
//  pure black, corner to corner of the 1920x1080 buffer, like a native HDMI feed. No frame, rounding, blur,
//  background design, overlay or camera. The picture is the program's screen slot (`ShotDrawing.screenPicture`
//  from `ProgramCompositor.previewInputs`; in Stage that is the presentation feed, cards included). It draws on
//  its OWN serial queue at 30 fps, so it never touches the Stage's or the program's queue. It exists only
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
    private var timer: DispatchSourceTimer?
    /// Called on the render queue with each finished frame.
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?

    init(program: ProgramCompositor) {
        self.program = program
        pool = StageBufferPool(size: DirectorRules.programSize)
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB]
        if let device = MTLCreateSystemDefaultDevice() { context = CIContext(mtlDevice: device, options: options) }
        else { context = CIContext(options: options) }
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 30, leeway: .milliseconds(5))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func stop() { timer?.cancel(); timer = nil }

    deinit { timer?.cancel() }

    private func tick() {
        guard let program, let raw = program.previewInputs(), let buffer = pool?.make() else { return }
        let size = DirectorRules.programSize
        let canvas = CGRect(origin: .zero, size: size)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        let image: CIImage
        if let screen = drawing.screenPicture(raw), screen.extent.width > 0, screen.extent.height > 0 {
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
        let title = NSAttributedString(string: "Projector", attributes: [
            .font: NSFont.systemFont(ofSize: 64, weight: .semibold), .foregroundColor: NSColor.white])
        let caption = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor(srgbRed: 152.0 / 255, green: 162.0 / 255, blue: 179.0 / 255, alpha: 1)])
        title.draw(at: NSPoint(x: (size.width - title.size().width) / 2, y: size.height / 2 + 4))
        caption.draw(at: NSPoint(x: (size.width - caption.size().width) / 2, y: size.height / 2 - 48))
        return buffer
    }
}

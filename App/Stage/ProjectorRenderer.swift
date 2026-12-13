//
//  ProjectorRenderer.swift
//  Greenroom
//
//  The Projector's picture (docs/specs/studio-recording.md R54): the scene on air, drawn again without
//  any picture of the owner's camera, for the people in the room. It reads the program's newest inputs
//  (`ProgramCompositor.previewInputs`, `currentShot`) and draws with `ShotDrawing` on its OWN serial
//  queue at 30 fps into 1920x1080 buffers, so it never touches the Stage's or the program's queue. It
//  exists only while a Projector window is placed and a session runs (the coordinator hands the program
//  to `RoomScreen`, which owns this); with nothing to draw from it draws nothing, and the window shows
//  its calm placeholder instead.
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

    /// The program's inputs with the owner's camera left out: no source says the camera is on, and the
    /// drawing is told to leave it out of Me and of name cards too.
    static func inputs(leavingOutCamera input: ShotDrawing.Inputs) -> ShotDrawing.Inputs {
        var out = input
        out.sources = out.sources.withoutOwnCamera
        out.camera2 = nil
        out.hidesOwnCamera = true
        return out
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
        let inputs = Self.inputs(leavingOutCamera: raw)
        let shot = program.currentShot
        let image = drawing.applyOverlays(to: drawing.picture(for: shot, inputs), inputs.overlay, shot: shot, sources: inputs.sources)
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: DirectorRules.programSize), colorSpace: sRGB)
        onFrame?(buffer, CMClockGetTime(CMClockGetHostTimeClock()))
    }

    /// R54: what the Projector shows with no session running: a calm card on the ink backdrop, never the desktop
    /// (an own capture of the shared display could show notes). DESIGN.md neutrals only.
    static func placeholder() -> CVPixelBuffer? {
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
        let caption = NSAttributedString(string: "The recording shows here while a meeting runs, without your camera.", attributes: [
            .font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor(srgbRed: 152.0 / 255, green: 162.0 / 255, blue: 179.0 / 255, alpha: 1)])
        title.draw(at: NSPoint(x: (size.width - title.size().width) / 2, y: size.height / 2 + 4))
        caption.draw(at: NSPoint(x: (size.width - caption.size().width) / 2, y: size.height / 2 - 48))
        return buffer
    }
}

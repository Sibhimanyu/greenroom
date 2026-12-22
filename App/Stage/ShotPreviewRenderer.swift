//
//  ShotPreviewRenderer.swift
//  Greenroom
//
//  The live previews on the Studio panel's tiles (docs/specs/studio-recording.md, R20.5). Each
//  requested shot is drawn at 320x180 at most, 5 times a second, on THIS class's own serial queue,
//  with the same drawing as the program (`ShotDrawing`) from the program's newest people, share and
//  layer frames (`ProgramCompositor.previewInputs`). It never touches the Stage's or the program's
//  render queue, draws only the tiles the panel says are visible, and does nothing at all with
//  none requested. Pictures go to `onPictures` on the main queue as CGImages.
//

import CoreImage
import Foundation

final class ShotPreviewRenderer {
    struct Request: Equatable {
        let id: String
        let shot: Shot
        /// The picture's size against the program's 1920x1080 (the tiles' 1/6 unless the editor asks for more).
        var scale: CGFloat = ShotPreviewRenderer.scale
    }

    private weak var program: ProgramCompositor?
    private let queue = DispatchQueue(label: "greenroom.stage.shotpreviews", qos: .utility)
    private let context: CIContext
    private let drawing = ShotDrawing()   // queue only
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let lock = NSLock()
    private var requests: [Request] = []
    private var timer: DispatchSourceTimer?
    /// Main queue.
    var onPictures: (([String: CGImage]) -> Void)?

    /// 1/6 of the program: 320x180.
    static let scale = ShotTileRules.previewSize.width / DirectorRules.programSize.width

    init(program: ProgramCompositor) {
        self.program = program
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB]
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    /// The tiles to draw: the visible ones only. Replaces the last list.
    func setRequests(_ next: [Request]) {
        lock.lock(); requests = next; lock.unlock()
        program?.setPreviewShots(next.map(\.shot), for: ObjectIdentifier(self))
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / Double(ShotTileRules.previewFramesPerSecond), leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        program?.setPreviewShots([], for: ObjectIdentifier(self))
    }

    deinit {
        timer?.cancel()
        program?.setPreviewShots([], for: ObjectIdentifier(self))
    }

    private func tick() {
        lock.lock(); let wanted = requests; lock.unlock()
        guard !wanted.isEmpty, let inputs = program?.previewInputs() else { return }
        var out: [String: CGImage] = [:]
        for r in wanted {
            let bounds = CGRect(x: 0, y: 0, width: DirectorRules.programSize.width * r.scale, height: DirectorRules.programSize.height * r.scale)
            // R21.5: the previews carry the overlays too, so what you cut to is what records.
            let image = drawing.applyOverlays(to: drawing.picture(for: r.shot, inputs, scale: r.scale), inputs.overlay, scale: r.scale,
                                              shot: r.shot, sources: inputs.sources)
            if let cg = context.createCGImage(image, from: bounds, format: .BGRA8, colorSpace: sRGB) { out[r.id] = cg }
        }
        guard !out.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.onPictures?(out) }
    }
}

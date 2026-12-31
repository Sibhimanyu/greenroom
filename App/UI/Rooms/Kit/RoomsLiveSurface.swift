//
//  RoomsLiveSurface.swift
//  Greenroom Rooms
//
//  A live picture as a layer of its own, handed the buffer's surface as the other tiles are (`RoomFrameFeeder`).
//  SwiftUI is not told of a new frame: no `Image` to prepare, and no view is drawn again.
//

import AppKit
import CoreVideo
import SwiftUI
import VideoToolbox

/// Where a live picture's frames come from. It holds its views weakly and hands each the newest frame.
@MainActor protocol LiveSurfaceSource: AnyObject {
    /// `view` takes this source's frames from now on, and the newest at once.
    func join(_ view: LiveSurfaceView, key: String)
}

/// How the picture lies in its view.
enum LiveSurfaceFit: Equatable {
    /// Corner to corner: the view has the picture's shape already.
    case stretch
    /// Fills the view and is cut; of what is too tall the share `fromTop` is cut from the top.
    case fill(fromTop: CGFloat)

    /// Where the picture goes, in a view that is not flipped.
    func place(_ pixels: CGSize, in bounds: CGSize) -> CGRect {
        guard case .fill(let fromTop) = self, pixels.width > 0, pixels.height > 0 else { return CGRect(origin: .zero, size: bounds) }
        let scale = max(bounds.width / pixels.width, bounds.height / pixels.height)
        let size = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) * (1 - fromTop),
                      width: size.width, height: size.height)
    }
}

final class LiveSurfaceView: NSView {
    private let picture = CALayer()
    private var pixels = CGSize.zero
    var fit = LiveSurfaceFit.stretch { didSet { if fit != oldValue { place() } } }
    var mirrored = false { didSet { if mirrored != oldValue { place() } } }
    var corner: CGFloat = 0 {
        didSet { layer?.cornerRadius = corner }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        picture.contentsGravity = .resize
        layer?.addSublayer(picture)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// It takes no press: what is under it in SwiftUI does.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        place()
    }

    /// The frame as it is: nothing is copied. A buffer without a surface (a test's) is made a picture first.
    func show(_ buffer: CVPixelBuffer) {
        let contents: Any?
        if let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() {
            // Untagged surfaces would be shown in the display's colour space; the picture is sRGB.
            if IOSurfaceCopyValue(surface, kIOSurfaceColorSpace) == nil {
                IOSurfaceSetValue(surface, kIOSurfaceColorSpace, CGColorSpace.sRGB)
            }
            contents = surface
        } else {
            var made: CGImage?
            VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &made)
            contents = made
        }
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = contents
        CATransaction.commit()
        if size != pixels { pixels = size; place() }
    }

    private func place() {
        let rect = fit.place(pixels, in: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.bounds = CGRect(origin: .zero, size: rect.size)
        picture.position = CGPoint(x: rect.midX, y: rect.midY)
        picture.transform = mirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        CATransaction.commit()
    }
}

struct RoomsLiveSurface: NSViewRepresentable {
    let source: any LiveSurfaceSource
    var key = ""
    var fit = LiveSurfaceFit.stretch
    var mirrored = false
    var corner: CGFloat = 0

    func makeNSView(context: Context) -> LiveSurfaceView { LiveSurfaceView(frame: .zero) }

    func updateNSView(_ view: LiveSurfaceView, context: Context) {
        view.fit = fit
        view.mirrored = mirrored
        view.corner = corner
        source.join(view, key: key)
    }
}

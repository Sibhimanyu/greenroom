//
//  StudioCameraThumbs.swift
//
//  The live thumbnails on Settings > Studio's camera cards (docs/specs/studio-recording.md, R38.2). One plain capture
//  session per card, a few frames a second at thumbnail size, only while the tab is on screen (`sync` with the visible
//  ids; an empty set closes every session). No Vision, no recording, nothing leaves the card. Without camera permission
//  nothing opens and the card shows its symbol.
//
import AVFoundation
import CoreImage
import SwiftUI

@MainActor
final class StudioCameraThumbs: ObservableObject {
    @Published private(set) var pictures: [String: CGImage] = [:]
    private var feeds: [String: Feed] = [:]

    /// Opens a feed for each id that has none and closes the others. Cheap to call again.
    func sync(_ ids: Set<String>) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { stopAll(); return }
        for id in feeds.keys where !ids.contains(id) { close(id) }
        for id in ids where feeds[id] == nil {
            let feed = Feed(uid: id) { [weak self] image in
                DispatchQueue.main.async { MainActor.assumeIsolated { if self?.feeds[id] != nil { self?.pictures[id] = image } } }
            }
            guard feed != nil else { continue }
            feeds[id] = feed
        }
    }

    func stopAll() { for id in Array(feeds.keys) { close(id) } }

    private func close(_ id: String) {
        feeds[id]?.stop()
        feeds[id] = nil
        pictures[id] = nil
    }

    deinit { for feed in feeds.values { feed.stop() } }

    private final class Feed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "greenroom.studio-thumb")
        private let context = CIContext(options: [.useSoftwareRenderer: false])
        private let onPicture: (CGImage) -> Void
        private var last: CFTimeInterval = 0
        private static let interval: CFTimeInterval = 0.25   // 4 a second
        private static let width: CGFloat = 360

        init?(uid: String, onPicture: @escaping (CGImage) -> Void) {
            self.onPicture = onPicture
            super.init()
            guard let device = AVCaptureDevice(uniqueID: uid), let input = try? AVCaptureDeviceInput(device: device) else { return nil }
            session.beginConfiguration()
            session.sessionPreset = .low
            guard session.canAddInput(input) else { session.commitConfiguration(); return nil }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { session.commitConfiguration(); return nil }
            session.addOutput(output)
            session.commitConfiguration()
            let s = session
            queue.async { s.startRunning() }
        }

        func stop() {
            let s = session
            queue.async { s.stopRunning() }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            let now = CACurrentMediaTime()
            guard now - last >= Self.interval, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            last = now
            var image = CIImage(cvPixelBuffer: buffer)
            let scale = Self.width / max(image.extent.width, 1)
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let cg = context.createCGImage(image, from: image.extent) { onPicture(cg) }
        }
    }
}

/// A camera card's picture: the live thumbnail, or a quiet symbol while there is none.
struct StudioCameraPicture: View {
    let card: StudioCameraCard
    var image: CGImage?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.14)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: card.kind.symbol).font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary)
            }
        }
        .clipped()
    }
}

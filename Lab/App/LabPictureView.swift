//
//  LabPictureView.swift
//
//  A live picture on screen: decoded BGRA buffers go straight to an `AVSampleBufferDisplayLayer`, so a tile at 30 fps
//  never goes through SwiftUI state (four tiles would redraw the whole window 120 times a second). The decoders
//  (`WifiCamDecoder`, the fake's capture) call `LabPicturePort.show` from their own queue.
//
import AVFoundation
import AppKit
import SwiftUI

final class LabPicturePort {
    private let lock = NSLock()
    private weak var layer: AVSampleBufferDisplayLayer?

    func attach(_ layer: AVSampleBufferDisplayLayer?) { lock.lock(); self.layer = layer; lock.unlock() }

    /// Any queue.
    func show(_ pixels: CVPixelBuffer) {
        lock.lock(); let layer = self.layer; lock.unlock()
        guard let layer else { return }
        if layer.status == .failed { layer.flush() }
        guard layer.isReadyForMoreMediaData else { return }
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format) == noErr,
              let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            list.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        layer.enqueue(sample)
    }

    func clear() {
        lock.lock(); let layer = self.layer; lock.unlock()
        layer?.flushAndRemoveImage()
    }
}

struct LabPictureView: NSViewRepresentable {
    let port: LabPicturePort
    var gravity: AVLayerVideoGravity = .resizeAspect

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = gravity
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        port.attach(layer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView.layer as? AVSampleBufferDisplayLayer)?.videoGravity = gravity
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {}
}

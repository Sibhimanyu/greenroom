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
    /// The tile's picture and, while full screen, that window's too.
    private let layers = NSHashTable<AVSampleBufferDisplayLayer>.weakObjects()
    /// Given to a layer that joins, so a screen that is not changing is not black until it does.
    private var last: CVPixelBuffer?

    func attach(_ layer: AVSampleBufferDisplayLayer) {
        lock.lock(); layers.add(layer); let last = last; lock.unlock()
        if let last { Self.enqueue(last, on: layer) }
    }

    /// Any queue.
    func show(_ pixels: CVPixelBuffer) {
        lock.lock(); last = pixels; let all = layers.allObjects; lock.unlock()
        for layer in all { Self.enqueue(pixels, on: layer) }
    }

    private static func enqueue(_ pixels: CVPixelBuffer, on layer: AVSampleBufferDisplayLayer) {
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
        lock.lock(); last = nil; let all = layers.allObjects; lock.unlock()
        for layer in all { layer.flushAndRemoveImage() }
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

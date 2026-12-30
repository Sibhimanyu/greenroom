//
//  ExportScaler.swift
//
//  Brings each frame of a save down to the size the "For" choice asks for (docs/specs/editor-redesign R53).
//  The hardware writer takes a size but does not scale, so the frames are scaled on their way to it with
//  VideoToolbox's pixel transfer (hardware where there is any). Tests/ExportScalerTests.swift scales a real frame.
//
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

final class FrameScaler {
    let width: Int
    let height: Int
    private var session: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var poolFormat: OSType = 0

    init?(width: Int, height: Int) {
        guard width > 0, height > 0 else { return nil }
        self.width = width
        self.height = height
        var made: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &made) == noErr, let made else { return nil }
        session = made
    }

    deinit {
        if let session { VTPixelTransferSessionInvalidate(session) }
    }

    /// The picture scaled to `width` x `height`, in the same pixel format as the input.
    func scaled(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        guard let session else { return nil }
        let format = CVPixelBufferGetPixelFormatType(source)
        if pool == nil || format != poolFormat {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: format,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
            ]
            var made: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &made) == kCVReturnSuccess else { return nil }
            pool = made
            poolFormat = format
        }
        var out: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else { return nil }
        guard VTPixelTransferSessionTransferImage(session, from: source, to: out) == noErr else { return nil }
        return out
    }

    /// The sample with its picture scaled and its timing kept; nil when it has no picture or scaling failed
    /// (the caller then writes the sample as it is).
    func scaled(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let image = CMSampleBufferGetImageBuffer(sample), let out = scaled(image) else { return nil }
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: out,
                                                           formatDescriptionOut: &description) == noErr,
              let description else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: out, formatDescription: description,
                                                       sampleTiming: &timing, sampleBufferOut: &result) == noErr else { return nil }
        return result
    }
}

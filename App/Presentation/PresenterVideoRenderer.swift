//
//  PresenterVideoRenderer.swift
//  Greenroom
//
//  The presenter's video track ends here (docs/specs/stage-webrtc.md, link and HTML-deck path). `renderFrame` is called
//  by libwebrtc on its decoder thread, so nothing here touches the main thread or the compositor's queues: a frame is
//  turned into a CIImage over a CVPixelBuffer and handed to `PresentationFeed.offerFrame`, which only swaps a pointer.
//  A hardware (VideoToolbox, H.264) frame already is a CVPixelBuffer and is wrapped without a copy; a software frame
//  (VP8, VP9) is planar I420 and is converted with vImage into a buffer from a pool that is rebuilt only when the size
//  changes, so a steady stream allocates nothing per frame.
//
import Accelerate
import CoreImage
import CoreVideo
import Foundation
import WebRTC

final class PresenterVideoRenderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let sink: (CIImage) -> Void
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)
    private var conversion = vImage_YpCbCrToARGB()
    private var conversionHeight = 0
    private var framesSeen = 0

    /// `sink` is called on libwebrtc's thread for every frame.
    init(sink: @escaping (CIImage) -> Void) { self.sink = sink }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        if let cv = frame.buffer as? RTCCVPixelBuffer {
            // A decoder's buffer is used as it is. Cropping or scaling are never asked of a screen share.
            sink(CIImage(cvPixelBuffer: cv.pixelBuffer))
            return
        }
        let i420 = frame.buffer.toI420()
        guard let out = convert(i420) else { return }
        sink(CIImage(cvPixelBuffer: out))
    }

    // MARK: I420 -> BGRA

    private func convert(_ buffer: RTCI420BufferProtocol) -> CVPixelBuffer? {
        let width = Int(buffer.width), height = Int(buffer.height)
        guard width > 0, height > 0 else { return nil }
        if pool == nil || poolSize.width != width || poolSize.height != height {
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferMetalCompatibilityKey: true,
            ]
            var made: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, attrs as CFDictionary, &made) == kCVReturnSuccess else { return nil }
            pool = made; poolSize = (width, height)
        }
        if conversionHeight != (height >= 720 ? 720 : 480) {
            var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                                YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 1)
            guard let matrix = height >= 720 ? kvImage_YpCbCrToARGBMatrix_ITU_R_709_2 : kvImage_YpCbCrToARGBMatrix_ITU_R_601_4,
                  vImageConvert_YpCbCrToARGB_GenerateConversion(matrix, &range, &conversion, kvImage420Yp8_Cb8_Cr8,
                                                                kvImageARGB8888, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
            conversionHeight = height >= 720 ? 720 : 480
        }
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let out = made else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        guard let outBase = CVPixelBufferGetBaseAddress(out) else { return nil }
        var y = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: buffer.dataY), height: vImagePixelCount(height),
                              width: vImagePixelCount(width), rowBytes: Int(buffer.strideY))
        var cb = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: buffer.dataU), height: vImagePixelCount(buffer.chromaHeight),
                               width: vImagePixelCount(buffer.chromaWidth), rowBytes: Int(buffer.strideU))
        var cr = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: buffer.dataV), height: vImagePixelCount(buffer.chromaHeight),
                               width: vImagePixelCount(buffer.chromaWidth), rowBytes: Int(buffer.strideV))
        var dest = vImage_Buffer(data: outBase, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                 rowBytes: CVPixelBufferGetBytesPerRow(out))
        guard vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&y, &cb, &cr, &dest, &conversion, nil, 255,
                                                     vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        var map: [UInt8] = [3, 2, 1, 0]   // ARGB to BGRA
        guard vImagePermuteChannels_ARGB8888(&dest, &dest, &map, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return out
    }
}

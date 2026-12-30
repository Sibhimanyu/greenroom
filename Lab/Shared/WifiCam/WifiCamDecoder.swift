//
//  WifiCamDecoder.swift
//  Greenroom
//
//  Phone over wifi (R39.6): turns what the phone sent into BGRA pixel buffers. H.264 goes through a
//  VTDecompressionSession built from the avcC record in the "config" message (output 32BGRA, IOSurface-backed);
//  JPEG (the fallback) through ImageIO. Everything happens on this object's own serial queue, never the Stage's
//  render queue and never the main thread. Rules: wait for a key frame before decoding; a decode error or a new
//  config rebuilds the session (R50: the same config again does not; a late or backlogged frame is dropped, `WifiFeedRules.Gate`) and asks the phone for a key frame (`onNeedKeyframe`, at most once
//  a second). Plain locks and queues, no actors (repo convention).
//

import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import VideoToolbox

final class WifiCamDecoder {
    /// Called on the decoder's queue with each finished picture.
    var onPicture: ((CVPixelBuffer) -> Void)?
    var onNeedKeyframe: (() -> Void)?
    /// A frame was dropped for being late or for a backlog (the server counts them for its 10 s line).
    var onDropped: (() -> Void)?

    private let queue = DispatchQueue(label: "greenroom.wificam.decoder", qos: .userInitiated)
    private let lock = NSLock()
    private var pending = 0

    // Touched only on `queue`.
    private var session: VTDecompressionSession?
    private var sessionGen = 0
    private var format: CMVideoFormatDescription?
    private var nalLengthSize = 4
    private var gotKeyFrame = false
    private var lastAsk: TimeInterval = 0
    private var decodedCount = 0
    private var pool: (w: Int, h: Int, pool: CVPixelBufferPool)?

    /// What the lines in the session log start with ("Wifi camera" for the phone, "Presenter video" for the presenter's data link).
    private let label: String
    /// The presenter's data link is ordered and reliable and a late picture is still the right picture: no lateness or
    /// backlog gate (the assembler already guarantees a key frame first).
    private let steady: Bool
    /// The stream cannot be decoded here (no usable avcC record, or the decoder failed three times without a picture).
    var onUnusable: (() -> Void)?
    private var failuresInRow = 0                  // queue only

    init(label: String = "Wifi camera", steady: Bool = false) { self.label = label; self.steady = steady }

    private func log(_ s: String) { WifiCamLog.line("\(label): \(s)") }
    private var current: WifiCamWire.Config?       // queue only
    private var gate = WifiFeedRules.Gate()        // under `lock`
    private var errorCount = 0                     // queue only

    // MARK: Input

    func configure(_ cfg: WifiCamWire.Config) {
        queue.async { [self] in
            // R50.2: the same config again keeps the session; a different one (a turned phone) rebuilds it.
            switch WifiFeedRules.configAction(current: current, new: cfg) {
            case .keep: return
            case .rebuild(let from, _): self.log(WifiFeedRules.configLine(cfg, from: from))
            }
            teardown()
            current = nil
            guard let avc = WifiCamWire.parseAVCC(cfg.description) else { self.log("config had no usable avcC record"); onUnusable?(); return }
            var fmt: CMVideoFormatDescription?
            let status: OSStatus = avc.sps.first!.withUnsafeBytes { spsRaw in
                avc.pps.first!.withUnsafeBytes { ppsRaw in
                    let pointers = [spsRaw.bindMemory(to: UInt8.self).baseAddress!, ppsRaw.bindMemory(to: UInt8.self).baseAddress!]
                    let sizes = [avc.sps.first!.count, avc.pps.first!.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: nil, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes,
                        nalUnitHeaderLength: Int32(avc.nalLengthSize), formatDescriptionOut: &fmt)
                }
            }
            guard status == noErr, let fmt else { self.log("format description failed (\(status))"); onUnusable?(); return }
            format = fmt; nalLengthSize = avc.nalLengthSize
            current = cfg
            lock.lock(); gate.reset(); lock.unlock()
            makeSession()
            gotKeyFrame = false
            askForKeyFrame(force: true, why: "new config")
        }
    }

    func submit(_ header: WifiCamWire.FrameHeader, _ payload: Data, arrival: Double = ProcessInfo.processInfo.systemUptime) {
        lock.lock()
        pending += 1
        let verdict = steady ? WifiFeedRules.Verdict.decode : gate.admit(isKey: header.kind == .h264Key || header.kind == .jpeg, phoneMicros: header.timestampMicros,
                                 arrival: arrival, pending: pending - 1)
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); pending -= 1; lock.unlock() }
            switch verdict {
            case .dropWaiting: return
            case .dropAndAskKey(let why):
                onDropped?()
                gotKeyFrame = false
                askForKeyFrame(force: false, why: "dropped a \(why.rawValue) frame")
                return
            case .decode: break
            }
            switch header.kind {
            case .jpeg: decodeJPEG(payload)
            case .h264Key, .h264Delta: decodeH264(header, payload)
            case .opus, .pcm16: break   // R122: the phone's microphone never reaches a picture decoder
            }
        }
    }

    /// The phone left: nothing of it is kept.
    func reset() {
        lock.lock(); gate.reset(); lock.unlock()
        queue.async { [self] in teardown(); pool = nil; current = nil }
    }

    // MARK: H.264

    private func makeSession() {
        guard let format else { return }
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var s: VTDecompressionSession?
        let st = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                              imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &s)
        guard st == noErr, let s else { self.log("decoder session failed (\(st))"); return }
        session = s
        sessionGen += 1
    }

    private func decodeH264(_ header: WifiCamWire.FrameHeader, _ payload: Data) {
        guard session != nil, format != nil else { askForKeyFrame(force: false, why: "no decoder session"); return }
        if header.kind == .h264Key { gotKeyFrame = true }
        guard gotKeyFrame else { askForKeyFrame(force: false, why: "delta before a key frame"); return }
        guard let session, let format, let sample = makeSample(payload, format: format, micros: header.timestampMicros) else { return }
        var flagsOut = VTDecodeInfoFlags()
        let gen = sessionGen
        let st = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression],
                                                   infoFlagsOut: &flagsOut) { [weak self] status, _, image, _, _ in
            guard let self else { return }
            if status == noErr, let image {
                self.queue.async {
                    self.failuresInRow = 0
                    self.decodedCount += 1
                    if self.decodedCount == 1 { self.log("first picture \(CVPixelBufferGetWidth(image))\u{00D7}\(CVPixelBufferGetHeight(image))") }
                    self.onPicture?(image)
                }
            } else {
                self.queue.async { if gen == self.sessionGen { self.recover("decode error \(status) (OSStatus)") } }
            }
        }
        if st != noErr { recover("decode call failed (\(st))") }
    }

    private func makeSample(_ payload: Data, format: CMVideoFormatDescription, micros: UInt64) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let n = payload.count
        guard n > nalLengthSize, CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: n, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: n, flags: 0, blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = payload.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: n) }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: CMTimeValue(micros & 0x7FFF_FFFF_FFFF_FFFF), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var size = n
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    private func recover(_ why: String) {
        errorCount += 1; failuresInRow += 1
        self.log("\(why); rebuilding the decoder (error \(errorCount))")
        if failuresInRow >= 3 { failuresInRow = 0; onUnusable?() }
        teardown(keepFormat: true)
        makeSession()
        gotKeyFrame = false
        lock.lock(); gate.needKey(); lock.unlock()
        askForKeyFrame(force: false, why: "decoder error")
    }

    private func teardown(keepFormat: Bool = false) {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        sessionGen += 1
        if !keepFormat { format = nil }
        gotKeyFrame = false
        decodedCount = 0
    }

    private func askForKeyFrame(force: Bool, why: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastAsk > 1 else { return }
        lastAsk = now
        self.log("keyframe requested (\(why))")
        onNeedKeyframe?()
    }

    // MARK: JPEG

    private func decodeJPEG(_ data: Data) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let buffer = makeBuffer(width: image.width, height: image.height) else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        decodedCount += 1
        if decodedCount == 1 { self.log("first JPEG picture \(image.width)\u{00D7}\(image.height)") }
        onPicture?(buffer)
    }

    private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool?.w != width || pool?.h != height {
            let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: width,
                                          kCVPixelBufferHeightKey: height, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
            var p: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p) == kCVReturnSuccess, let p else { return nil }
            pool = (width, height, p)
        }
        var out: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool.pool, &out) == kCVReturnSuccess else { return nil }
        return out
    }
}

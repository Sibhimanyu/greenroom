//
//  H264Encoder.swift
//
//  Pictures in, WifiCamWire H.264 payloads out: one VideoToolbox compression session producing length-prefixed
//  (AVCC) NAL units, exactly what the phone page's WebCodecs encoder produces and what the host's `WifiCamDecoder`
//  reads (App/WifiCam/WifiCamDecoder.swift). The `config` (avcC record + codec string) is delivered before the first
//  key frame and again whenever the parameter sets change (an encoder restart).
//
//  Settings are Greenroom's: `StageEncoderRules` (average and peak bitrate by pixel count, keyframe every two
//  seconds) as `StageEncoder` applies them to its AVAssetWriter (App/Recording/StageEncoder.swift), here set on a
//  VTCompressionSession directly because there is no file: High profile, no B-frames (every timestamp is a
//  presentation timestamp), real time, hardware encoder preferred with software as the fallback.
//
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

final class H264Encoder {
    struct Config: Equatable {
        var codec: String
        var width: Int
        var height: Int
        var avcC: Data
    }

    struct Output {
        var payload: Data
        var isKey: Bool
        /// Host-time seconds of the picture (what was passed to `encode`).
        var hostSeconds: Double
    }

    let width: Int
    let height: Int
    let fps: Int
    var onConfig: ((Config) -> Void)?
    var onFrame: ((Output) -> Void)?
    var onError: ((String) -> Void)?

    private var session: VTCompressionSession?
    private let lock = NSLock()
    private var forceKey = true
    private var lastConfig: Config?
    /// The average rate asked for while running; nil is `StageEncoderRules`' own.
    private(set) var bitrate: Int?

    init?(width: Int, height: Int, fps: Int) {
        self.width = width
        self.height = height
        self.fps = fps
        guard makeSession() else { return nil }
    }

    deinit { invalidate() }

    private func makeSession() -> Bool {
        var s: VTCompressionSession?
        let spec: [CFString: Any] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true]
        let status = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                                outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard status == noErr, let s else { return false }
        let size = CGSize(width: width, height: height)
        let limit = StageEncoderRules.dataRateLimit(for: size)
        func set(_ key: CFString, _ value: CFTypeRef) { VTSessionSetProperty(s, key: key, value: value) }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_AverageBitRate, StageEncoderRules.averageBitrate(for: size) as CFNumber)
        set(kVTCompressionPropertyKey_DataRateLimits, [limit.bytes, limit.seconds] as CFArray)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, StageEncoderRules.keyframeSeconds as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, Int(Double(fps) * StageEncoderRules.keyframeSeconds) as CFNumber)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        VTCompressionSessionPrepareToEncodeFrames(s)
        session = s
        if let bitrate { apply(bitrate, to: s) }
        return true
    }

    /// Changes the running encoder's average (and its one second cap, in the same proportion); nil or 0 restores its own.
    func setBitrate(_ bps: Int?) {
        bitrate = bps.flatMap { $0 > 0 ? $0 : nil }
        if let session { apply(bitrate, to: session) }
    }

    private func apply(_ bps: Int?, to s: VTCompressionSession) {
        let size = CGSize(width: width, height: height)
        let normal = StageEncoderRules.averageBitrate(for: size)
        let average = min(max(bps ?? normal, 100_000), normal)
        let peak = Int(Double(average) * StageEncoderRules.peakToAverage)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: average as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: [peak / 8, 1] as CFArray)
    }

    var keyframePending: Bool { lock.lock(); defer { lock.unlock() }; return forceKey }

    /// The next picture will be a key frame (the host asked for one, or a stream just opened).
    func requestKeyframe() { lock.lock(); forceKey = true; lock.unlock() }

    /// Throws the session away and builds a new one: the next output is a key frame preceded by a fresh `config`.
    func restart() {
        invalidate()
        lock.lock(); lastConfig = nil; forceKey = true; lock.unlock()
        if !makeSession() { onError?("The video encoder could not restart.") }
    }

    func invalidate() {
        if let s = session { VTCompressionSessionInvalidate(s) }
        session = nil
    }

    func encode(_ pixels: CVPixelBuffer, hostSeconds: Double) {
        guard let session else { return }
        lock.lock(); let key = forceKey; forceKey = false; lock.unlock()
        let props: CFDictionary? = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let pts = CMTime(seconds: hostSeconds, preferredTimescale: 1_000_000)
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pixels, presentationTimeStamp: pts, duration: .invalid,
                                                     frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard let self else { return }
            guard status == noErr, let sample else { self.onError?("The video encoder failed (\(status))."); return }
            self.handle(sample, hostSeconds: hostSeconds)
        }
        if status != noErr { onError?("The video encoder refused a picture (\(status)).") }
    }

    /// Waits for the encoder to hand over everything it holds (tests, and a clean stop).
    func flush() {
        if let session { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }
    }

    private func handle(_ sample: CMSampleBuffer, hostSeconds: Double) {
        guard let format = CMSampleBufferGetFormatDescription(sample), let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = (attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
        let isKey = !notSync

        if isKey, let config = Self.config(from: format, width: width, height: height) {
            lock.lock(); let changed = config != lastConfig; if changed { lastConfig = config }; lock.unlock()
            if changed { onConfig?(config) }
        }
        // A delta frame before any config would be undecodable; a session always starts on a key frame, so this only
        // guards a restart racing a late callback.
        lock.lock(); let haveConfig = lastConfig != nil; lock.unlock()
        guard haveConfig else { return }

        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == kCMBlockBufferNoErr,
              let pointer, length > 0 else { return }
        onFrame?(Output(payload: Data(bytes: pointer, count: length), isKey: isKey, hostSeconds: hostSeconds))
    }

    /// The avcC record and codec string from the encoder's own parameter sets.
    static func config(from format: CMFormatDescription, width: Int, height: Int) -> Config? {
        var count = 0
        var nalSize: Int32 = 4
        guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                                                                  parameterSetCountOut: &count, nalUnitHeaderLengthOut: &nalSize) == noErr, count >= 2 else { return nil }
        var sets: [Data] = []
        for i in 0..<count {
            var p: UnsafePointer<UInt8>?
            var n = 0
            guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n,
                                                                      parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p else { return nil }
            sets.append(Data(bytes: p, count: n))
        }
        // The first is the SPS (NAL type 7), the rest PPS (type 8).
        let sps = sets.filter { ($0.first ?? 0) & 0x1F == 7 }, pps = sets.filter { ($0.first ?? 0) & 0x1F == 8 }
        guard let avcC = HelperAVCC.build(sps: sps, pps: pps, nalLengthSize: Int(nalSize)), let codec = HelperAVCC.codecString(sps: sps[0]) else { return nil }
        return Config(codec: codec, width: width, height: height, avcC: avcC)
    }
}

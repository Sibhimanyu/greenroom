import CoreMedia
import CoreVideo
import VideoToolbox
import XCTest

// Spec: studio-recording R50, The phone feed survives real use (keepalive, config changes, late frames, the 10 s line,
// and the decoder following a picture that turns).
final class WifiFeedRulesTests: XCTestCase {

    private func cfg(_ w: Int, _ h: Int, desc: UInt8 = 1) -> WifiCamWire.Config {
        WifiCamWire.Config(codec: "avc1.64001F", width: w, height: h, description: Data([desc, 2, 3]))
    }

    // Spec: studio-recording R50.3
    func testSilenceIsTenSecondsAndANinetyWhenAway() {
        XCTAssertFalse(WifiFeedRules.isDead(silentFor: 9.9, away: false))
        XCTAssertTrue(WifiFeedRules.isDead(silentFor: 10.1, away: false))
        XCTAssertFalse(WifiFeedRules.isDead(silentFor: 60, away: true))
        XCTAssertTrue(WifiFeedRules.isDead(silentFor: 91, away: true))
        XCTAssertEqual(WifiFeedRules.pingInterval, 2)
    }

    // Spec: studio-recording R50.2
    func testSameConfigKeepsTheSession() {
        XCTAssertEqual(WifiFeedRules.configAction(current: cfg(1280, 720), new: cfg(1280, 720)), .keep)
    }

    // Spec: studio-recording R50.2
    func testFirstConfigRebuilds() {
        XCTAssertEqual(WifiFeedRules.configAction(current: nil, new: cfg(720, 1280)), .rebuild(from: nil, to: .init(width: 720, height: 1280)))
    }

    // Spec: studio-recording R50.2
    func testTurnedPhoneRebuildsAtTheNewSize() {
        let a = WifiFeedRules.configAction(current: cfg(720, 1280), new: cfg(1280, 720))
        XCTAssertEqual(a, .rebuild(from: .init(width: 720, height: 1280), to: .init(width: 1280, height: 720)))
        XCTAssertEqual(WifiFeedRules.configLine(cfg(1280, 720), from: .init(width: 720, height: 1280)), "config avc1.64001F 1280\u{00D7}720 (was 720\u{00D7}1280, turned)")
    }

    // Spec: studio-recording R51.1
    func testPageVersionChangesWithAnyFileAndIsStable() {
        let a = WifiFeedRules.pageVersion(of: [Data("one".utf8), Data("two".utf8)])
        XCTAssertEqual(a, WifiFeedRules.pageVersion(of: [Data("one".utf8), Data("two".utf8)]))
        XCTAssertNotEqual(a, WifiFeedRules.pageVersion(of: [Data("one".utf8), Data("twO".utf8)]))
        XCTAssertNotEqual(WifiFeedRules.pageVersion(of: [Data("ab".utf8), Data("c".utf8)]), WifiFeedRules.pageVersion(of: [Data("a".utf8), Data("bc".utf8)]))
        XCTAssertEqual(a.count, 16)
    }

    // Spec: studio-recording R51.1
    func testOldPageIsOneThatReportsNothingOrSomethingElse() {
        XCTAssertFalse(WifiFeedRules.pageIsOld(reported: "abc", current: "abc"))
        XCTAssertTrue(WifiFeedRules.pageIsOld(reported: "abd", current: "abc"))
        XCTAssertTrue(WifiFeedRules.pageIsOld(reported: nil, current: "abc"))
        XCTAssertEqual(WifiFeedRules.oldPageLine(reported: "abd"), "phone page is old (abd), asked it to reload")
        XCTAssertEqual(WifiFeedRules.oldPageLine(reported: nil), "phone page is old (no version), asked it to reload")
    }

    // Spec: studio-recording R51.1
    func testHelloCarriesThePageVersionAndWelcomeTheMacs() {
        guard case .hello(let h) = WifiCamWire.parsePhoneMessage(#"{"type":"hello","device":"iPhone","codec":"h264","width":1280,"height":720,"fps":30,"ver":"abc"}"#) else { return XCTFail() }
        XCTAssertEqual(h.pageVersion, "abc")
        XCTAssertEqual(WifiCamWire.welcomeMessage(macName: "M", version: "abc"), "{\"mac\":\"M\",\"type\":\"welcome\",\"version\":\"abc\"}")
        XCTAssertEqual(WifiCamWire.restartMessage, #"{"type":"restart"}"#)
    }

    // Spec: studio-recording R51.2
    func testMacAsksForARestartAfterThreeQuietSeconds() {
        XCTAssertFalse(WifiFeedRules.shouldRestart(silentFor: 2.9, away: false, sinceLastRestart: nil))
        XCTAssertTrue(WifiFeedRules.shouldRestart(silentFor: 3.1, away: false, sinceLastRestart: nil))
        XCTAssertFalse(WifiFeedRules.shouldRestart(silentFor: 30, away: true, sinceLastRestart: nil), "a page in the background is not asked")
        XCTAssertFalse(WifiFeedRules.shouldRestart(silentFor: 5, away: false, sinceLastRestart: 2), "not twice in a row")
        XCTAssertTrue(WifiFeedRules.shouldRestart(silentFor: 9, away: false, sinceLastRestart: 4.5))
    }

    // Spec: studio-recording R50.2
    func testSameSizeNewParametersStillRebuilds() {
        guard case .rebuild = WifiFeedRules.configAction(current: cfg(1280, 720, desc: 1), new: cfg(1280, 720, desc: 9)) else { return XCTFail() }
        XCTAssertTrue(WifiFeedRules.configLine(cfg(1280, 720, desc: 9), from: .init(width: 1280, height: 720)).hasSuffix("same size, new parameters)"))
    }

    // Spec: studio-recording R50.3
    func testGateWaitsForAKeyFrameThenDecodes() {
        var g = WifiFeedRules.Gate()
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 0, arrival: 10, pending: 0), .dropWaiting)
        XCTAssertEqual(g.admit(isKey: true, phoneMicros: 33_000, arrival: 10.03, pending: 0), .decode)
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 66_000, arrival: 10.06, pending: 0), .decode)
    }

    // Spec: studio-recording R50.3
    func testGateDropsLateDeltasAndAsksForAKeyFrameOnce() {
        var g = WifiFeedRules.Gate()
        _ = g.admit(isKey: true, phoneMicros: 0, arrival: 5, pending: 0)
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 33_000, arrival: 5.033, pending: 0), .decode)
        // 0.5 s later than the phone's own pace: too late to show.
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 66_000, arrival: 5.566, pending: 0), .dropAndAskKey(.late))
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 99_000, arrival: 5.1, pending: 0), .dropWaiting)
        XCTAssertEqual(g.admit(isKey: true, phoneMicros: 132_000, arrival: 5.132, pending: 0), .decode)
        XCTAssertEqual(g.drops, 1)
    }

    // Spec: studio-recording R50.3
    func testGateIgnoresTheTwoClocksBeingFarApart() {
        var g = WifiFeedRules.Gate()
        // The phone's clock reads 12 hours; the Mac's 3 s: only the change in the gap matters.
        XCTAssertEqual(g.admit(isKey: true, phoneMicros: 43_200_000_000, arrival: 3, pending: 0), .decode)
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 43_200_033_000, arrival: 3.04, pending: 0), .decode)
    }

    // Spec: studio-recording R50.3
    func testGateDropsADeltaWhenTheBacklogIsLong() {
        var g = WifiFeedRules.Gate()
        _ = g.admit(isKey: true, phoneMicros: 0, arrival: 1, pending: 0)
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 33_000, arrival: 1.033, pending: WifiFeedRules.maxPending + 1), .dropAndAskKey(.backlog))
    }

    // Spec: studio-recording R50.3
    func testGateAfterAConfigWaitsForAKeyFrameAndForgetsTheClock() {
        var g = WifiFeedRules.Gate()
        _ = g.admit(isKey: true, phoneMicros: 0, arrival: 1, pending: 0)
        g.reset()
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 5_000_000, arrival: 100, pending: 0), .dropWaiting)
        XCTAssertEqual(g.admit(isKey: true, phoneMicros: 5_033_000, arrival: 100.03, pending: 0), .decode)
        XCTAssertEqual(g.admit(isKey: false, phoneMicros: 5_066_000, arrival: 100.07, pending: 0), .decode)
    }

    // Spec: studio-recording R50.1
    func testStatsLineEveryTenSecondsWithGaps() {
        var s = WifiFeedRules.Stats()
        XCTAssertNil(s.record(bytes: 10_000, at: 0))
        XCTAssertNil(s.report(now: 5))
        XCTAssertEqual(s.record(bytes: 10_000, at: 2.0) ?? 0, 2.0, accuracy: 0.001)
        for i in 1...300 { s.record(bytes: 10_000, at: 2.0 + Double(i) * 0.0266) }
        s.recordDrop()
        let line = s.report(now: 10.5)
        XCTAssertNotNil(line)
        XCTAssertTrue(line!.contains("1 gaps"), line!)
        XCTAssertTrue(line!.contains("1 dropped"), line!)
        XCTAssertTrue(line!.contains("fps"), line!)
        XCTAssertNil(s.report(now: 11))        // the next window has begun
    }

    // Spec: studio-recording R50.1
    func testCloseWords() {
        XCTAssertEqual(WifiFeedRules.closeLine(code: 1006, reason: ""), "code 1006 (no reason)")
        XCTAssertEqual(WifiFeedRules.closeLine(code: 1000, reason: "stopped"), "code 1000 \"stopped\"")
        XCTAssertEqual(WifiFeedRules.closeLine(code: nil, reason: ""), "no code (no reason)")
    }

    // Spec: studio-recording R50.1
    func testPageNotesAndByeParse() {
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"note","text":"turned to 1280x720"}"#), .note("turned to 1280x720"))
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"bye","reason":"stopped"}"#), .bye("stopped"))
        XCTAssertEqual(WifiCamWire.pongMessage, #"{"type":"pong"}"#)
    }

    // MARK: The decoder follows a picture that turns (needs VideoToolbox's H.264 encoder)

    private struct Encoded { var avcC: Data; var frames: [(key: Bool, data: Data)] }

    private func encode(width: Int, height: Int, count: Int) throws -> Encoded {
        var session: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                         encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil, compressionSessionOut: &session) == noErr, let session else {
            throw XCTSkip("no H.264 encoder here")
        }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_AutoLevel)
        var out: [(Bool, Data)] = []
        var avcC = Data()
        for i in 0..<count {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let pb else { throw XCTSkip("no pixel buffer") }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb) {
                let rows = CVPixelBufferGetHeight(pb), stride = CVPixelBufferGetBytesPerRow(pb)
                for y in 0..<rows { memset(base + y * stride, Int32((y * 3 + i * 40) & 0xFF), stride) }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            let sem = DispatchSemaphore(value: 0)
            let st = VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: CMTime(value: Int64(i), timescale: 30),
                                                     duration: .invalid, frameProperties: i == 0 ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil,
                                                     infoFlagsOut: nil) { status, _, sample in
                defer { sem.signal() }
                guard status == noErr, let sample, let block = CMSampleBufferGetDataBuffer(sample) else { return }
                var len = 0; var ptr: UnsafeMutablePointer<Int8>?
                CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
                guard let ptr else { return }
                let attachments = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
                let isKey = !((attachments?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
                out.append((isKey, Data(bytes: ptr, count: len)))
                if isKey, avcC.isEmpty, let fmt = CMSampleBufferGetFormatDescription(sample) { avcC = Self.avcC(from: fmt) }
            }
            guard st == noErr else { throw XCTSkip("encode failed \(st)") }
            _ = sem.wait(timeout: .now() + 5)
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        guard !avcC.isEmpty, out.count == count else { throw XCTSkip("encoder gave \(out.count) of \(count) frames") }
        return Encoded(avcC: avcC, frames: out.map { (key: $0.0, data: $0.1) })
    }

    private static func avcC(from fmt: CMFormatDescription) -> Data {
        var sps: UnsafePointer<UInt8>?, pps: UnsafePointer<UInt8>?
        var spsLen = 0, ppsLen = 0, n = 0, nal: Int32 = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: &sps, parameterSetSizeOut: &spsLen, parameterSetCountOut: &n, nalUnitHeaderLengthOut: &nal)
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 1, parameterSetPointerOut: &pps, parameterSetSizeOut: &ppsLen, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
        guard let sps, let pps else { return Data() }
        var d = Data([1, sps[1], sps[2], sps[3], 0xFC | UInt8(nal - 1), 0xE1, UInt8(spsLen >> 8), UInt8(spsLen & 0xFF)])
        d.append(sps, count: spsLen)
        d.append(contentsOf: [1, UInt8(ppsLen >> 8), UInt8(ppsLen & 0xFF)])
        d.append(pps, count: ppsLen)
        return d
    }

    // Spec: studio-recording R50.2
    func testDecoderFollowsAPictureThatTurns() throws {
        let portrait = try encode(width: 360, height: 640, count: 5)
        let landscape = try encode(width: 640, height: 360, count: 5)
        let decoder = WifiCamDecoder()
        let lock = NSLock()
        var sizes: [String] = []
        var askedForKeys = 0
        decoder.onPicture = { b in lock.lock(); sizes.append("\(CVPixelBufferGetWidth(b))x\(CVPixelBufferGetHeight(b))"); lock.unlock() }
        decoder.onNeedKeyframe = { lock.lock(); askedForKeys += 1; lock.unlock() }

        func play(_ e: Encoded, w: Int, h: Int, startMicros: UInt64) {
            decoder.configure(WifiCamWire.Config(codec: "avc1.42001F", width: w, height: h, description: e.avcC))
            for (i, f) in e.frames.enumerated() {
                let t = startMicros + UInt64(i) * 33_333
                decoder.submit(WifiCamWire.FrameHeader(kind: f.key ? .h264Key : .h264Delta, timestampMicros: t), f.data,
                               arrival: Double(t) / 1_000_000)
            }
        }
        func waitFor(_ n: Int, _ size: String) {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                lock.lock(); let c = sizes.filter { $0 == size }.count; lock.unlock()
                if c >= n { return }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        play(portrait, w: 360, h: 640, startMicros: 0)
        waitFor(1, "360x640")
        // The same config again (a page repeats it) must not start over.
        lock.lock(); let asksBefore = askedForKeys; lock.unlock()
        decoder.configure(WifiCamWire.Config(codec: "avc1.42001F", width: 360, height: 640, description: portrait.avcC))
        Thread.sleep(forTimeInterval: 0.2)
        lock.lock(); XCTAssertEqual(askedForKeys, asksBefore); lock.unlock()
        // The phone turns.
        play(landscape, w: 640, h: 360, startMicros: 1_000_000)
        waitFor(5, "640x360")
        lock.lock(); defer { lock.unlock() }
        // The decoder may drop late delta frames when the Mac is busy (by design: keyframes never), so the test asks
        // for what "follows the turn" means, not exact counts: portrait first, then landscape, never back.
        let firstLandscape = sizes.firstIndex(of: "640x360")
        XCTAssertGreaterThanOrEqual(sizes.filter { $0 == "360x640" }.count, 1, "\(sizes)")
        XCTAssertNotNil(firstLandscape, "\(sizes)")
        if let i = firstLandscape {
            XCTAssertTrue(sizes[..<i].allSatisfy { $0 == "360x640" }, "\(sizes)")
            XCTAssertTrue(sizes[i...].allSatisfy { $0 == "640x360" }, "\(sizes)")
        }
    }
}

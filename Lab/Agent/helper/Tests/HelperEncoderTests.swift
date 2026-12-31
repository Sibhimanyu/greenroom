import XCTest
import AVFoundation
import CoreVideo

/// Real VideoToolbox and Opus encoders, fed synthetic pictures and a tone: no screen, no permissions, no window server.
final class HelperEncoderTests: XCTestCase {
    private func picture(_ w: Int, _ h: Int, phase: Int) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        let buffer = pb!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h { for x in 0..<w {
            let p = base + y * stride + x * 4
            p[0] = UInt8(truncatingIfNeeded: x + phase * 9); p[1] = UInt8(truncatingIfNeeded: y * 2); p[2] = UInt8(truncatingIfNeeded: phase * 5); p[3] = 255
        } }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    func testTheBitrateCanBeLoweredAndPutBack() throws {
        let enc = try XCTUnwrap(H264Encoder(width: 640, height: 360, fps: 30))
        enc.setBitrate(600_000)
        XCTAssertEqual(enc.bitrate, 600_000)
        enc.restart()
        XCTAssertEqual(enc.bitrate, 600_000, "a new session is given it again")
        enc.setBitrate(0)
        XCTAssertNil(enc.bitrate)
    }

    func testH264ProducesAConfigThenKeyThenDeltaFramesInWifiCamWireShape() throws {
        let enc = try XCTUnwrap(H264Encoder(width: 640, height: 360, fps: 30))
        let lock = NSLock()
        var events: [String] = []
        var config: H264Encoder.Config?
        var frames: [H264Encoder.Output] = []
        enc.onConfig = { c in lock.lock(); config = c; events.append("config"); lock.unlock() }
        enc.onFrame = { f in lock.lock(); frames.append(f); events.append(f.isKey ? "key" : "delta"); lock.unlock() }
        for i in 0..<12 { enc.encode(picture(640, 360, phase: i), hostSeconds: 100 + Double(i) / 30) }
        enc.flush()
        lock.lock(); defer { lock.unlock() }
        XCTAssertEqual(events.first, "config", "config precedes the first picture")
        XCTAssertEqual(events.dropFirst().first, "key")
        XCTAssertEqual(frames.count, 12)
        XCTAssertTrue(frames.dropFirst().contains { !$0.isKey }, "later pictures are delta frames")
        // The avcC the host will read, with Greenroom's own parser.
        let c = try XCTUnwrap(config)
        let parsed = try XCTUnwrap(WifiCamWire.parseAVCC(c.avcC))
        XCTAssertEqual(parsed.nalLengthSize, 4)
        XCTAssertFalse(parsed.sps.isEmpty); XCTAssertFalse(parsed.pps.isEmpty)
        XCTAssertTrue(c.codec.hasPrefix("avc1.64"), "High profile: \(c.codec)")
        XCTAssertEqual([c.width, c.height], [640, 360])
        // Payloads are length-prefixed NAL units (AVCC), not Annex B.
        for f in frames {
            var offset = 0
            while offset < f.payload.count {
                let n = f.payload[offset..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
                XCTAssertGreaterThan(n, 0); XCTAssertLessThanOrEqual(offset + 4 + n, f.payload.count)
                offset += 4 + n
            }
            XCTAssertEqual(offset, f.payload.count)
        }
        // Stamps follow the pictures and are monotonic.
        XCTAssertEqual(frames.map(\.hostSeconds), frames.map(\.hostSeconds).sorted())
    }

    func testAKeyFrameCanBeRequestedAndARestartSendsANewConfig() throws {
        let enc = try XCTUnwrap(H264Encoder(width: 320, height: 180, fps: 30))
        let lock = NSLock()
        var keys = 0, configs = 0
        enc.onConfig = { _ in lock.lock(); configs += 1; lock.unlock() }
        enc.onFrame = { f in if f.isKey { lock.lock(); keys += 1; lock.unlock() } }
        for i in 0..<6 { enc.encode(picture(320, 180, phase: i), hostSeconds: Double(i) / 30) }
        enc.flush()
        lock.lock(); XCTAssertEqual(keys, 1); lock.unlock()
        enc.requestKeyframe()
        enc.encode(picture(320, 180, phase: 7), hostSeconds: 0.3)
        enc.flush()
        lock.lock(); XCTAssertEqual(keys, 2, "the host asked for a key frame and got one"); XCTAssertEqual(configs, 1, "same parameter sets, no new config"); lock.unlock()
        enc.restart()
        enc.encode(picture(320, 180, phase: 8), hostSeconds: 0.4)
        enc.flush()
        lock.lock(); XCTAssertEqual(keys, 3); XCTAssertEqual(configs, 2, "an encoder restart repeats the config"); lock.unlock()
    }

    func testOpusPacketsDecodeWithGreenroomsOwnDecoder() throws {
        let enc = try XCTUnwrap(OpusEncoder(), "this macOS has no Opus encoder")
        let dec = try XCTUnwrap(OpusPacketDecoder(channels: 1))
        var phase = 0.0
        var heardEnergy: Float = 0
        var packets = 0
        var counts: [Int] = []
        for _ in 0..<25 {          // half a second of 440 Hz
            var block = [Float](repeating: 0, count: 960)
            for i in 0..<960 { block[i] = Float(sin(phase)) * 0.5; phase += 2 * .pi * 440 / 48_000 }
            let packet = try XCTUnwrap(enc.encode(block))
            XCTAssertGreaterThan(packet.count, 3); XCTAssertLessThan(packet.count, 400)
            let out = dec.decode(packet)
            counts.append(out.count)
            if packets >= 5 { heardEnergy += out.reduce(0) { $0 + $1 * $1 } }
            packets += 1
        }
        // The system decoder drops 120 priming samples from the first packet it sees (840, not 960); every later packet is 20 ms.
        XCTAssertTrue(counts.first == 840 || counts.first == 960)
        XCTAssertTrue(counts.dropFirst().allSatisfy { $0 == 960 }, "one packet is exactly 20 ms: \(counts)")
        XCTAssertGreaterThan(heardEnergy / Float(20 * 960), 0.02, "the tone came out the other end")
        XCTAssertNil(enc.encode([0, 0, 0]), "only whole 20 ms blocks")
    }

    func testTheDecoderAcceptsTheStandardSilencePacketTheRustTestSends() throws {
        let dec = try XCTUnwrap(OpusPacketDecoder(channels: 1))
        let n = dec.decode(Data([0xF8, 0xFF, 0xFE])).count
        XCTAssertTrue(n == 840 || n == 960, "first packet through a decoder: \(n)")
    }
}

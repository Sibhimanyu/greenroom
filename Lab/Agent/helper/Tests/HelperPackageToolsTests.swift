import AVFoundation
import XCTest

final class HelperPackageToolsTests: XCTestCase {
    private func word(_ v: UInt64, _ bytes: Int) -> Data { Data((0..<bytes).reversed().map { UInt8(v >> ($0 * 8) & 0xFF) }) }

    /// Opus packets with a gap between them come out as AAC exactly as long as asked, plus the priming.
    func testAACIsAsLongAsAskedWithSilenceInTheGaps() throws {
        for channels in [1, 2] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let encoder = try XCTUnwrap(OpusEncoder(channels: channels))
            var input = Data()
            for at in [0, 960, 96_000, 96_960] as [UInt64] {
                let tone = (0..<960 * channels).map { Float(sin(Double($0 / channels) * 2 * .pi * 440 / 48_000)) * 0.3 }
                let packet = try XCTUnwrap(encoder.encode(tone))
                input.append(word(at, 8)); input.append(word(UInt64(packet.count), 4)); input.append(packet)
            }
            let source = dir.appendingPathComponent("in"), out = dir.appendingPathComponent("out")
            try input.write(to: source)
            XCTAssertEqual(PackageTools.run(["--encode-aac", source.path, out.path, "\(channels)", "144000"]), 0)

            let bytes = [UInt8](try Data(contentsOf: out))
            func number(_ at: Int) -> Int { bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
            let priming = number(0)
            var at = 4, packets = 0
            while at < bytes.count { at += 4 + number(at); packets += 1 }
            XCTAssertEqual(at, bytes.count)
            XCTAssertGreaterThan(priming, 0)
            XCTAssertGreaterThanOrEqual(packets * 1024, 144_000 + priming)
            XCTAssertLessThan(packets * 1024, 144_000 + priming + 3 * 1024)
        }
    }

    func testOtherArgumentsAreNotItsOwn() {
        XCTAssertNil(PackageTools.run(["--socket", "x"]))
        XCTAssertEqual(PackageTools.run(["--encode-aac", "a"]), 64)
    }
}

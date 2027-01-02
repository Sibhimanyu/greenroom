import AVFoundation
import VideoToolbox
import XCTest

/// The writer's input raises, which ends the app, on a property its encoder lacks. HEVC without the hardware has no
/// DataRateLimits, so the encoder is asked first.
final class LabStageEncoderTests: XCTestCase {
    private let limits = kVTCompressionPropertyKey_DataRateLimits as String

    override func tearDown() { StageEncoder.testEncoderProperties = nil; super.tearDown() }

    private func settings(_ codec: AVVideoCodecType) -> [String: Any] {
        [AVVideoCodecKey: codec, AVVideoWidthKey: 1280, AVVideoHeightKey: 720,
         AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false],
         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000, limits: [1_000_000, 1]] as [String: Any]]
    }

    private func compression(_ settings: [String: Any]) -> [String: Any] {
        settings[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
    }

    /// The real encoders, with the hardware turned off: what crashed (2027-01-02), for the screen's and the camera's codec.
    func testWithoutTheHardwareTheRateCapIsLeftOut() throws {
        for (codec, layer) in [(AVVideoCodecType.hevc, LayerEncoderProfile.Codec.hevc), (.hevcWithAlpha, .hevcWithAlpha)] {
            let asked = try StageEncoder.askingTheEncoder(settings(codec), codec: layer, size: CGSize(width: 1280, height: 720))
            XCTAssertNil(compression(asked)[limits], codec.rawValue)
            XCTAssertNotNil(compression(asked)[AVVideoAverageBitRateKey])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("lab-encoder-\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            XCTAssertTrue(writer.canApply(outputSettings: asked, forMediaType: .video), codec.rawValue)
            _ = AVAssetWriterInput(mediaType: .video, outputSettings: asked)
        }
    }

    func testNoEncoderFailsALayerButNotTheRecordingItself() throws {
        StageEncoder.testEncoderProperties = { _ in nil }
        let size = CGSize(width: 1280, height: 720)
        XCTAssertThrowsError(try StageEncoder.askingTheEncoder(settings(.hevc), codec: .hevc, size: size))
        XCTAssertNil(compression(try StageEncoder.askingTheEncoder(settings(.h264), codec: nil, size: size))[limits])
    }

    func testAnEncoderThatHasTheRateCapKeepsIt() throws {
        let key = limits
        StageEncoder.testEncoderProperties = { _ in [key] }
        let asked = try StageEncoder.askingTheEncoder(settings(.hevc), codec: .hevc, size: CGSize(width: 1280, height: 720))
        XCTAssertNotNil(compression(asked)[limits])
    }
}

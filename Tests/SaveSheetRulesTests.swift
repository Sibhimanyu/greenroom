import XCTest

/// The Save sheet's "For" choice, the output size and the size estimate
/// (docs/specs/editor-redesign.md R51 to R54).
final class SaveSheetRulesTests: XCTestCase {
    // Spec: editor-redesign R51
    func testTheThreeChoices() {
        XCTAssertEqual(SaveFor.allCases, [.sharing, .bestQuality, .smallFile])
        XCTAssertEqual(SaveFor.allCases.map(\.title), ["Sharing", "Best quality", "Small file"])
        XCTAssertEqual(SaveFor.sharing.maxHeight, 1080)
        XCTAssertFalse(SaveFor.sharing.hevc)
        XCTAssertNil(SaveFor.bestQuality.maxHeight)
        XCTAssertFalse(SaveFor.bestQuality.hevc)
        XCTAssertEqual(SaveFor.smallFile.maxHeight, 720)
        XCTAssertTrue(SaveFor.smallFile.hevc)
        XCTAssertEqual(SaveFor.defaultChoice, .sharing)
    }

    // Spec: editor-redesign R51
    func testAChoiceIsRecognisedFromTheFormatAndSize() {
        XCTAssertEqual(SaveFor.matching(hevc: false, mov: false, maxHeight: 1080), .sharing)
        XCTAssertEqual(SaveFor.matching(hevc: false, mov: false, maxHeight: nil), .bestQuality)
        XCTAssertEqual(SaveFor.matching(hevc: true, mov: false, maxHeight: 720), .smallFile)
        XCTAssertNil(SaveFor.matching(hevc: true, mov: false, maxHeight: nil), "set by hand under Format and size")
        XCTAssertNil(SaveFor.matching(hevc: false, mov: true, maxHeight: 1080), "a MOV is a hand-made choice")
    }

    // Spec: editor-redesign R52
    func testTheLineUnderTheChoiceSaysWhatItGivesAndTheSize() {
        XCTAssertEqual(SaveFor.sharing.line(estimate: "1.1 GB"), "Sharing: up to 1080p, plays everywhere. About 1.1 GB.")
        XCTAssertEqual(SaveFor.bestQuality.line(estimate: "2.4 GB"),
                       "Best quality: the size it was recorded at. About 2.4 GB.")
        XCTAssertEqual(SaveFor.smallFile.line(estimate: "480 MB"),
                       "Small file: up to 720p, easiest to keep and send. About 480 MB.")
        XCTAssertEqual(SaveFor.sharing.line(estimate: nil), "Sharing: up to 1080p, plays everywhere.")
        for choice in SaveFor.allCases {
            XCTAssertFalse(choice.line(estimate: "1 GB").contains("\u{2014}"), "no em dashes")
        }
    }

    // Spec: editor-redesign R53
    func testOutputSizeNeverGrowsAndStaysEven() {
        XCTAssertTrue(SaveSizing.outputSize(width: 2880, height: 1800, maxHeight: 1080) == (1728, 1080))
        XCTAssertTrue(SaveSizing.outputSize(width: 1920, height: 1080, maxHeight: 1080) == (1920, 1080))
        XCTAssertTrue(SaveSizing.outputSize(width: 1280, height: 720, maxHeight: 1080) == (1280, 720), "never upscaled")
        XCTAssertTrue(SaveSizing.outputSize(width: 3840, height: 2160, maxHeight: 720) == (1280, 720))
        XCTAssertTrue(SaveSizing.outputSize(width: 2880, height: 1800, maxHeight: nil) == (2880, 1800))
        XCTAssertTrue(SaveSizing.outputSize(width: 1001, height: 563, maxHeight: nil) == (1000, 562), "even sides")
        XCTAssertTrue(SaveSizing.outputSize(width: 1080, height: 1920, maxHeight: 720) == (720, 1280),
                      "the shorter side is the one limited")
    }

    // Spec: editor-redesign R53
    func testBitrateHasAFloorAndHevcNeedsLess() {
        XCTAssertEqual(SaveSizing.bitrate(width: 1920, height: 1080, hevc: false), 3_000_000)
        XCTAssertEqual(SaveSizing.bitrate(width: 1280, height: 720, hevc: true), 1_500_000)
        XCTAssertEqual(SaveSizing.bitrate(width: 3840, height: 2160, hevc: false), Int(3840.0 * 2160 * 0.8))
        XCTAssertLessThan(SaveSizing.bitrate(width: 3840, height: 2160, hevc: true),
                          SaveSizing.bitrate(width: 3840, height: 2160, hevc: false))
    }

    // Spec: editor-redesign R54
    func testTheEstimateIsTheEncodersOwnBitrateTimesTheLength() {
        // (3 000 000 video + 128 000 audio) bits a second for 600 seconds.
        XCTAssertEqual(SaveSizing.estimatedBytes(width: 1920, height: 1080, hevc: false, seconds: 600, hasAudio: true),
                       234_600_000)
        XCTAssertEqual(SaveSizing.estimatedBytes(width: 1920, height: 1080, hevc: false, seconds: 600, hasAudio: false),
                       225_000_000)
        XCTAssertEqual(SaveSizing.estimatedBytes(width: 1920, height: 1080, hevc: false, seconds: 0, hasAudio: true), 0)
        let sharing = SaveSizing.estimatedBytes(width: 2880, height: 1800, hevc: false, seconds: 2400, hasAudio: true,
                                                maxHeight: 1080)
        let small = SaveSizing.estimatedBytes(width: 2880, height: 1800, hevc: true, seconds: 2400, hasAudio: true,
                                              maxHeight: 720)
        let best = SaveSizing.estimatedBytes(width: 2880, height: 1800, hevc: false, seconds: 2400, hasAudio: true)
        XCTAssertLessThan(small, sharing)
        XCTAssertLessThan(sharing, best)
    }

    // Spec: editor-redesign R54
    func testTheSizeWord() {
        XCTAssertEqual(SaveWords.size(bytes: 1_100_000_000), "1.1 GB")
        XCTAssertEqual(SaveWords.size(bytes: 480_000_000), "480 MB")
    }
}

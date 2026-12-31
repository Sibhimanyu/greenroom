//
//  LabWebCopyRulesTests.swift
//
//  Sizes, names, frame counts and `lab-web.json` of the web copies (docs/specs/lab-web.md LW4).
//
import XCTest

final class LabWebCopyRulesTests: XCTestCase {
    private typealias Rules = LabWebCopyRules

    func testSizesAreNeverLargerKeepTheShapeAndAreEven() {
        XCTAssertEqual(Rules.size(sourceWidth: 2560, sourceHeight: 1440, maxWidth: 1920), .init(width: 1920, height: 1080))
        XCTAssertEqual(Rules.size(sourceWidth: 2560, sourceHeight: 1662, maxWidth: 1920), .init(width: 1920, height: 1246))
        XCTAssertEqual(Rules.size(sourceWidth: 1280, sourceHeight: 800, maxWidth: 1920), .init(width: 1280, height: 800))
        XCTAssertEqual(Rules.size(sourceWidth: 1365, sourceHeight: 767, maxWidth: 1920), .init(width: 1364, height: 766))
        XCTAssertEqual(Rules.size(sourceWidth: 1440, sourceHeight: 2560, maxWidth: 1280), .init(width: 1280, height: 2274))
    }

    func testBitratesFollowThePixels() {
        XCTAssertEqual(Rules.bitrate(.screen, size: .init(width: 1920, height: 1080)), 3_000_000)
        XCTAssertEqual(Rules.bitrate(.screen, size: .init(width: 1920, height: 1246)), 3_000_000)
        XCTAssertEqual(Rules.bitrate(.screen, size: .init(width: 640, height: 360)), 800_000)
        XCTAssertEqual(Rules.bitrate(.camera, size: .init(width: 1280, height: 720)), 1_500_000)
    }

    func testFrameCounts() {
        XCTAssertEqual(Rules.frameCount(seconds: 6), 180)
        XCTAssertEqual(Rules.frameCount(seconds: 6.01), 181)
        XCTAssertEqual(Rules.frameCount(seconds: 0), 1)
    }

    func testNamesAreSafeForFilesAndAddresses() {
        XCTAssertEqual(Rules.safeName("This Mac"), "This Mac")
        XCTAssertEqual(Rules.safeName("Priya\u{2019}s Mac (2)"), "Priyas Mac (2)")
        XCTAssertEqual(Rules.safeName("QA/Lab: #1 & 50% \u{1F389}"), "QA-Lab- -1 - 50")
        XCTAssertEqual(Rules.safeName("\u{1F389}"), "Device")
        XCTAssertEqual(Rules.safeName("Jos\u{E9} ?.."), "Jos\u{E9}")
        XCTAssertEqual(Rules.safeNames(["a/b", "a?b", "A-B"]), ["a-b", "a-b (2)", "A-B (3)"])
    }

    func testTheManifestLeavesOutWhatIsMissing() throws {
        var device = LabWebManifest.Device(name: "This Mac")
        device.screen = "web/Take 1 - This Mac.mp4"
        device.mic = .init(path: "Take 1 voices/This Mac mic.m4a", offset: 0.12000004)
        device.data = [:]
        let takes = [LabWebManifest.Take(no: 2, name: "Take 2", seconds: 1, devices: [LabWebManifest.Device(name: "Empty")]),
                     LabWebManifest.Take(no: 1, name: "Take 1", seconds: 20.40004, log: "Take 1.lab.json", devices: [device])]
        let manifest = Rules.manifest(takes: takes, notes: nil)
        XCTAssertEqual(manifest.takes.map(\.no), [1])
        XCTAssertEqual(manifest.takes[0].seconds, 20.4)
        XCTAssertEqual(manifest.takes[0].devices[0].mic?.offset, 0.12)
        let text = String(decoding: try Rules.encode(manifest), as: UTF8.self)
        for absent in ["null", "camera", "sound", "data", "transcript", "controlRoom", "notes"] {
            XCTAssertFalse(text.contains("\"\(absent)\""), absent)
        }
        XCTAssertTrue(text.contains("web/Take 1 - This Mac.mp4"))
    }
}

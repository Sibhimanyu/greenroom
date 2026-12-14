import XCTest

// Spec: studio-recording R64.1, R64.4, R64.5
final class TakeLayerManifestTests: XCTestCase {

    private func document(screen: String? = "ok", camera: String? = "ok", camera2: String? = nil,
                          reason: String? = nil) -> LayerDocument {
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 5)
        if let screen { doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", size: LayerSize(width: 2560, height: 1600), status: screen, reason: reason) }
        if let camera { doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: true, status: camera, reason: reason) }
        if let camera2 { doc.tracks.camera2 = LayerTrackInfo(file: "camera2.mov", codec: "hevcWithAlpha", alpha: true, status: camera2, reason: reason, startOffset: 1.5) }
        return doc
    }
    private let all: (String) -> Bool = { _ in true }

    func testWhichLayersEachCombinationNeeds() {
        XCTAssertEqual(TakeLayerRules.needed(sharing: false, camera1On: true, camera2Used: false), [.camera1])
        XCTAssertEqual(TakeLayerRules.needed(sharing: true, camera1On: true, camera2Used: false), [.screen, .camera1])
        XCTAssertEqual(TakeLayerRules.needed(sharing: true, camera1On: true, camera2Used: true), [.screen, .camera1, .camera2])
        XCTAssertEqual(TakeLayerRules.needed(sharing: true, camera1On: false, camera2Used: true), [.screen])
        XCTAssertEqual(TakeLayerRules.needed(sharing: false, camera1On: false, camera2Used: false), [])
    }

    func testScreenKeepsItsOwnShape() {
        XCTAssertEqual(TakeLayerRules.screenFileSize(source: CGSize(width: 1920, height: 1200)), CGSize(width: 1920, height: 1200))
        let big = TakeLayerRules.screenFileSize(source: CGSize(width: 5120, height: 2880))
        XCTAssertEqual(big, CGSize(width: 2560, height: 1440))
        let tall = TakeLayerRules.screenFileSize(source: CGSize(width: 900, height: 1601))
        XCTAssertEqual(tall.width.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertEqual(tall.height.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertEqual(TakeLayerRules.screenFileSize(source: .zero), CGSize(width: 1920, height: 1080))
    }

    func testFitFillsSameShapeAndCentresOtherShapes() {
        let size = CGSize(width: 1920, height: 1200)
        XCTAssertEqual(TakeLayerRules.fit(source: CGSize(width: 3840, height: 2400), into: size), CGRect(origin: .zero, size: size))
        let r = TakeLayerRules.fit(source: CGSize(width: 1000, height: 1000), into: size)
        XCTAssertEqual(r.width, 1200); XCTAssertEqual(r.minX, 360)
    }

    func testReadsTwoCameraTakeWithOffsets() {
        let m = TakeLayerManifest(document: document(camera2: "ok"), fileExists: all)
        XCTAssertEqual(m.version, 2)
        XCTAssertEqual(m.entries.map(\.kind), [.screen, .camera1, .camera2])
        XCTAssertEqual(m.entry(.camera2)?.startOffset, 1.5)
        XCTAssertEqual(m.entry(.screen)?.size, LayerSize(width: 2560, height: 1600))
        XCTAssertEqual(m.entry(.camera1)?.hasMask, true)
        XCTAssertNil(TakeLayerRules.cannotEditLine(m))
    }

    func testOldOneCameraTakeKeepsWorking() {
        let m = TakeLayerManifest(document: document(), fileExists: all)
        XCTAssertEqual(m.entries.map(\.kind), [.screen, .camera1])
        XCTAssertEqual(m.entry(.camera1)?.startOffset, 0)
        XCTAssertNil(TakeLayerRules.cannotEditLine(m))
    }

    func testOldTakeJSONWithoutNewKeysDecodes() throws {
        let json = #"{"version":1,"take":"T.mp4","canvas":{"width":1920,"height":1080},"frameRate":30,"clock":"c","firstFramePTS":0,"tracks":{"screen":{"file":"screen.mp4","codec":"hevc","status":"ok"}},"events":[]}"#
        let doc = try JSONDecoder().decode(LayerDocument.self, from: Data(json.utf8))
        let m = TakeLayerManifest(document: doc, fileExists: all)
        XCTAssertEqual(m.entries.map(\.kind), [.screen])
    }

    func testNoLayersAtAllIsNoEntriesAndNoLine() {
        let m = TakeLayerManifest(document: nil, fileExists: all)
        XCTAssertTrue(m.entries.isEmpty)
        XCTAssertNil(TakeLayerRules.cannotEditLine(m))
    }

    func testFailedLayerIsNamedInOneCalmLine() {
        let m = TakeLayerManifest(document: document(camera2: "failed", reason: "disk"), fileExists: all)
        XCTAssertEqual(m.entry(.camera2)?.status, .failed)
        XCTAssertEqual(TakeLayerRules.cannotEditLine(m), "Camera 2 could not be saved for editing. The recording itself is complete.")
    }

    func testTwoFailuresAndAMissingFile() {
        let m = TakeLayerManifest(document: document(screen: "failed", camera: "ok", camera2: "ok"),
                                  fileExists: { $0 != "camera2.mov" })
        XCTAssertEqual(m.entry(.camera2)?.status, .missing)
        XCTAssertEqual(TakeLayerRules.cannotEditLine(m),
                       "The screen and Camera 2 could not be saved for editing. The recording itself is complete.")
    }

    func testOffLayerIsNotAnError() {
        let m = TakeLayerManifest(document: document(screen: "off"), fileExists: all)
        XCTAssertNil(TakeLayerRules.cannotEditLine(m))
    }

    func testCostLine() {
        XCTAssertNil(TakeLayerRules.costLine(bytes: 100, seconds: 0))
        XCTAssertEqual(TakeLayerRules.costLine(bytes: 60_000_000, seconds: 60),
                       "Layers took 60 MB a minute (about 3.6 GB an hour).")
    }
}

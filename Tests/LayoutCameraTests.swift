import XCTest

/// The camera piece (spot, size, shape): app-wide, read from the defaults keys and written by `MeetingSetupStore`.
/// A workspace owns none of it (layouts-builder R50.1).
final class LayoutCameraTests: XCTestCase {
    private func defaults(_ values: [String: Any] = [:]) -> UserDefaults {
        let name = "layout-camera-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        for (k, v) in values { d.set(v, forKey: k) }
        return d
    }

    private func globalCamera() -> LayoutCamera {
        var c = LayoutCamera()
        c.shape = .roundedRectangle
        c.widthFraction = 0.3
        c.rightInset = 0.1
        c.bottomInset = 0.2
        c.cutoutHeightFraction = 0.7
        c.cutoutRightInset = 0.05
        return c
    }

    // MARK: A workspace owns no camera

    // Spec: layouts-builder R50.1: a new blank workspace, a duplicate and a starter added later carry only windows.
    func testNoWorkspaceCarriesACameraOrShare() throws {
        var lib = LayoutLibrary(templates: [LayoutTemplate(name: "One"), LayoutTemplate(name: "Two", twoDisplays: TwoDisplay())])
        _ = lib.addBlank()
        _ = lib.duplicate(lib.templates[0].id)
        lib.addStarters(notIn: [])
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(lib), encoding: .utf8))
        for key in ["\"camera\"", "\"share\"", "\"cameraState\""] { XCTAssertFalse(json.contains(key), key) }
    }

    func testGlobalsReadFromDefaultsWithShippedFallbacks() {
        XCTAssertEqual(LayoutCamera.global(from: defaults()), LayoutCamera())
        let d = defaults(["webcamShape": "cutout", "bubbleWidthFraction": 0.4, "cutoutRightInset": 0.3])
        let c = LayoutCamera.global(from: d)
        XCTAssertEqual(c.shape, .cutout)
        XCTAssertEqual(c.widthFraction, 0.4)
        XCTAssertEqual(c.cutoutRightInset, 0.3)
        XCTAssertEqual(c.rightInset, PresenceBox().rightInset)
    }

    // MARK: Codable

    // Spec: layouts-builder R50.5: an old file with a camera and share in the workspace loads; they are not kept.
    func testOldFileWithACameraAndShareDecodesAndDropsThem() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"Old","oneDisplay":[],"camera":{"shape":"cutout"},"share":{"kind":"whiteboard"},"cameraState":"off"}"#
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: Data(json.utf8))
        XCTAssertEqual(t.name, "Old")
        XCTAssertEqual(t, LayoutTemplate(id: t.id, name: "Old"))
    }

    func testCameraDefaultsEqualTodaysGlobals() throws {
        let c = try JSONDecoder().decode(LayoutCamera.self, from: Data("{}".utf8))
        let shipped = PresenceBox()
        XCTAssertEqual(c.shape, .circle)
        XCTAssertEqual(c.widthFraction, shipped.widthFraction)
        XCTAssertEqual(c.rightInset, shipped.rightInset)
        XCTAssertEqual(c.bottomInset, shipped.bottomInset)
        XCTAssertEqual(c.cutoutHeightFraction, shipped.cutoutHeightFraction)
        XCTAssertEqual(c.cutoutRightInset, shipped.cutoutRightInset)
        let odd = try JSONDecoder().decode(LayoutCamera.self, from: Data(#"{"shape":"nonsense","widthFraction":0.3}"#.utf8))
        XCTAssertEqual(odd.shape, .circle)
        XCTAssertEqual(odd.widthFraction, 0.3)
    }

    // Spec: layouts-builder R50.2: the camera piece goes through the store, not the library.
    func testTheCameraPieceRoundTripsThroughTheStore() {
        let d = defaults()
        let fallback = MeetingSetup.Values(cameraState: .everyoneAndMe, cameraPiece: LayoutCamera(), share: ShareTarget())
        var values = fallback
        values.cameraPiece = globalCamera()
        MeetingSetupStore.save(values, settings: [.cameraPiece], to: d)
        XCTAssertEqual(MeetingSetupStore.load(from: d, fallback: fallback).cameraPiece, globalCamera())
        XCTAssertEqual(LayoutCamera.global(from: d), globalCamera())
    }

    // R4.1: the camera defaults keys have one home, read by the global fallback.
    func testTheCameraDefaultsKeysAreListedOnce() {
        let d = defaults(["webcamShape": "square", "bubbleWidthFraction": 0.31])
        XCTAssertTrue(LayoutCamera.defaultsKeys.contains("webcamShape"))
        XCTAssertTrue(LayoutCamera.defaultsKeys.contains("cutoutRightInset"))
        XCTAssertEqual(Set(LayoutCamera.defaultsKeys).count, 6)
        XCTAssertEqual(LayoutCamera.global(from: d).widthFraction, 0.31)
    }

    // R4.1: a layout's description says where its camera sits.
    func testTheCameraCornerIsSpokenFromItsSpot() {
        XCTAssertEqual(LayoutCamera().cornerPhrase, "bottom right")
        var c = LayoutCamera(); c.rightInset = 0.8
        XCTAssertEqual(c.cornerPhrase, "bottom left")
        c.bottomInset = 0.8
        XCTAssertEqual(c.cornerPhrase, "top left")
        c.rightInset = 0.02
        XCTAssertEqual(c.cornerPhrase, "top right")
    }

    func testBoxCarriesTheShape() {
        var c = globalCamera(); c.shape = .cutout
        XCTAssertTrue(c.box.isCutout)
        XCTAssertEqual(c.box.widthFraction, 0.3)
    }
}

import XCTest

final class LabMarkRulesTests: XCTestCase {
    private func rec(_ n: Double) -> LabMarkRecord { LabMarkRecord(tool: "pen", color: "#FF0000", points: [[n, n]]) }

    func testReferenceSizeKeepsAspectAndFallsBack() {
        XCTAssertEqual(LabMarkRules.referenceSize(aspect: 2), CGSize(width: 1000, height: 500))
        XCTAssertEqual(LabMarkRules.referenceSize(aspect: .nan).width, 1000)
        XCTAssertEqual(LabMarkRules.referenceSize(aspect: 0).height, (1000 / (16.0 / 9.0)).rounded())
    }

    func testNormalisedIsZeroToOneAndClamped() {
        let ref = CGSize(width: 1000, height: 500)
        let out = LabMarkRules.normalised([CGPoint(x: 500, y: 250), CGPoint(x: -20, y: 900)], reference: ref)
        XCTAssertEqual(out[0][0], 0.5, accuracy: 0.001); XCTAssertEqual(out[0][1], 0.5, accuracy: 0.001)
        XCTAssertEqual(out[1][0], 0, accuracy: 0.001); XCTAssertEqual(out[1][1], 1, accuracy: 0.001)
        XCTAssertTrue(LabMarkRules.normalised([CGPoint(x: 1, y: 1)], reference: .zero).isEmpty)
    }

    func testHex() {
        XCTAssertEqual(LabMarkRules.hex(red: 1, green: 0, blue: 0.5), "#FF0080")
    }

    func testEventsForBeginEndEraseAndClear() {
        let empty = LabMarkRules.State()
        let drawing = LabMarkRules.State(marks: [], inProgress: rec(0.1))
        let one = LabMarkRules.State(marks: [rec(0.1)], inProgress: nil)
        let two = LabMarkRules.State(marks: [rec(0.1), rec(0.2)], inProgress: nil)
        XCTAssertEqual(LabMarkRules.events(from: empty, to: drawing, eraserActive: false, at: 1, device: "d").map(\.kind), [.markBegin])
        XCTAssertEqual(LabMarkRules.events(from: drawing, to: one, eraserActive: false, at: 2, device: "d").map(\.kind), [.markEnd])
        XCTAssertEqual(LabMarkRules.events(from: one, to: two, eraserActive: false, at: 3, device: "d").map(\.kind), [.markEnd])
        XCTAssertEqual(LabMarkRules.events(from: two, to: one, eraserActive: true, at: 4, device: "d").map(\.kind), [.markErase])
        XCTAssertEqual(LabMarkRules.events(from: two, to: empty, eraserActive: false, at: 5, device: "d").map(\.kind), [.markClear])
        XCTAssertEqual(LabMarkRules.events(from: two, to: empty, eraserActive: true, at: 5, device: "d").map(\.kind), [.markErase],
                       "rubbing out the last mark is an erase, not the trash button")
        XCTAssertTrue(LabMarkRules.events(from: one, to: one, eraserActive: false, at: 6, device: "d").isEmpty)
    }

    func testReplayFollowsTheLogToAMoment() {
        let events = [
            LabEventRules.mark(.markEnd, at: 100, device: "d", stroke: rec(0.1)),
            LabEventRules.mark(.markEnd, at: 200, device: "d", stroke: rec(0.2)),
            LabEventRules.markErase(at: 300, device: "d", remaining: [rec(0.2)]),
            LabEventRules.mark(.markEnd, at: 250, device: "other", stroke: rec(0.9)),
            LabEventRules.markClear(at: 400, device: "d"),
        ]
        XCTAssertEqual(LabMarkRules.replay(events, device: "d", atMs: 50), [])
        XCTAssertEqual(LabMarkRules.replay(events, device: "d", atMs: 250).count, 2)
        XCTAssertEqual(LabMarkRules.replay(events, device: "d", atMs: 350), [rec(0.2)])
        XCTAssertEqual(LabMarkRules.replay(events, device: "d", atMs: 500), [])
    }

    func testGeometry() {
        let r = LabGeometryRules.fit(aspect: 2, in: CGSize(width: 400, height: 400))
        XCTAssertEqual(r.width, 400); XCTAssertEqual(r.height, 200); XCTAssertEqual(r.midY, 200)
        XCTAssertEqual(LabGeometryRules.columns(count: 1), 1)
        XCTAssertEqual(LabGeometryRules.columns(count: 2), 2)
        XCTAssertEqual(LabGeometryRules.columns(count: 4), 2)
        let tile = CGRect(x: 0, y: 0, width: 400, height: 225)
        let cam = LabGeometryRules.cameraRect(in: tile, cameraAspect: 4.0 / 3.0)
        XCTAssertTrue(tile.contains(cam))
        XCTAssertEqual(cam.width, 96, accuracy: 0.01)
    }
}

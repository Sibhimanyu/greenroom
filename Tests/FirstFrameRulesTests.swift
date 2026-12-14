import XCTest

// Spec: studio-recording R78
final class FirstFrameRulesTests: XCTestCase {

    private let all = FirstFramePieces(screen: true, camera: true, camera2: true)

    func testNothingExpectedWritesAtOnce() {
        var gate = FirstFrameGate(expected: .none, startedAt: 10)
        XCTAssertEqual(gate.admit(frameTime: 10.01, now: 10.01), .write)
    }

    func testHoldsUntilALayerFrameHasEveryExpectedPiece() {
        var gate = FirstFrameGate(expected: all, startedAt: 10)
        XCTAssertEqual(gate.admit(frameTime: 10.02, now: 10.02), .hold, "no layer frame yet: Ink and one camera")
        gate.noteLayers(have: FirstFramePieces(screen: false, camera: false, camera2: true), at: 10.03)
        XCTAssertEqual(gate.admit(frameTime: 10.04, now: 10.04), .hold)
        gate.noteLayers(have: all, at: 10.10)
        XCTAssertEqual(gate.admit(frameTime: 10.10, now: 10.12), .hold, "the program frame of the same tick may predate it")
        XCTAssertEqual(gate.admit(frameTime: 10.13, now: 10.14), .write)
        XCTAssertEqual(gate.admit(frameTime: 10.16, now: 10.17), .write, "open stays open")
    }

    func testAPieceMissingAtTheLimitStartsAnywayAndNamesIt() {
        var gate = FirstFrameGate(expected: all, startedAt: 10)
        gate.noteLayers(have: FirstFramePieces(screen: true, camera: true, camera2: false), at: 10.5)
        XCTAssertEqual(gate.admit(frameTime: 11, now: 11), .hold)
        XCTAssertEqual(gate.admit(frameTime: 13.0, now: 13.0), .writeAnyway(missing: ["camera 2"]))
        XCTAssertEqual(gate.admit(frameTime: 13.03, now: 13.03), .write)
    }

    func testNoLayerFrameAtAllNamesEveryExpectedPiece() {
        var gate = FirstFrameGate(expected: FirstFramePieces(screen: true, camera: true, camera2: false), startedAt: 0)
        XCTAssertEqual(gate.admit(frameTime: 3.5, now: 3.5), .writeAnyway(missing: ["screen", "camera"]))
    }

    func testOnlyExpectedPiecesAreRequired() {
        var gate = FirstFrameGate(expected: FirstFramePieces(screen: true, camera: false, camera2: false), startedAt: 0)
        gate.noteLayers(have: FirstFramePieces(screen: true, camera: false, camera2: false), at: 1)
        XCTAssertEqual(gate.admit(frameTime: 1.05, now: 1.05), .write)
    }
}

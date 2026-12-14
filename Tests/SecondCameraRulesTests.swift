import XCTest

// Spec: studio-recording R66.1, R66.5 (the pure decision: when the second camera is open, and what it says).
final class SecondCameraRulesTests: XCTestCase {
    private typealias R = SecondCameraRules
    private let two = CameraPictureRules.Plan.two(.sideBySide)
    private let mac = SecondCameraSource.device("cam-2")

    // R66.1: the source is a device by id, the phone over wifi, or none.
    func testSourceFromTheSavedCamera() {
        XCTAssertNil(R.source(uid: nil))
        XCTAssertNil(R.source(uid: ""))
        XCTAssertEqual(R.source(uid: "cam-2"), .device("cam-2"))
        XCTAssertEqual(R.source(uid: Camera2Rules.wifiPhoneUID), .phone)
    }

    // R57.3 (moved from PreviewModeRulesTests): opens while the picture is Two and something draws it.
    func testOpensWhileTwoAndWanted() {
        XCTAssertEqual(R.action(open: nil, plan: two, source: mac, wanting: [.preview]), .open(mac))
        XCTAssertEqual(R.action(open: nil, plan: two, source: mac, wanting: []), .nothing, "preview hidden: closed, no CPU")
        XCTAssertEqual(R.action(open: nil, plan: .one, source: mac, wanting: [.meeting, .program, .preview]), .nothing)
        XCTAssertEqual(R.action(open: nil, plan: .auto, source: mac, wanting: [.meeting, .program, .preview]), .nothing, "auto-switch opens its own cameras")
        XCTAssertEqual(R.action(open: nil, plan: two, source: nil, wanting: [.meeting]), .nothing, "no second camera to open")
    }

    func testClosesWhenNobodyWantsOrThePlanIsOne() {
        XCTAssertEqual(R.action(open: mac, plan: two, source: mac, wanting: []), .close)
        XCTAssertEqual(R.action(open: mac, plan: .one, source: mac, wanting: [.program]), .close)
        XCTAssertEqual(R.action(open: mac, plan: two, source: nil, wanting: [.program]), .close, "Camera 2 became None")
        XCTAssertEqual(R.action(open: mac, plan: two, source: mac, wanting: [.program]), .nothing)
    }

    // R66.2: a source change while open restarts.
    func testASourceChangeRestarts() {
        let other = SecondCameraSource.device("cam-3")
        XCTAssertEqual(R.action(open: mac, plan: two, source: other, wanting: [.program]), .restart(other))
        XCTAssertEqual(R.action(open: mac, plan: two, source: .phone, wanting: [.program]), .restart(.phone))
        XCTAssertEqual(R.action(open: .phone, plan: two, source: .phone, wanting: [.meeting]), .nothing)
    }

    func testDrawersAreNamedInOrder() {
        XCTAssertEqual(R.drawers([.preview, .meeting]), ["the meeting", "Home\u{2019}s preview"])
        XCTAssertEqual(R.drawers([.program]), ["the recording"])
        XCTAssertEqual(R.drawers([.meeting, .program, .preview]), ["the meeting", "the recording", "Home\u{2019}s preview"])
        XCTAssertEqual(R.drawers([]), [])
    }
}

import XCTest

// Spec: meeting-audio R11. Pure parts only: what to capture for each share kind,
// what to leave out, the PCM handed to Zoom, the gates and the names. The capture,
// the Zoom audio source and the files need a live meeting.

final class OwnSharedSoundRulesTests: XCTestCase {
    // Spec: meeting-audio R11.1
    func testWhatToCapturePerShareKind() {
        XCTAssertEqual(OwnSharedSoundRules.capture(for: .app), .thatAppOnly)
        XCTAssertEqual(OwnSharedSoundRules.capture(for: .window), .thatAppOnly)
        XCTAssertEqual(OwnSharedSoundRules.capture(for: .display), .wholeMac)
        XCTAssertEqual(OwnSharedSoundRules.capture(for: .whiteboard), .nothing)
        XCTAssertEqual(OwnSharedSoundRules.capture(for: .nothing), .nothing)
    }

    // Spec: meeting-audio R11.2
    func testCaptureRunsOnlyForSharesWithSound() {
        XCTAssertTrue(OwnSharedSoundRules.wantsCapture(for: .display))
        XCTAssertTrue(OwnSharedSoundRules.wantsCapture(for: .app))
        XCTAssertTrue(OwnSharedSoundRules.wantsCapture(for: .window))
        XCTAssertFalse(OwnSharedSoundRules.wantsCapture(for: .whiteboard))
        XCTAssertFalse(OwnSharedSoundRules.wantsCapture(for: .nothing))
    }

    // Spec: meeting-audio R11.2
    func testExclusionsAreGreenroomAndZoom() {
        XCTAssertTrue(OwnSharedSoundRules.isExcluded(bundleID: "app.greenroom", own: "app.greenroom"))
        XCTAssertTrue(OwnSharedSoundRules.isExcluded(bundleID: "us.zoom.xos", own: "app.greenroom"))
        XCTAssertTrue(OwnSharedSoundRules.isExcluded(bundleID: "us.zoom.CptHost", own: "app.greenroom"))
        XCTAssertFalse(OwnSharedSoundRules.isExcluded(bundleID: "com.apple.Music", own: "app.greenroom"))
        XCTAssertFalse(OwnSharedSoundRules.isExcluded(bundleID: "us.zoomish", own: "app.greenroom"))
        XCTAssertFalse(OwnSharedSoundRules.isExcluded(bundleID: "", own: ""))
    }

    // Spec: meeting-audio R11.2
    func testChangingTheTargetRestartsTheCaptureOnlyWhenItMatters() {
        XCTAssertTrue(OwnSharedSoundRules.capture(changesFrom: .display, to: .app))
        XCTAssertTrue(OwnSharedSoundRules.capture(changesFrom: .app, to: .nothing))
        XCTAssertFalse(OwnSharedSoundRules.capture(changesFrom: .whiteboard, to: .nothing))
        XCTAssertFalse(OwnSharedSoundRules.capture(changesFrom: .nothing, to: .nothing))
    }

    // Spec: meeting-audio R11.3
    func testZoomGetsInt16StereoClippedAndEven() {
        let bytes = OwnSharedSoundRules.int16Bytes([0, 0.5, -0.5, 1, 2, -2])
        let ints = bytes.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        XCTAssertEqual(ints, [0, 16_384, -16_384, 32_767, 32_767, -32_767])
        XCTAssertEqual(bytes.count % 2, 0)
        // A trailing half frame is dropped.
        XCTAssertEqual(OwnSharedSoundRules.int16Bytes([0.5, 0.5, 0.5]).count, 4)
        XCTAssertTrue(OwnSharedSoundRules.int16Bytes([]).isEmpty)
    }

    // Spec: meeting-audio R11.3
    func testNaNBecomesSilence() {
        let ints = OwnSharedSoundRules.int16Bytes([.nan, .infinity]).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        XCTAssertEqual(ints, [0, 32_767])
    }

    // Spec: meeting-audio R11.4
    func testMixNeedsOnlyTheMeetingAudioSetting() {
        XCTAssertTrue(OwnSharedSoundRules.wantsMix(includeMeetingAudio: true))
        XCTAssertFalse(OwnSharedSoundRules.wantsMix(includeMeetingAudio: false))
    }

    // Spec: meeting-audio R11.5
    func testItsTrackIsCalledYou() {
        XCTAssertEqual(SharedSoundRules.title(sharer: OwnSharedSoundRules.ownerLabel), "Shared sound: You")
        XCTAssertEqual(SharedSoundRules.fileLabel(sharer: OwnSharedSoundRules.ownerLabel), "Shared sound - You")
    }

    // Spec: meeting-audio R11.3
    func testSoundGoesToZoomOnlyWhileTheChannelRuns() {
        XCTAssertTrue(OwnSharedSoundRules.sendsToZoom(channelRunning: true))
        XCTAssertFalse(OwnSharedSoundRules.sendsToZoom(channelRunning: false))
    }
}

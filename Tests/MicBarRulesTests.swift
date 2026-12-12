import XCTest

final class MicBarRulesTests: XCTestCase {
    // Spec: studio-recording R27.2: the bar spans 50 dB below full scale.
    func testFractionMapsFiftyDecibelsToTheBar() {
        XCTAssertEqual(MicBarRules.fraction(db: -50), 0, accuracy: 1e-9)
        XCTAssertEqual(MicBarRules.fraction(db: -25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MicBarRules.fraction(db: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(MicBarRules.fraction(db: -90), 0)
        XCTAssertEqual(MicBarRules.fraction(db: 6), 1)
    }

    // Spec: studio-recording R27.3: near full scale the bar says it clips.
    func testClipping() {
        XCTAssertFalse(MicBarRules.clipping(0.9))
        XCTAssertTrue(MicBarRules.clipping(0.97))
    }

    // Spec: studio-recording R27.2: the peak mark holds, then falls, and never falls under the level.
    func testPeakHoldsThenFalls() {
        var peak = MicBarRules.Peak()
        peak.update(level: 0.8, at: 0)
        peak.update(level: 0.2, at: 0.5)
        XCTAssertEqual(peak.value, 0.8, accuracy: 1e-9)
        peak.update(level: 0.2, at: 2.0)
        XCTAssertLessThan(peak.value, 0.8)
        XCTAssertGreaterThanOrEqual(peak.value, 0.2)
        peak.update(level: 0.2, at: 10)
        XCTAssertEqual(peak.value, 0.2, accuracy: 1e-9)
        peak.update(level: 0.9, at: 10.1)
        XCTAssertEqual(peak.value, 0.9, accuracy: 1e-9)
    }

    // Spec: studio-recording R27.4: no device, muted, not allowed and unmetered devices each have a face.
    func testFaces() {
        func face(_ d: Bool = true, _ m: Bool = false, _ p: MicBarRules.Permission = .granted, _ t: Bool = true) -> MicBarRules.Face {
            MicBarRules.face(hasDevice: d, muted: m, permission: p, metersThisDevice: t)
        }
        XCTAssertEqual(face(false), .noMicrophone)
        XCTAssertEqual(face(true, true), .muted)
        XCTAssertEqual(face(true, false, .notAsked), .needsPermission)
        XCTAssertEqual(face(true, false, .denied), .needsPermission)
        XCTAssertEqual(face(true, false, .granted, false), .named)
        XCTAssertEqual(face(), .listening)
        XCTAssertEqual(MicBarRules.caption(face: .noMicrophone, deviceName: "x"), "No microphone")
        XCTAssertEqual(MicBarRules.caption(face: .listening, deviceName: "MacBook Pro Microphone"), "MacBook Pro Microphone")
    }

    // Spec: studio-recording R27.5: listens only while Home is seen and no meeting runs.
    func testListensOnlyWhenNeeded() {
        XCTAssertTrue(MicBarRules.shouldListen(homeShown: true, windowSeen: true, sessionRunning: false, face: .listening))
        XCTAssertFalse(MicBarRules.shouldListen(homeShown: false, windowSeen: true, sessionRunning: false, face: .listening))
        XCTAssertFalse(MicBarRules.shouldListen(homeShown: true, windowSeen: false, sessionRunning: false, face: .listening))
        XCTAssertFalse(MicBarRules.shouldListen(homeShown: true, windowSeen: true, sessionRunning: true, face: .listening))
        XCTAssertFalse(MicBarRules.shouldListen(homeShown: true, windowSeen: true, sessionRunning: false, face: .needsPermission))
        XCTAssertFalse(MicBarRules.showsBar(homeShown: true, sessionRunning: true))
        XCTAssertTrue(MicBarRules.showsBar(homeShown: true, sessionRunning: false))
    }
}

import XCTest

final class LabConsoleRulesTests: XCTestCase {
    func testRecordNeedsAConnectedDevice() {
        XCTAssertNotNil(LabConsoleRules.recordBlockReason(state: .idle, readyDevices: 0, totalDevices: 2))
        XCTAssertNotNil(LabConsoleRules.recordBlockReason(state: .idle, readyDevices: 0, totalDevices: 0))
        XCTAssertNil(LabConsoleRules.recordBlockReason(state: .idle, readyDevices: 1, totalDevices: 2))
        XCTAssertNotNil(LabConsoleRules.recordBlockReason(state: .recording, readyDevices: 1, totalDevices: 1))
        XCTAssertNotNil(LabConsoleRules.recordBlockReason(state: .saving, readyDevices: 1, totalDevices: 1))
    }

    func testControlsFollowTheState() {
        let idle = LabConsoleRules.controls(state: .idle, readyDevices: 1, totalDevices: 1)
        XCTAssertTrue(idle.canRecord); XCTAssertFalse(idle.canPause); XCTAssertFalse(idle.canStop)
        let rec = LabConsoleRules.controls(state: .recording, readyDevices: 1, totalDevices: 1)
        XCTAssertFalse(rec.canRecord); XCTAssertTrue(rec.canPause); XCTAssertEqual(rec.pauseWord, "Pause"); XCTAssertTrue(rec.canStop)
        XCTAssertEqual(LabConsoleRules.controls(state: .paused, readyDevices: 1, totalDevices: 1).pauseWord, "Resume")
        XCTAssertFalse(LabConsoleRules.controls(state: .saving, readyDevices: 1, totalDevices: 1).canStop)
    }

    func testRecordingNote() {
        XCTAssertNil(LabConsoleRules.recordingNote(readyDevices: 2, totalDevices: 2))
        XCTAssertEqual(LabConsoleRules.recordingNote(readyDevices: 2, totalDevices: 3), "2 of 3 devices will record")
    }

    func testClock() {
        XCTAssertEqual(LabConsoleRules.clock(ms: 65_000), "1:05")
        XCTAssertEqual(LabConsoleRules.clock(ms: 3_725_000), "1:02:05")
    }

    func testNotesAreStampedAtTheFirstKeystrokeAndBelongToATake() {
        XCTAssertNotNil(LabNoteRules.blockReason(state: .idle))
        XCTAssertNil(LabNoteRules.blockReason(state: .paused))
        XCTAssertNil(LabNoteRules.note(text: "  ", firstKeystrokeMs: 10, takeName: "Take 1"))
        let n = try! XCTUnwrap(LabNoteRules.note(text: " hesitates ", firstKeystrokeMs: 4200, takeName: "Take 2"))
        XCTAssertEqual(n.text, "hesitates"); XCTAssertEqual(n.atMs, 4200); XCTAssertEqual(n.timedFrom, "Take 2")
        let other = try! XCTUnwrap(LabNoteRules.note(text: "x", firstKeystrokeMs: 1, takeName: "Take 1"))
        let early = try! XCTUnwrap(LabNoteRules.note(text: "y", firstKeystrokeMs: 100, takeName: "Take 2"))
        XCTAssertEqual(LabNoteRules.notes([n, other, early], take: "Take 2").map(\.text), ["y", "hesitates"])
    }

    func testStorageWatchdog() {
        XCTAssertEqual(LabStorageRules.watchdog(freeBytes: nil), .ok)
        XCTAssertEqual(LabStorageRules.watchdog(freeBytes: 1_000_000_000), .stop)
        XCTAssertEqual(LabStorageRules.watchdog(freeBytes: 3_000_000_000), .low)
        XCTAssertEqual(LabStorageRules.watchdog(freeBytes: 50_000_000_000), .ok)
        XCTAssertGreaterThan(LabStorageRules.bytesPerSecond(devices: 3), LabStorageRules.bytesPerSecond(devices: 1))
    }

    func testAudioRules() {
        XCTAssertEqual(LabAudioRules.meter(db: nil), 0)
        XCTAssertEqual(LabAudioRules.meter(db: -80), 0)
        XCTAssertEqual(LabAudioRules.meter(db: -30), 0.5, accuracy: 0.001)
        XCTAssertEqual(LabAudioRules.meter(db: 6), 1)
        XCTAssertEqual(LabAudioRules.monitorGain(muted: true), 0)
        XCTAssertEqual(LabAudioRules.monitorGain(muted: false), 1)
    }

    func testAFullQueueThatStoppedMovingIsStalledNotBehind() {
        XCTAssertFalse(LabAudioRules.isStalled(engineRunning: true, playerPlaying: true, sinceDrain: 0.1, limit: 0.6), "just behind: drop")
        XCTAssertTrue(LabAudioRules.isStalled(engineRunning: false, playerPlaying: true, sinceDrain: 0.1, limit: 0.6))
        XCTAssertTrue(LabAudioRules.isStalled(engineRunning: true, playerPlaying: false, sinceDrain: 0.1, limit: 0.6))
        XCTAssertTrue(LabAudioRules.isStalled(engineRunning: true, playerPlaying: true, sinceDrain: 2, limit: 0.6))
    }
}

//
//  LabGazeSessionRulesTests.swift
//
//  One-click gaze: how a calibration moves on, the quality words, the chip, and when to do it again.
//
import XCTest

final class LabGazeSessionRulesTests: XCTestCase {
    private func next(_ s: LabGazeTileState, _ i: LabGazeFlow.Input) -> LabGazeFlow.Step { LabGazeFlow.next(s, i, total: 9) }

    func testTheUsualRun() {
        var step = next(.none, .request(nowMs: 0))
        XCTAssertEqual(step.state, .waitingCamera(sinceMs: 0))
        XCTAssertTrue(step.state.isActive)
        step = next(step.state, .look(cameraReady: false, permissionMissing: false, nowMs: 1000))
        XCTAssertFalse(step.send)
        step = next(step.state, .look(cameraReady: true, permissionMissing: false, nowMs: 2000))
        XCTAssertEqual(step, .init(state: .calibrating(step: 1, total: 9), send: true))
        step = next(step.state, .dots(completed: true))
        XCTAssertEqual(step.state, .fitting)
        step = next(step.state, .fitted(errorPercent: 6))
        XCTAssertEqual(step.state, .ready(errorPercent: 6))
        XCTAssertEqual(next(step.state, .disconnected).state, step.state, "a calibration that stands stays")
        XCTAssertEqual(next(step.state, .request(nowMs: 5)).state, .waitingCamera(sinceMs: 5), "Recalibrate")
        XCTAssertEqual(next(step.state, .off).state, .none)
    }

    func testPermissionIsWaitedForAndThenTheCameraHasItsTime() {
        let waiting = next(.waitingCamera(sinceMs: 0), .look(cameraReady: false, permissionMissing: true, nowMs: 10)).state
        XCTAssertEqual(waiting, .waitingPermission)
        XCTAssertEqual(next(waiting, .look(cameraReady: false, permissionMissing: true, nowMs: 999_999)).state, waiting)
        XCTAssertEqual(next(waiting, .look(cameraReady: false, permissionMissing: false, nowMs: 999_999)).state, .waitingCamera(sinceMs: 999_999))
        XCTAssertTrue(next(waiting, .look(cameraReady: true, permissionMissing: false, nowMs: 1)).send)
    }

    func testTheWaysItFails() {
        XCTAssertEqual(next(.waitingCamera(sinceMs: 0), .look(cameraReady: false, permissionMissing: false, nowMs: 20_001)).state, .failed(.noCamera))
        let running = LabGazeTileState.calibrating(step: 3, total: 9)
        XCTAssertEqual(next(running, .skipped).state, .failed(.skipped))
        XCTAssertEqual(next(running, .dots(completed: false)).state, .failed(.skipped))
        XCTAssertEqual(next(running, .noAnswer).state, .failed(.noAnswer))
        XCTAssertEqual(next(running, .disconnected).state, .failed(.disconnected))
        XCTAssertEqual(next(.fitting, .fitted(errorPercent: nil)).state, .failed(.noFace))
        XCTAssertFalse(LabGazeTileState.failed(.noFace).isActive)
        XCTAssertEqual(next(running, .request(nowMs: 1)).state, running, "not while the dots show")
        XCTAssertEqual(next(.none, .dots(completed: true)).state, .none, "a late answer changes nothing")
    }

    func testQualityWordsAndChip() {
        XCTAssertEqual(LabGazeQuality.of(errorPercent: 7), .good)
        XCTAssertEqual(LabGazeQuality.of(errorPercent: 7.1), .fair)
        XCTAssertEqual(LabGazeQuality.of(errorPercent: 15), .fair)
        XCTAssertEqual(LabGazeQuality.of(errorPercent: 15.1), .rough)
        XCTAssertEqual(LabGazeText.status(.ready(errorPercent: 20), machine: "M"), "Gaze ready: rough")
        XCTAssertEqual(LabGazeText.status(.waitingPermission, machine: "Lab-01"), "Waiting for camera permission on Lab-01")
        XCTAssertNil(LabGazeText.status(.none, machine: "M"))
        XCTAssertNil(LabGazeText.chip(.none, lost: false))
        XCTAssertNil(LabGazeText.chip(.calibrating(step: 1, total: 9), lost: false))
        XCTAssertEqual(LabGazeText.chip(.ready(errorPercent: 5), lost: false), "Gaze ready")
        XCTAssertEqual(LabGazeText.chip(.ready(errorPercent: 5), lost: true), "Recalibrate")
        XCTAssertEqual(LabGazeText.chip(.failed(.noFace), lost: false), "Recalibrate")
    }

    func testLostWhenTheCameraStopsOrTheFaceIsAwayForLong() {
        func lost(_ frame: Int?, _ face: Int?, now: Int) -> Bool { LabGazeHealth.isLost(lastFrameMs: frame, lastFaceMs: face, sinceMs: 0, nowMs: now) }
        XCTAssertFalse(lost(nil, nil, now: 4000))
        XCTAssertTrue(lost(nil, nil, now: 5001), "no camera at all")
        XCTAssertFalse(lost(19_000, 15_000, now: 20_000))
        XCTAssertTrue(lost(14_000, 14_000, now: 20_000), "the camera dropped")
        XCTAssertTrue(lost(20_000, 9000, now: 20_000), "the face is gone")
    }

    func testTheLiveFilterSmoothsAndStartsOverAfterAGap() {
        var f = LabGazeLiveFilter()
        _ = f.add(.init(t: 0, x: 0.2, y: 0.2, confidence: 1))
        let jumped = f.add(.init(t: 100, x: 0.8, y: 0.2, confidence: 1))
        XCTAssertTrue(jumped.x > 0.2 && jumped.x < 0.8)
        XCTAssertEqual(f.add(.init(t: 2000, x: 0.9, y: 0.9, confidence: 1)).x, 0.9, accuracy: 1e-9)
    }
}

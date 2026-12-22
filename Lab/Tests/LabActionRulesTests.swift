//
//  LabActionRulesTests.swift
//
//  Confirm questions for several machines, result toasts and the Prepare run's progress.
//
import XCTest

final class LabActionRulesTests: XCTestCase {
    func testADestructiveActionNamesItsMachines() {
        let three = LabConfirmRules.confirm(.restart, machines: ["Lab-01", "Lab-02", "Lab-03"], recorded: [], clock: "4:12", recordedCount: 0)
        XCTAssertEqual(three?.title, "Restart 3 machines?")
        XCTAssertEqual(three?.message, "Lab-01, Lab-02 and Lab-03. Unsaved work on them may be lost.")
        XCTAssertNil(three?.recordingWarning)
        XCTAssertNil(LabConfirmRules.confirm(.lock, machines: ["a", "b"], recorded: [], clock: nil, recordedCount: 0))
    }

    func testARecordedMachineAsksTwice() {
        let ask = LabConfirmRules.confirm(.logOut, machines: ["Lab-01", "Lab-02"], recorded: ["Lab-02"], clock: "4:12", recordedCount: 2)
        XCTAssertEqual(ask?.recordingWarning, "Lab-02 is being recorded (4:12). This stops and saves the recording for all 2 machines in it.")
        XCTAssertEqual(ask?.recordingBox, "Stop the recording and log out")
        XCTAssertNil(LabConfirmRules.confirm(.restart, machines: ["Lab-01"], recorded: [], clock: "4:12", recordedCount: 1)?.recordingWarning,
                     "another machine's recording")
    }

    func testOneToastForSeveralMachines() {
        func ok(_ n: String) -> LabToastRules.Outcome { .init(name: n, ok: true) }
        func no(_ n: String, _ r: String) -> LabToastRules.Outcome { .init(name: n, ok: false, reason: r) }
        XCTAssertEqual(LabToastRules.summary(done: "Locked", [ok("Lab-01")]).text, "Locked Lab-01")
        XCTAssertFalse(LabToastRules.summary(done: "Locked", [ok("Lab-01")]).failed)
        XCTAssertEqual(LabToastRules.summary(done: "Locked", [ok("a"), ok("b"), ok("c")]).text, "Locked 3 machines")
        let mixed = LabToastRules.summary(done: "Locked", [ok("Lab-01"), ok("Lab-02"), no("Lab-04", "Lab-04 is not connected.")])
        XCTAssertEqual(mixed.text, "Locked 2 machines. Lab-04 could not: Lab-04 is not connected")
        XCTAssertTrue(mixed.failed)
        XCTAssertEqual(LabToastRules.summary(done: "Locked", [no("a", "x"), no("b", "x"), no("c", "x"), no("d", "x")]).text,
                       "a could not: x. b could not: x. c could not: x. 1 more could not")
        XCTAssertEqual(LabToastRules.wake(name: "Lab-06", sent: true).text, "Sent wake to Lab-06 \u{2014} may not work on this network")
        XCTAssertTrue(LabToastRules.wake(name: "Lab-06", sent: false).failed)
    }

    func testAPrepareRunKeepsWhatWasSkippedAndWhy() {
        var run = LabPrepareRun()
        XCTAssertEqual(run.line, "Starting\u{2026}")
        run.add(step: "quit_apps", ok: false, skipped: true, index: 1, total: 4, reason: "Skipped Notes: unsaved changes", app: "Notes")
        run.add(step: "quit_apps", ok: true, skipped: false, index: 1, total: 4, reason: nil, app: "Safari")
        run.add(step: "dnd", ok: false, skipped: true, index: 2, total: 4, reason: "this Mac cannot do it", app: nil)
        XCTAssertEqual(run.fraction, 0.5)
        XCTAssertEqual(run.warnings, ["Skipped Notes: unsaved changes", "Skipped: Do Not Disturb: this Mac cannot do it"])
        run.finish(ok: true, reason: nil)
        XCTAssertEqual(run.fraction, 1)
        XCTAssertEqual(run.line, "Done, with steps skipped")
        var failed = LabPrepareRun()
        failed.finish(ok: false, reason: "Lab-03 is not connected.")
        XCTAssertEqual(failed.warnings, ["Lab-03 is not connected."])
        XCTAssertEqual(failed.line, "Finished with problems")
    }
}

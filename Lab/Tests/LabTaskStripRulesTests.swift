import XCTest

final class LabTaskStripRulesTests: XCTestCase {
    private let tasks = (1...5).map { LabTask(id: "t\($0)", title: ["", "Sign in", "Find the refund page", "Request a refund", "Check the email", "Sign out"][$0]) }

    func testNothingStartedReadsStartTaskOne() {
        let s = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(), takeRunning: true)
        XCTAssertEqual(s.actionTitle, "Start Task 1")
        XCTAssertNil(s.actionReason)
        XCTAssertEqual(s.start, 0)
        XCTAssertFalse(s.endsRunning)
        XCTAssertEqual(s.label, "5 tasks, not started")
    }

    func testBeforeRecordingItSaysWhy() {
        let s = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(), takeRunning: false)
        XCTAssertEqual(s.actionReason, LabTaskStripRules.needsTakeWords)
    }

    func testRunningTaskTwoOfFive() {
        let s = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(runningIndex: 1, lastEndedIndex: 0), takeRunning: true)
        XCTAssertEqual(s.label, "Task 2 of 5: Find the refund page")
        XCTAssertEqual(s.actionTitle, "Next")
        XCTAssertEqual(s.start, 2)
        XCTAssertTrue(s.endsRunning)
        XCTAssertEqual(s.fraction, 0.2, accuracy: 0.001)
    }

    func testTheLastTaskFinishes() {
        let s = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(runningIndex: 4), takeRunning: true)
        XCTAssertEqual(s.actionTitle, "Finish")
        XCTAssertNil(s.start)
        XCTAssertTrue(s.endsRunning)
    }

    func testAfterMarkingFailedNextIsOffered() {
        // Nothing running, task 2 just ended: the strip offers Task 3.
        let s = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(runningIndex: nil, lastEndedIndex: 1), takeRunning: true)
        XCTAssertEqual(s.actionTitle, "Start Task 3")
        XCTAssertEqual(s.start, 2)
        XCTAssertTrue(s.label.hasPrefix("Next: Task 3 of 5"))
    }

    func testAllDone() {
        let s = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(runningIndex: nil, lastEndedIndex: 4), takeRunning: true)
        XCTAssertEqual(s.label, "All 5 tasks done")
        XCTAssertNotNil(s.actionReason)
        XCTAssertTrue(s.menuHasTasks)
    }

    func testNoTasks() {
        let s = LabTaskStripRules.strip(tasks: [], progress: LabTaskProgress(), takeRunning: true)
        XCTAssertEqual(s.label, "No tasks")
        XCTAssertEqual(s.actionReason, LabTaskStripRules.noTasksWords)
        XCTAssertFalse(s.menuHasTasks)
        XCTAssertEqual(LabTaskStripRules.menuReason(takeRunning: true, hasTasks: false), LabTaskStripRules.noTasksWords)
        XCTAssertEqual(LabTaskStripRules.menuReason(takeRunning: false, hasTasks: true), LabTaskStripRules.needsTakeWords)
        XCTAssertNil(LabTaskStripRules.menuReason(takeRunning: true, hasTasks: true))
    }

    func testJumpTitlesCheckTheRunningOne() {
        XCTAssertEqual(LabTaskStripRules.jumpTitle(index: 1, task: tasks[1], running: 1), "2. Find the refund page  \u{2713}")
        XCTAssertEqual(LabTaskStripRules.jumpTitle(index: 0, task: tasks[0], running: 1), "1. Sign in")
    }

    func testNextIndexAndOutcomes() {
        XCTAssertEqual(LabTaskProgress().nextIndex, 0)
        XCTAssertEqual(LabTaskProgress(runningIndex: 2).nextIndex, 3)
        XCTAssertEqual(LabTaskProgress(runningIndex: nil, lastEndedIndex: 0).nextIndex, 1)
        XCTAssertEqual(LabTaskOutcome.allCases.map(\.title), ["Done", "Failed", "Skipped"])
    }

    func testTaskEndEventCarriesTheOutcome() {
        let t = tasks[1]
        XCTAssertNil(LabEventRules.task(false, task: t, at: 5).payload.outcome)
        let failed = LabEventRules.task(false, task: t, at: 5, outcome: .failed)
        XCTAssertEqual(failed.kind, .taskEnd)
        XCTAssertEqual(failed.payload.outcome, "failed")
        // A start never carries one, and the line round-trips.
        XCTAssertNil(LabEventRules.task(true, task: t, at: 1, outcome: .failed).payload.outcome)
        let back = LabEventRules.parseLines(LabEventRules.jsonLine(failed)! + Data("\n".utf8))
        XCTAssertEqual(back.first?.payload.outcome, "failed")
        XCTAssertTrue(LabTimelineRules.describe(failed, deviceNames: [:]).contains("(Failed)"))
        XCTAssertFalse(LabTimelineRules.describe(LabEventRules.task(false, task: t, at: 5, outcome: .done), deviceNames: [:]).contains("("))
    }
}

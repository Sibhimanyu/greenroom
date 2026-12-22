//
//  LabTaskStripRules.swift
//
//  The task strip in the control room's toolbar (docs/specs/lab-ux.md, "Toolbar"): "Start Task 1", then "Task 2 of 5:
//  Find the refund page" with Next, and a menu that jumps to any task or ends the current one Failed or Skipped (logged
//  as `task.end` with an outcome). Which words and which step Next takes are decided here, from the task list and where
//  the take is in it. Pure: Foundation only; tested in Lab/Tests/LabTaskStripRulesTests.swift.
//
import Foundation

/// How a task ended: the `outcome` of its `task.end` event.
enum LabTaskOutcome: String, Codable, CaseIterable, Equatable {
    case done, failed, skipped

    var title: String {
        switch self {
        case .done: return "Done"
        case .failed: return "Failed"
        case .skipped: return "Skipped"
        }
    }
}

/// Where a take is in the task list: the one running (an index) and the last one that ended.
struct LabTaskProgress: Equatable {
    var runningIndex: Int?
    var lastEndedIndex: Int?

    /// The task Next would start: the one after the running (or last ended) one; the first before any.
    var nextIndex: Int { (runningIndex ?? lastEndedIndex).map { $0 + 1 } ?? 0 }
}

struct LabTaskStrip: Equatable {
    /// The strip's words: "Task 2 of 5: Find the refund page", "Next: Task 3 of 5 (Request a refund)" or "No tasks".
    var label: String
    /// The button: "Start Task 1", "Next", "Finish" or "Start Task 3".
    var actionTitle: String
    /// Why the button is dimmed, nil when it can be pressed (the same function answers both, DESIGN.md).
    var actionReason: String?
    /// What the button does: end the running task and start `start` (nil: only end it, or nothing).
    var start: Int?
    var endsRunning: Bool
    /// 0 to 1: how far through the list the take is (for the thin bar under the strip).
    var fraction: Double
    /// Whether the menu has anything to offer (jump, mark).
    var menuHasTasks: Bool
}

enum LabTaskStripRules {
    static let noTasksWords = "This session has no tasks. Add some when you set it up."
    static let needsTakeWords = "Press Record first: tasks are timed on the take clock."

    static func strip(tasks: [LabTask], progress: LabTaskProgress, takeRunning: Bool) -> LabTaskStrip {
        let n = tasks.count
        guard n > 0 else {
            return LabTaskStrip(label: "No tasks", actionTitle: "Start Task 1", actionReason: noTasksWords, start: nil,
                                endsRunning: false, fraction: 0, menuHasTasks: false)
        }
        if let i = progress.runningIndex, tasks.indices.contains(i) {
            let last = i == n - 1
            return LabTaskStrip(label: "Task \(i + 1) of \(n): \(tasks[i].title)",
                                actionTitle: last ? "Finish" : "Next",
                                actionReason: takeRunning ? nil : needsTakeWords,
                                start: last ? nil : i + 1, endsRunning: true,
                                fraction: Double(i) / Double(n), menuHasTasks: true)
        }
        let next = progress.nextIndex
        if next >= n {
            return LabTaskStrip(label: "All \(n) task\(n == 1 ? "" : "s") done", actionTitle: "Next",
                                actionReason: "Every task is done. Use the menu to start one again.", start: nil,
                                endsRunning: false, fraction: 1, menuHasTasks: true)
        }
        let started = progress.lastEndedIndex != nil
        return LabTaskStrip(label: started ? "Next: Task \(next + 1) of \(n), \(tasks[next].title)" : "\(n) task\(n == 1 ? "" : "s"), not started",
                            actionTitle: "Start Task \(next + 1)",
                            actionReason: takeRunning ? nil : needsTakeWords,
                            start: next, endsRunning: false,
                            fraction: Double(next) / Double(n), menuHasTasks: true)
    }

    /// Why a menu item (jump to a task, mark the current one) cannot run, nil when it can.
    static func menuReason(takeRunning: Bool, hasTasks: Bool) -> String? {
        if !hasTasks { return noTasksWords }
        return takeRunning ? nil : needsTakeWords
    }

    /// The tasks the menu offers to jump to, in order, with a check on the running one.
    static func jumpTitle(index: Int, task: LabTask, running: Int?) -> String {
        "\(index + 1). \(task.title)" + (index == running ? "  \u{2713}" : "")
    }
}

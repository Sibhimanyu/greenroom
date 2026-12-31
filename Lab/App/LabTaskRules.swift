//
//  LabTaskRules.swift
//
//  Tasks in recordings of real people (docs/specs/lab-web.md LW9): one ordered list of task names that stays for the
//  next tester, and for each recorded laptop its own times in the running take. Pure (Foundation only): the list, what
//  Start / Next / End / Undo / Stop do to one laptop's times, the take's `.tasks.json`, and what the strip says.
//  `Lab/Tests/LabTaskRulesTests.swift` drives all of it. The tester's laptop is never told anything about tasks.
//
import Foundation

struct LabTask: Codable, Equatable, Identifiable {
    var id: String
    var name: String
}

/// The list. One for every laptop.
struct LabTaskList: Codable, Equatable {
    /// The server keeps this many, and names this long (`lab-rules.js`, which counts UTF-16 units).
    static let maxTasks = 100
    static let maxName = 200

    var tasks: [LabTask] = []

    var isEmpty: Bool { tasks.isEmpty }
    var isFull: Bool { tasks.count >= Self.maxTasks }

    /// One line, no control characters, at most `maxName` long. nil: nothing is left.
    static func clean(_ raw: String) -> String? {
        let spaced = String(String.UnicodeScalarView(raw.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
        var out = spaced.trimmingCharacters(in: .whitespacesAndNewlines)
        while out.utf16.count > maxName { out.removeLast() }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }

    @discardableResult
    mutating func add(_ raw: String, id: String = UUID().uuidString) -> Bool {
        guard !isFull, let name = Self.clean(raw) else { return false }
        tasks.append(LabTask(id: id, name: name))
        return true
    }

    /// An empty name keeps the old one. Returns the name the task has now when it changed.
    @discardableResult
    mutating func rename(_ id: String, to raw: String) -> String? {
        guard let i = tasks.firstIndex(where: { $0.id == id }), let name = Self.clean(raw), tasks[i].name != name else { return nil }
        tasks[i].name = name
        return name
    }

    mutating func remove(_ id: String) { tasks.removeAll { $0.id == id } }

    /// Puts the task at position `to` (0 based) of the list as it will be.
    mutating func move(_ id: String, to: Int) {
        guard let from = tasks.firstIndex(where: { $0.id == id }) else { return }
        let task = tasks.remove(at: from)
        tasks.insert(task, at: min(max(0, to), tasks.count))
    }

    /// Where a row dragged `offset` points from its place ends up, in rows `height` high.
    static func dropIndex(from: Int, offset: Double, height: Double, count: Int) -> Int {
        guard height > 0, count > 0 else { return from }
        return min(max(0, from + Int((offset / height).rounded())), count - 1)
    }
}

/// One task's time on one laptop, in seconds from the take's zero (pauses already taken out, so a pause freezes it).
struct LabTaskTime: Codable, Equatable {
    var id: String
    var name: String
    /// Its number in the list when it began.
    var n: Int
    var from: Double
    /// nil while it runs, and in the file of a take that never closed.
    var to: Double? = nil
}

/// A finished stretch, as the upload and the player take it.
struct LabTaskSpan: Codable, Equatable {
    var name: String
    var n: Int
    var from: Double
    var to: Double
}

/// One laptop's tasks in one take: `Take N.<Device>.tasks.json`.
struct LabTaskRun: Codable, Equatable {
    var v = 1
    var tasks: [LabTaskTime] = []

    var running: LabTaskTime? { tasks.last.flatMap { $0.to == nil ? $0 : nil } }
    var isEmpty: Bool { tasks.isEmpty }
    func has(_ id: String) -> Bool { tasks.contains { $0.id == id } }

    /// The first task of the list that has no time here yet, with its number.
    func upcoming(in list: LabTaskList) -> (task: LabTask, n: Int)? {
        list.tasks.enumerated().first { !has($0.element.id) }.map { (task: $0.element, n: $0.offset + 1) }
    }

    /// Ends the running task. Never before it began.
    mutating func end(at seconds: Double) {
        guard let i = tasks.indices.last, tasks[i].to == nil else { return }
        tasks[i].to = max(tasks[i].from, Self.rounded(seconds))
    }

    /// Ends the running task and begins the next of the list, when there is one.
    mutating func advance(in list: LabTaskList, at seconds: Double) {
        let next = upcoming(in: list)
        end(at: seconds)
        guard let next else { return }
        let from = max(Self.rounded(seconds), tasks.last?.to ?? 0)
        tasks.append(LabTaskTime(id: next.task.id, name: next.task.name, n: next.n, from: from))
    }

    mutating func rename(_ id: String, to name: String) {
        for i in tasks.indices where tasks[i].id == id { tasks[i].name = name }
    }

    mutating func remove(_ id: String) { tasks.removeAll { $0.id == id } }

    /// In order, none overlapping, none empty. A task still open (the app never got to Stop) ends where the take does.
    func spans(takeEnd: Double) -> [LabTaskSpan] {
        var after = 0.0
        return tasks.compactMap { t in
            let from = max(after, t.from), to = min(t.to ?? takeEnd, takeEnd > 0 ? takeEnd : .infinity)
            guard to > from else { return nil }
            after = to
            return LabTaskSpan(name: t.name, n: t.n, from: from, to: to)
        }
    }

    static func rounded(_ seconds: Double) -> Double { (max(0, seconds) * 1000).rounded() / 1000 }

    // MARK: The file

    /// Written whole after every press, so a crash loses nothing. An empty run leaves no file.
    func save(to url: URL, fileManager fm: FileManager = .default) {
        guard !isEmpty else { try? fm.removeItem(at: url); return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(from url: URL) -> LabTaskRun? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LabTaskRun.self, from: $0) }
    }
}

/// One laptop's run with what was just pressed, so it can be taken back for a few seconds. `now` is any steady clock.
struct LabTaskTracker: Equatable {
    static let undoSeconds = 5.0
    /// A second press this soon is a double click or a key repeat, not the next task.
    static let pressGap = 0.4

    enum Press {
        /// The main button: start, next, or end the last.
        case main
        /// The quiet End task: time between tasks is allowed.
        case end
    }

    struct Undo: Equatable {
        var before: LabTaskRun
        var words: String
        /// The words for a narrow window.
        var short: String
        var until: Double
    }

    private(set) var run = LabTaskRun()
    private(set) var undo: Undo?
    private var pressed = -Double.infinity

    /// True when something changed. `seconds` is the time in the take.
    @discardableResult
    mutating func press(_ press: Press, list: LabTaskList, at seconds: Double, now: Double) -> Bool {
        guard now - pressed >= Self.pressGap else { return false }
        let before = run
        switch press {
        case .main: run.advance(in: list, at: seconds)
        case .end: run.end(at: seconds)
        }
        guard run != before else { return false }
        pressed = now
        let words: String, short: String
        if let was = before.running {
            let lasted = LabTaskStrip.clock((run.tasks.first { $0.id == was.id }?.to ?? seconds) - was.from)
            words = "Task \(was.n) ended after \(lasted)"
            short = "Task \(was.n) ended"
        } else {
            words = "Task \(run.running?.n ?? 0) started"
            short = words
        }
        undo = Undo(before: before, words: words, short: short, until: now + Self.undoSeconds)
        return true
    }

    func canUndo(now: Double) -> Bool { undo.map { now < $0.until } ?? false }

    @discardableResult
    mutating func takeBack(now: Double) -> Bool {
        guard canUndo(now: now), let undo else { return false }
        run = undo.before
        self.undo = nil
        pressed = -.infinity
        return true
    }

    /// Drops the offer once its time is up. True when it did.
    @discardableResult
    mutating func expire(now: Double) -> Bool {
        guard undo != nil, !canUndo(now: now) else { return false }
        undo = nil
        return true
    }

    /// Stop: the running task ends.
    mutating func stop(at seconds: Double) {
        run.end(at: seconds)
        undo = nil
    }

    mutating func rename(_ id: String, to name: String) {
        run.rename(id, to: name)
        undo?.before.rename(id, to: name)
    }

    mutating func remove(_ id: String) {
        let had = run.has(id) || (undo?.before.has(id) ?? false)
        run.remove(id)
        // What could be taken back no longer matches.
        if had { undo = nil }
    }
}

/// What the strip says for one laptop.
struct LabTaskStrip: Equatable {
    enum Bar: Equatable { case waiting, now, done }

    var bars: [Bar]
    /// "First task", "Task 2 of 3", "Next task", "All 3 tasks done".
    var label: String
    var name: String?
    /// The running task's time.
    var time: String?
    /// The one after the running one.
    var then: String?
    /// The main button, nil when nothing is left to do.
    var main: String?
    /// The quiet End task beside Next task.
    var quietEnd = false
    var undo: String?
    var shortUndo: String?

    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// nil with no tasks: nothing is drawn.
    static func make(list: LabTaskList, tracker: LabTaskTracker, at seconds: Double, now: Double) -> LabTaskStrip? {
        guard !list.isEmpty else { return nil }
        let run = tracker.run
        let running = run.running
        let next = run.upcoming(in: list)
        let bars: [Bar] = list.tasks.map { task in task.id == running?.id ? .now : run.has(task.id) ? .done : .waiting }
        var strip = LabTaskStrip(bars: bars, label: "")
        if let running {
            strip.label = "Task \(running.n) of \(max(running.n, list.tasks.count))"
            strip.name = running.name
            strip.time = clock(seconds - running.from)
            strip.then = next?.task.name
            strip.main = next == nil ? "End task" : "Next task"
            strip.quietEnd = next != nil
        } else if let next {
            strip.label = run.isEmpty ? "First task" : "Next task"
            strip.name = next.task.name
            strip.main = "Start task \(next.n)"
        } else {
            strip.label = list.tasks.count == 1 ? "The task is done" : "All \(list.tasks.count) tasks done"
        }
        if tracker.canUndo(now: now) {
            strip.undo = tracker.undo?.words
            strip.shortUndo = tracker.undo?.short
            strip.then = nil
        }
        return strip
    }
}

/// The list on disk (`tasks.json`), kept for the next tester.
struct LabTaskListStore {
    var directory: URL
    var url: URL { directory.appendingPathComponent("tasks.json") }

    func load() -> LabTaskList {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LabTaskList.self, from: $0) } ?? LabTaskList()
    }

    func save(_ list: LabTaskList) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

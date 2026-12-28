//
//  LabWebLog.swift
//
//  What a website test and the app in front leave in a take (docs/specs/lab.md R52): `Take N.<Device>.web.json` and
//  `.activity.json`, appended live to `.jsonl` and finished at stop or by `LabCrashRecovery`, as the pointer log is.
//
//  `LabWebLog` takes events from any queue and does all its work on its own, so thousands a minute never hold the main
//  thread or the recorder. It also keeps what is true now on each machine (the open pages with their last view and layout,
//  the app in front), take or no take, so a take does not begin blind and a pause does not leave it blind.
//
import Foundation

// MARK: The files

enum LabWebStore {
    static let header = "url"

    static func line<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(value) else { return nil }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// The live file's first line: the link the observer gave.
    static func headerLine(url: String) -> Data { line([header: url]) ?? Data() }

    /// Appends whole lines. A write that fails part way (a full disk) is cut back off, so the same lines can be tried again.
    static func append(_ lines: Data, to url: URL) -> Bool {
        guard !lines.isEmpty else { return true }
        if !FileManager.default.fileExists(atPath: url.path) { return (try? lines.write(to: url, options: .atomic)) != nil }
        guard let handle = try? FileHandle(forUpdating: url) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return false }
        do {
            // A torn line left by a crash or a failed write must not swallow the next one.
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                if try handle.read(upToCount: 1) != Data([0x0A]) { try handle.write(contentsOf: Data([0x0A])) }
            }
            try handle.write(contentsOf: lines)
            return true
        } catch {
            try? handle.truncate(atOffset: end)
            return false
        }
    }

    /// The lines that read, as dictionaries, in the order written. The last one of a crash is skipped.
    private static func objects(_ data: Data) -> [(line: Data, object: [String: Any])] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { raw in
            let line = Data(raw)
            return ((try? JSONSerialization.jsonObject(with: line)) as? [String: Any]).map { (line, $0) }
        }
    }

    /// Writes the final file from the live one plus `unwritten` (lines that never reached the disk) and removes the live
    /// one, only once the final is safely there. False: the final could not be written; the live file is kept.
    @discardableResult
    static func finish(device: String, for take: URL, activity: Bool, unwritten: Data = Data()) -> Bool {
        let live = url(device: device, for: take, activity: activity, live: true)
        var data = (try? Data(contentsOf: live)) ?? Data()
        if !unwritten.isEmpty { data.append(0x0A); data.append(unwritten) }
        var link: String?, any = false, events = Data()
        for raw in data.split(separator: UInt8(ascii: "\n")) {
            autoreleasepool {
                guard let o = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return }
                any = true
                if o["kind"] == nil { link = link ?? o[header] as? String }
                guard o["kind"] is String, o["t"] is NSNumber else { return }
                if !events.isEmpty { events.append(0x2C) }
                events.append(raw)
            }
        }
        guard any else { try? FileManager.default.removeItem(at: live); return true }
        var out = Data("{".utf8)
        if !activity {
            guard let quoted = try? JSONSerialization.data(withJSONObject: [header: link ?? ""], options: [.withoutEscapingSlashes])
            else { return false }
            out.append(quoted.dropFirst().dropLast())
            out.append(contentsOf: ",".utf8)
        }
        out.append(contentsOf: "\"events\":[".utf8)
        out.append(events)
        let version = activity ? LabActivityFile.currentVersion : LabWebFile.currentVersion
        out.append(contentsOf: "],\"version\":\(version)}".utf8)
        guard (try? out.write(to: url(device: device, for: take, activity: activity), options: .atomic)) != nil else { return false }
        try? FileManager.default.removeItem(at: live)
        return true
    }

    static func url(device: String, for take: URL, activity: Bool, live: Bool = false) -> URL {
        activity ? LabTakeFiles.activityURL(device: device, for: take, live: live) : LabTakeFiles.webURL(device: device, for: take, live: live)
    }

    // MARK: Loading (the final file, else the live one of a take that never finished)

    private static func read(device: String, for take: URL, activity: Bool) -> (url: String, events: [[String: Any]])? {
        if let data = try? Data(contentsOf: url(device: device, for: take, activity: activity)),
           let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let events = o["events"] as? [Any] {
            return (o[header] as? String ?? "", events.compactMap { $0 as? [String: Any] })
        }
        guard let data = try? Data(contentsOf: url(device: device, for: take, activity: activity, live: true)) else { return nil }
        let lines = objects(data).map(\.object)
        guard !lines.isEmpty else { return nil }
        return (lines.first { $0["kind"] == nil }?[header] as? String ?? "", lines.filter { $0["kind"] != nil })
    }

    /// Events in time order. `asWritten` keeps the order they arrived in, for the data check.
    static func load(device: String, for take: URL, asWritten: Bool = false) -> LabWebFile? {
        guard let file = read(device: device, for: take, activity: false) else { return nil }
        let events = file.events.compactMap(LabWebDecode.web)
        return LabWebFile(url: file.url, events: asWritten ? events : inOrder(events, by: \.t))
    }

    static func loadActivity(device: String, for take: URL, asWritten: Bool = false) -> LabActivityFile? {
        guard let file = read(device: device, for: take, activity: true) else { return nil }
        let events = file.events.compactMap(LabWebDecode.activity)
        return LabActivityFile(events: asWritten ? events : inOrder(events, by: \.t))
    }

    /// Stable: two events of one millisecond keep the order they came in.
    static func inOrder<T>(_ events: [T], by time: (T) -> Int) -> [T] {
        events.enumerated().sorted { (time($0.element), $0.offset) < (time($1.element), $1.offset) }.map(\.element)
    }
}

// MARK: The running log

final class LabWebLog: @unchecked Sendable {
    /// Lines are appended when this much waits, and at least every `flushEvery`.
    static let flushBytes = 256 * 1024
    static let flushEvery = 1.0
    /// What a disk that stays full may hold back in memory, per file; past it the oldest lines go.
    static let heldBytes = 64 * 1024 * 1024
    private static let openVisits = 16

    private let queue = DispatchQueue(label: "greenroom.lab.web", qos: .utility)

    private struct Visit {
        var start: LabWebEvent
        var view: LabWebEvent?
        /// The last view of each inner scrolling box, and the last layout of each frame.
        var boxes: [String: LabWebEvent] = [:]
        var layouts: [String: LabWebEvent] = [:]
        var touched = 0
        /// Changed while the take was paused: written again when it goes on.
        var startMissed = false, viewMissed = false, layoutMissed = false
    }

    private struct Machine {
        var testID: String?
        var url = ""
        /// Closed: its last events are still logged, but it is not carried into a take.
        var ended = false
        /// Visit and tab ids start again in a new Chrome: later tests on one machine are told apart by this.
        var opens = 0
        /// The test before this one, whose pages may still be saying that they end.
        var previous: (testID: String, opens: Int)?
        var visits: [String: Visit] = [:]
        /// Visits that ended during a pause.
        var endedMissed: [LabWebEvent] = []
        var app: LabActivityEvent?
        var idle: LabActivityEvent?
        var appMissed = false, idleMissed = false
        /// A click's agent time to its take time, for the answer that names it.
        var clicks: [Int: Int] = [:]
    }

    private struct Key: Hashable {
        var device: String
        var activity: Bool
    }

    private struct Take {
        var url: URL
        var clock: LabTakeClock
        var folders: [String: String]
        var pending: [Key: Data] = [:]
        var files = Set<Key>()
        var failed = Set<Key>()
        var written = Set<String>()     // "device visit" of each visit whose start is in the log
        /// Stop was pressed: what happens after it is not the take's.
        var stopHost = Double.infinity
    }

    private var machines: [String: Machine] = [:]
    private var take: Take?
    private var timer: DispatchSourceTimer?
    private var touches = 0

    // MARK: Tests and sessions

    func testStarted(device: String, testID: String, url: String) {
        queue.async { [self] in
            var m = machines[device] ?? Machine()
            m.previous = m.testID.map { ($0, m.opens) }
            m.testID = testID; m.url = url; m.opens += 1; m.ended = false
            m.visits = [:]; m.endedMissed = []; m.clicks = [:]
            machines[device] = m
            open(Key(device: device, activity: false))
        }
    }

    func testEnded(device: String) {
        queue.async { [self] in
            machines[device]?.ended = true
            machines[device]?.visits = [:]
            machines[device]?.endedMissed = []
        }
    }

    /// A new session: the agent says which app is in front once more.
    func sessionBegan(device: String) {
        queue.async { [self] in
            machines[device]?.app = nil; machines[device]?.idle = nil
            machines[device]?.appMissed = false; machines[device]?.idleMissed = false
        }
    }

    // MARK: Events (any queue)

    func event(testID: String, _ event: LabWebEvent, host: Double, answeredHost: Double?, device: String) {
        queue.async { [self] in
            guard var m = machines[device] else { return }
            let current = m.testID == testID
            guard let opens = current ? m.opens : (m.previous?.testID == testID ? m.previous?.opens : nil) else { return }
            var e = event
            if opens > 1 {
                let prefix = "o\(opens)-"
                if !e.visit.isEmpty { e.visit = prefix + e.visit }
                e.tab = e.tab.map { prefix + $0 }
                e.from = e.from.map { prefix + $0 }
            }
            let agentTime = event.t, answered = event.of
            e.t = 0; e.of = nil
            if current, !m.ended { note(e, in: &m) }
            defer { machines[device] = m }
            guard let take, take.folders[device] != nil, host <= take.stopHost else { return }
            let seconds = take.clock.seconds(at: host)
            if let seconds {
                e.t = Self.ms(seconds)
            } else {
                // Before the take, or in a pause. What is state is still wanted: at the start, or when the pause ends.
                guard ["visit.start", "visit.end", "view", "layout"].contains(e.kind) else { return }
                if take.clock.isPaused { if current, !m.ended { miss(e, in: &m) }; return }
                e.t = take.clock.ms(at: host)
            }
            if let answered {
                // An answer to a click the log does not have answers nothing.
                if let t = m.clicks[answered] { e.of = t }
                else if let of = answeredHost.flatMap({ take.clock.seconds(at: $0) }) { e.of = Self.ms(of) }
                else { return }
            }
            if e.kind == "click" { m.clicks[agentTime] = e.t }
            if e.kind == "visit.start" { self.take?.written.insert("\(device) \(e.visit)") }
            add(LabWebStore.line(e), to: Key(device: device, activity: false))
        }
    }

    func activity(_ event: LabActivityEvent, host: Double, device: String) {
        queue.async { [self] in
            var m = machines[device] ?? Machine()
            var e = event
            e.t = 0
            if e.kind == "app" { m.app = e }
            if e.kind == "idle" { m.idle = e }
            defer { machines[device] = m }
            guard let take, take.folders[device] != nil, host <= take.stopHost else { return }
            if let seconds = take.clock.seconds(at: host) {
                e.t = Self.ms(seconds)
            } else {
                guard e.kind == "app" || e.kind == "idle" else { return }
                if take.clock.isPaused {
                    if e.kind == "app" { m.appMissed = true } else { m.idleMissed = true }
                    return
                }
                e.t = take.clock.ms(at: host)
            }
            add(LabWebStore.line(e), to: Key(device: device, activity: true))
        }
    }

    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }

    // MARK: What is true now

    private func note(_ e: LabWebEvent, in m: inout Machine) {
        touches += 1
        switch e.kind {
        case "visit.start":
            m.visits[e.visit] = Visit(start: e, touched: touches)
            if m.visits.count > Self.openVisits, let oldest = m.visits.min(by: { $0.value.touched < $1.value.touched }) {
                m.visits[oldest.key] = nil
            }
        case "visit.end": m.visits[e.visit] = nil
        case "view":
            if let box = e.box { m.visits[e.visit]?.boxes[box.key] = e } else { m.visits[e.visit]?.view = e }
            if e.on != false { m.visits[e.visit]?.touched = touches }
        case "layout": m.visits[e.visit]?.layouts[e.els?.first?.el.frame ?? ""] = e
        case "click": m.visits[e.visit]?.touched = touches
        default: break
        }
    }

    private func miss(_ e: LabWebEvent, in m: inout Machine) {
        switch e.kind {
        case "visit.start": m.visits[e.visit]?.startMissed = true
        case "visit.end": m.endedMissed.append(e)
        case "view": m.visits[e.visit]?.viewMissed = true
        case "layout": m.visits[e.visit]?.layoutMissed = true
        default: break
        }
    }

    /// The open pages (the one in front last), their view and layout, and the app in front, written at `ms`. With `all`
    /// false only what changed unseen.
    private func writeState(device: String, at ms: Int, all: Bool) {
        guard take?.folders[device] != nil, var m = machines[device] else { return }
        func write(_ event: LabWebEvent) {
            var e = event
            e.t = ms
            add(LabWebStore.line(e), to: Key(device: device, activity: false))
        }
        for var end in m.endedMissed where take?.written.contains("\(device) \(end.visit)") == true {
            end.t = ms; write(end)
        }
        m.endedMissed = []
        for (id, visit) in m.visits.sorted(by: { $0.value.touched < $1.value.touched }) {
            if all || visit.startMissed { write(visit.start); take?.written.insert("\(device) \(id)") }
            if all || visit.viewMissed || visit.startMissed {
                if let view = visit.view { write(view) }
                for key in visit.boxes.keys.sorted() { write(visit.boxes[key]!) }
            }
            if all || visit.layoutMissed || visit.startMissed {
                for key in visit.layouts.keys.sorted() { write(visit.layouts[key]!) }
            }
            m.visits[id]?.startMissed = false; m.visits[id]?.viewMissed = false; m.visits[id]?.layoutMissed = false
        }
        for (missed, event) in [(m.appMissed, m.app), (m.idleMissed, m.idle)] where all || missed {
            // Not idle is the usual state: said at the start only when the tester is away.
            guard var e = event, !(all && e.kind == "idle" && e.on != true) else { continue }
            e.t = ms
            add(LabWebStore.line(e), to: Key(device: device, activity: true))
        }
        m.appMissed = false; m.idleMissed = false
        machines[device] = m
    }

    // MARK: The take

    /// `folders`: the recorded machines, id to the name in file names.
    func begin(take url: URL, clock: LabTakeClock, folders: [String: String]) {
        queue.sync {
            take = Take(url: url, clock: clock, folders: folders)
            for (device, m) in machines where folders[device] != nil {
                machines[device]?.clicks = [:]
                if m.testID != nil, !m.ended { open(Key(device: device, activity: false)) }
                writeState(device: device, at: 0, all: true)
            }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + Self.flushEvery, repeating: Self.flushEvery)
            t.setEventHandler { [weak self] in self?.flushAll() }
            timer = t
            t.resume()
        }
    }

    /// After a pause: what changed during it.
    func resumed() {
        queue.async { [self] in
            guard let take else { return }
            let ms = take.clock.ms(at: LabTakeClock.hostNow())
            for device in take.folders.keys { writeState(device: device, at: ms, all: false) }
        }
    }

    /// Stop was pressed at `host`. Events still on their way from before it are taken until `finish`.
    func stop(at host: Double) {
        queue.async { [self] in take?.stopHost = host }
    }

    /// Writes the final files. Events that reached this Mac before this call, and happened while the take ran, are in them.
    /// Returns a sentence for each file that could not be finished.
    func finish() async -> [String] {
        await withCheckedContinuation { c in
            queue.async { [self] in
                timer?.cancel(); timer = nil
                flushAll()
                var problems: [String] = []
                if let take {
                    for key in take.files.sorted(by: { ($0.device, $0.activity ? 1 : 0) < ($1.device, $1.activity ? 1 : 0) }) {
                        let folder = take.folders[key.device] ?? key.device
                        let held = take.pending[key] ?? Data()
                        if !LabWebStore.finish(device: folder, for: take.url, activity: key.activity, unwritten: held) {
                            problems.append("\(folder): the \(key.activity ? "app activity" : "website") log could not be finished; what was written is kept.")
                        }
                    }
                }
                take = nil
                c.resume(returning: problems)
            }
        }
    }

    /// For tests: everything handed in so far has been dealt with and appended.
    func flush() { queue.sync { flushAll() } }

    // MARK: Writing (on `queue`)

    /// The web log of a machine under test exists from the start, with its link, even if nothing more arrives.
    private func open(_ key: Key) {
        guard let take, take.folders[key.device] != nil, !key.activity, !take.files.contains(key),
              let url = machines[key.device]?.url else { return }
        self.take?.files.insert(key)
        self.take?.pending[key] = LabWebStore.headerLine(url: url)
    }

    private func add(_ line: Data?, to key: Key) {
        guard let line, take != nil else { return }
        if !key.activity { open(key) }
        take?.files.insert(key)
        take?.pending[key, default: Data()].append(line)
        if (take?.pending[key]?.count ?? 0) >= Self.flushBytes, take?.failed.contains(key) != true { flush(key) }
    }

    private func flushAll() {
        for key in take?.pending.keys.map({ $0 }) ?? [] { flush(key) }
    }

    private func flush(_ key: Key) {
        guard let take, let lines = take.pending[key], !lines.isEmpty, let folder = take.folders[key.device] else { return }
        if LabWebStore.append(lines, to: LabWebStore.url(device: folder, for: take.url, activity: key.activity, live: true)) {
            self.take?.pending[key] = nil
            self.take?.failed.remove(key)
            return
        }
        // Kept for the next try.
        if self.take?.failed.insert(key).inserted == true { LabLog.log("web log: \(folder) could not be written, holding it") }
        if lines.count > Self.heldBytes, let cut = lines.dropFirst(lines.count - Self.heldBytes).firstIndex(of: 0x0A) {
            self.take?.pending[key] = Data(lines[(cut + 1)...])
        }
    }
}

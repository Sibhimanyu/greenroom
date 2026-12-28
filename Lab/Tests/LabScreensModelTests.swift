import Combine
import XCTest

/// Finding a tester's screens in the background (docs/specs/lab.md R51).
@MainActor
final class LabScreensModelTests: XCTestCase {
    private static let found = LabScreenFile(screens: [LabScreen(id: 1, stillMs: 0)], visits: [LabScreenVisit(screen: 1, startMs: 0, endMs: 1000)])

    /// Holds each analysis until the test lets it go.
    private actor Engine {
        private(set) var started: [URL] = []
        private var held: [CheckedContinuation<LabScreenFile, Error>] = []
        private var report: (@Sendable (Double) -> Void)?

        func analyze(_ url: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> LabScreenFile {
            started.append(url)
            report = progress
            return try await withCheckedThrowingContinuation { held.append($0) }
        }
        func progress(_ f: Double) { report?(f) }
        func finish(_ result: Result<LabScreenFile, Error>) { held.removeFirst().resume(with: result) }
        var count: Int { started.count }
    }

    private let take = URL(fileURLWithPath: "/tmp/lab-screens/Take 1.mp4")
    private let movie = URL(fileURLWithPath: "/tmp/lab-screens/screen.mp4")
    private var saved: [String] = []

    private func model(_ engine: Engine, gate: LabScreenGate? = nil, stored: LabScreenFile? = nil) -> LabScreensModel {
        LabScreensModel(analyze: { url, _, progress in try await engine.analyze(url, progress) },
                        load: { _, _ in stored },
                        save: { [weak self] _, device, _ in self?.saved.append(device); return true },
                        still: { _, _ in nil }, gate: gate ?? LabScreenGate())
    }

    private func settle(_ done: () async -> Bool) async throws {
        let end = Date().addingTimeInterval(30)
        while !(await done()), Date() < end { try await Task.sleep(nanoseconds: 5_000_000) }
        let ok = await done()
        XCTAssertTrue(ok)
    }

    func testASavedFileIsUsedAsItIs() async {
        let engine = Engine()
        let m = model(engine, stored: Self.found)
        var changes = 0
        m.changed = { changes += 1 }
        m.open(take: take, device: "a", screen: movie, pointer: nil)
        XCTAssertEqual(m.state, .ready(Self.found))
        XCTAssertEqual(m.file, Self.found)
        XCTAssertEqual(changes, 1)
        let runs = await engine.count
        XCTAssertEqual(runs, 0)
    }

    func testFoundThenSavedAndShown() async throws {
        let engine = Engine()
        let m = model(engine)
        m.open(take: take, device: "a", screen: movie, pointer: nil)
        XCTAssertEqual(m.state, .finding(0))
        try await settle { await engine.count == 1 }
        await engine.progress(0.404)
        try await settle { m.state == .finding(0.4) }
        m.open(take: take, device: "a", screen: movie, pointer: nil)   // the picture was built again
        await engine.finish(.success(Self.found))
        try await settle { m.state == .ready(Self.found) }
        XCTAssertEqual(saved, ["a"])
        let runs = await engine.count
        XCTAssertEqual(runs, 1)
    }

    func testAFailureCanBeTriedAgain() async throws {
        let engine = Engine()
        let m = model(engine)
        m.open(take: take, device: "a", screen: movie, pointer: nil)
        try await settle { await engine.count == 1 }
        await engine.finish(.failure(CocoaError(.fileReadCorruptFile)))
        try await settle { m.state == .failed(LabScreensModel.failedWords) }
        XCTAssertNil(m.file)
        m.retry()
        try await settle { await engine.count == 2 }
        await engine.finish(.success(Self.found))
        try await settle { m.state == .ready(Self.found) }
    }

    func testNeverWhileARecordingRuns() async throws {
        let engine = Engine()
        let m = model(engine)
        let recording = CurrentValueSubject<Bool, Never>(true)
        m.follow(recording: recording)
        m.open(take: take, device: "a", screen: movie, pointer: nil)
        XCTAssertEqual(m.state, .waiting)
        recording.send(false)
        try await settle { await engine.count == 1 }
        recording.send(true)   // one starts while it is being looked at
        XCTAssertEqual(m.state, .waiting)
        await engine.finish(.success(Self.found))   // the stopped run ends
        recording.send(false)
        try await settle { await engine.count == 2 }
        XCTAssertEqual(saved, [], "a stopped run saves nothing")
        await engine.finish(.success(Self.found))
        try await settle { m.state == .ready(Self.found) }
    }

    func testOneAtATimeAndTheTesterLeftIsDropped() async throws {
        let engine = Engine(), gate = LabScreenGate()
        let m = model(engine, gate: gate), other = model(engine, gate: gate)
        m.open(take: take, device: "a", screen: movie, pointer: nil)
        try await settle { await engine.count == 1 }
        other.open(take: take, device: "b", screen: URL(fileURLWithPath: "/tmp/lab-screens/b.mp4"), pointer: nil)
        try await Task.sleep(nanoseconds: 100_000_000)
        var runs = await engine.count
        XCTAssertEqual(runs, 1, "the second waits")
        m.close()
        XCTAssertEqual(m.state, .none)
        await engine.finish(.success(Self.found))
        try await settle { await engine.count == 2 }
        await engine.finish(.success(Self.found))
        try await settle { other.state == .ready(Self.found) }
        XCTAssertEqual(m.state, .none)
        XCTAssertEqual(saved, ["b"])
        runs = await engine.count
        XCTAssertEqual(runs, 2)
    }

    func testNothingWithoutAScreenRecording() async {
        let engine = Engine()
        let m = model(engine)
        m.open(take: take, device: "a", screen: nil, pointer: nil)
        XCTAssertEqual(m.state, .none)
    }

    func testThePlayerNarrowsTheMapToTheScreenUnderThePlayhead() {
        let devices = [LabSessionDevice(id: "d1", name: "Lab-01")]
        let summary = LabSessionSummary(folderName: "s", title: "S", createdAt: Date(timeIntervalSince1970: 0), deviceCount: 1)
        let p = LabPlayerModel(preview: summary, takeName: "Take 1", devices: devices, labels: ["Ana"], events: [], notes: [], totalMs: 10_000, currentMs: 6000)
        let clicks = [1000, 2000, 6000].map { LabPointerClick(t: $0, x: 0.5, y: 0.5, button: "left") }
        p.applyPreview(heat: LabHeatmapData(pointer: LabPointerTrack(clicks: clicks), gaze: nil, screenFile: nil, aspect: 1.6, totalMs: 10_000),
                       mode: .whole, still: nil, testerClicks: clicks.map(\.t))
        XCTAssertNil(p.screenFile)
        XCTAssertEqual(p.heatPoints(.clicks).count, 3, "with no screens, the map of the whole take")
        XCTAssertEqual(p.heatBadge, "3 clicks in the whole take")
        p.screens.preview(.ready(LabScreenFile(screens: [LabScreen(id: 1, stillMs: 0), LabScreen(id: 2, stillMs: 5000)],
                                               visits: [LabScreenVisit(screen: 1, startMs: 0, endMs: 5000), LabScreenVisit(screen: 2, startMs: 5000, endMs: 10_000)])))
        XCTAssertEqual(p.heatPoints(.clicks).count, 1)
        XCTAssertEqual(p.heatBadge, "1 click on this screen in the whole take")
        p.heatScope = .all
        XCTAssertEqual(p.heatPoints(.clicks).count, 3)
        p.heatScope = .thisScreen
        p.showScreen(p.screenCards[0])
        XCTAssertEqual(p.heatPoints(.clicks).count, 2)
    }
}

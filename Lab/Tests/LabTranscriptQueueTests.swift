import XCTest

@MainActor
final class LabTranscriptQueueTests: XCTestCase {
    /// Holds each run until the test lets it go, and ignores cancellation, as a run past its last check does.
    private final class Gate {
        var held: [CheckedContinuation<LabTranscriptQueue.Outcome?, Never>] = []
        func wait() async -> LabTranscriptQueue.Outcome? { await withCheckedContinuation { held.append($0) } }
    }

    private func settle(until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(30)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done())
    }

    func testACancelledRunCannotOverwriteTheJobQueuedAgain() async throws {
        let gate = Gate()
        let queue = LabTranscriptQueue { _, _ in await gate.wait() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-queue-\(UUID().uuidString)")
        let a = dir.appendingPathComponent("Take 1"), b = dir.appendingPathComponent("Take 2")
        let tracks = [LabTranscriptTrack(speaker: "Tester 1", file: dir.appendingPathComponent("voice.m4a"))]

        queue.enqueue(take: a, tracks: tracks)
        try await settle { gate.held.count == 1 }
        queue.enqueue(take: b, tracks: tracks)
        queue.cancel(take: a)
        queue.enqueue(take: a, tracks: tracks)
        gate.held[0].resume(returning: .failed(.needsModel))
        try await settle { gate.held.count == 2 }

        XCTAssertEqual(queue.state(for: b), .running(0))
        XCTAssertEqual(queue.state(for: a), .waiting, "the old run has no say")
        gate.held[1].resume(returning: nil)
        try await settle { gate.held.count == 3 }
        queue.cancel(take: a)
        gate.held[2].resume(returning: .written(LabTranscript(language: "en-US", segments: [], missed: [])))
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(queue.transcript(for: a), "a cancelled run writes nothing")
        XCTAssertEqual(queue.state(for: a), .idle)
    }
}

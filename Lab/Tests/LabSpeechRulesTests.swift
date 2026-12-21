import XCTest

final class LabSpeechRulesTests: XCTestCase {
    private func tone(seconds: Double, amplitude: Float, rate: Double = 48_000) -> [Float] {
        (0..<Int(seconds * rate)).map { amplitude * sin(Float($0) * 0.13) }
    }

    func testSilenceHasNoSpans() {
        XCTAssertTrue(LabSpeechRules.spans(samples: [Float](repeating: 0, count: 48_000)).isEmpty)
        XCTAssertTrue(LabSpeechRules.spans(samples: []).isEmpty)
    }

    func testALoudStretchAmongQuietOneIsFound() {
        let samples = tone(seconds: 1, amplitude: 0.0005) + tone(seconds: 1, amplitude: 0.3) + tone(seconds: 1, amplitude: 0.0005)
        let spans = LabSpeechRules.spans(samples: samples)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(Double(spans[0].lowerBound), 1000, accuracy: 100)
        XCTAssertEqual(Double(spans[0].upperBound), 2000, accuracy: 100)
    }

    func testEventsAndReplacing() {
        let old = LabSpeechRules.events(device: "d1", spans: [0...500])
        let other = LabSpeechRules.events(device: "d2", spans: [0...500])
        let note = LabEventRules.note(id: "n", at: 3)
        let new = LabSpeechRules.events(device: "d1", spans: [100...900, 1500...2000])
        let merged = LabSpeechRules.replacing(old + other + [note], device: "d1", with: new)
        XCTAssertEqual(merged.filter { $0.device == "d1" }.count, 2)
        XCTAssertEqual(merged.filter { $0.device == "d2" }.count, 1)
        XCTAssertTrue(merged.contains { $0.id == note.id })
    }

    func testRecoveryRules() {
        XCTAssertTrue(LabRecoveryRules.steps(LabRecoveryFacts()).isEmpty)
        XCTAssertTrue(LabRecoveryRules.steps(LabRecoveryFacts(hasMarker: true, markerOwnerRuns: true, eventsLines: true)).isEmpty,
                      "a take another running copy owns is left alone")
        let f = LabRecoveryFacts(hasMarker: true, eventsLines: true, deviceLayersToRebuild: ["Pixel", "Mac"], voiceFiles: true)
        XCTAssertEqual(LabRecoveryRules.steps(f), [.finishEvents, .rebuildLayers(device: "Pixel"), .rebuildLayers(device: "Mac"), .rebuildVoices])
        var done = f; done.voicesList = true; done.eventsLines = false; done.deviceLayersToRebuild = []
        XCTAssertEqual(LabRecoveryRules.steps(done), [], "marker alone with nothing to fix has no steps")
        XCTAssertTrue(LabRecoveryRules.needsRecovery(LabRecoveryFacts(deviceLayersToRebuild: ["x"])))
    }
}

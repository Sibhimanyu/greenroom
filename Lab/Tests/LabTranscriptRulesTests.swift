import XCTest

final class LabTranscriptRulesTests: XCTestCase {
    typealias R = LabTranscriptRules

    private func word(_ text: String, _ at: Int, _ length: Int = 300) -> ScreenroomSpokenWord { .init(text: text, atMs: at, durationMs: length) }
    private func line(_ speaker: String, _ start: Int, _ end: Int, _ text: String = "words") -> LabTranscriptSegment {
        .init(speaker: speaker, startMs: start, endMs: end, text: text)
    }

    func testWordsBreakAtPausesAndSentenceEnds() {
        let lines = R.segments(words: [word("I", 1000), word("see.", 1350), word("Where", 1700), word("is", 2050), word("it", 4000), word(" ", 4400)], speaker: "Lab-01")
        XCTAssertEqual(lines.map(\.text), ["I see.", "Where is", "it"])
        XCTAssertEqual(lines[0].startMs, 1000)
        XCTAssertEqual(lines[0].endMs, 1650)
        XCTAssertEqual(lines[2].speaker, "Lab-01")
        XCTAssertTrue(R.segments(words: [], speaker: "x").isEmpty)
    }

    func testALongRunIsCut() {
        let words = (0..<100).map { word("go", $0 * 400) }
        let lines = R.segments(words: words, speaker: "a")
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertTrue(lines.allSatisfy { $0.endMs - $0.startMs <= R.maximumLineMs })
    }

    func testSpeakersAreMergedInTimeOrder() {
        let merged = R.merged([[line("Lab-01", 0, 500), line("Lab-01", 9000, 9500)], [line("Control room", 4000, 5000), line("Control room", 9000, 9200)]])
        XCTAssertEqual(merged.map(\.startMs), [0, 4000, 9000, 9000])
        XCTAssertEqual(merged[2].speaker, "Control room")
        XCTAssertEqual(R.lines(merged + [line("Lab-02", 1, 2)], tester: "Lab-01").count, 4)
    }

    func testCurrentLine() {
        let lines = [line("a", 1000, 2000), line("b", 1500, 4000), line("a", 8000, 9000)]
        XCTAssertNil(R.currentIndex(in: lines, atMs: 500))
        XCTAssertEqual(R.currentIndex(in: lines, atMs: 1200), 0)
        XCTAssertEqual(R.currentIndex(in: lines, atMs: 1800), 1)
        XCTAssertNil(R.currentIndex(in: lines, atMs: 6000))
        XCTAssertEqual(R.currentIndex(in: lines, atMs: 9500), 2)
    }

    func testSearch() {
        let s = line("Lab-01", 65_000, 66_000, "Where is the Basket button")
        XCTAssertTrue(R.matches(s, name: "Ana", query: "basket where"))
        XCTAssertTrue(R.matches(s, name: "Ana", query: "ana 1:05"))
        XCTAssertTrue(R.matches(s, name: "Ana", query: "  "))
        XCTAssertFalse(R.matches(s, name: "Ana", query: "basket checkout"))
        XCTAssertEqual(R.highlights(in: s.text, query: "b the").map { String(s.text[$0]) }, ["the", "B", "b"])
        XCTAssertTrue(R.highlights(in: s.text, query: "").isEmpty)
    }

    func testTextAndSubtitles() {
        let lines = [line("Lab-01", 65_000, 67_250, "Hello."), line("Control room", 3_723_004, 3_723_004, "Go on.")]
        let name: (String) -> String = { $0 == "Lab-01" ? "Ana" : $0 }
        XCTAssertEqual(R.text(lines, name: name), "1:05  Ana: Hello.\n1:02:03  Control room: Go on.\n")
        XCTAssertEqual(R.srt(lines, name: name),
                       "1\n00:01:05,000 --> 00:01:07,250\nAna: Hello.\n\n2\n01:02:03,004 --> 01:02:03,504\nControl room: Go on.\n")
        XCTAssertEqual(R.srtTime(-5), "00:00:00,000")
    }

    func testFileNameAndSaving() throws {
        let take = LabTakeFiles.takeURL(name: "Take 2", in: URL(fileURLWithPath: "/tmp/s"))
        XCTAssertEqual(LabTakeFiles.transcriptURL(for: take).lastPathComponent, "Take 2.transcript.json")
        // A transcript alone is not a take.
        XCTAssertTrue(LabTakeRules.takeNames(inFolderNames: ["Take 2.transcript.json"]).isEmpty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let transcript = LabTranscript(language: "en_IN", segments: [line("Lab-01", 0, 1)], missed: ["Control room"])
        try transcript.save(to: url)
        XCTAssertEqual(LabTranscript.load(from: url), transcript)
        XCTAssertNil(LabTranscript.decode(Data("nonsense".utf8)))
    }

    func testOnlyVoicesAreWrittenDown() {
        let f = URL(fileURLWithPath: "/tmp/a.m4a")
        let contents = LabTakeContents(name: "Take 1", devices: [
            .init(folderName: "Lab-01", screenFile: nil, cameraFile: nil, micFile: f, soundFile: f),
            .init(folderName: "Lab-02", screenFile: nil, cameraFile: nil, micFile: nil, soundFile: f),
        ], controlRoomVoice: f)
        XCTAssertEqual(R.tracks(in: contents).map(\.speaker), ["Lab-01", "Control room"])
    }
}

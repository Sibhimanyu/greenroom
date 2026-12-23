import XCTest

final class LabTimelineRulesTests: XCTestCase {
    private let names = ["d1": "Pixel"]

    func testItemsMergeEventsAndNotesInTimeOrder() {
        let stroke = LabMarkRecord(tool: "arrow", color: "#FF0000", points: [[0, 0]])
        let events = [
            LabEventRules.mark(.markBegin, at: 100, device: "d1", stroke: stroke),
            LabEventRules.mark(.markEnd, at: 300, device: "d1", stroke: stroke),
            LabEventRules.note(id: "n", at: 200),
            LabEventRules.talk(true, target: "d1", at: 50),
        ]
        let note = ScreenroomNote(id: UUID(), atMs: 200, text: "hesitates", markedAt: Date())
        let items = LabTimelineRules.items(events: events, notes: [note], deviceNames: names)
        XCTAssertEqual(items.map(\.ms), [50, 200, 300], "begin and the note event are folded away")
        XCTAssertEqual(items[0].text, "Started talking to Pixel")
        XCTAssertTrue(items[1].isNote)
        XCTAssertEqual(items[2].text, "Drew an arrow on Pixel")
    }

    func testDescriptions() {
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.volume(level: 0.4, muted: false, at: 0, device: "d1"), deviceNames: names),
                       "Set the volume of Pixel to 40%")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.volume(level: 0.4, muted: true, at: 0, device: "d1"), deviceNames: names),
                       "Muted the sound of Pixel")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.brightness(level: 1, at: 0, device: "d1"), deviceNames: names),
                       "Set the brightness of Pixel to 100%")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.bluetooth(on: false, at: 0, device: "d1"), deviceNames: names),
                       "Turned Bluetooth off on Pixel")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.talk(true, target: "all", at: 0), deviceNames: names), "Started talking to everyone")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.device(connected: false, reason: "wifi", at: 0, device: "d1"), deviceNames: names),
                       "Pixel lost (wifi)")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.speech(device: "d1", startMs: 0, endMs: 4500), deviceNames: names), "Pixel spoke for 4 s")
        XCTAssertEqual(LabTimelineRules.describe(LabEventRules.control(.controlStart, at: 0, device: "zz"), deviceNames: names), "Took control of a device")
    }

    func testCurrentIndexAndFilter() {
        let a = LabTimelineItem(id: "a", ms: 10, symbol: "x", text: "", device: "d1", isNote: false)
        let b = LabTimelineItem(id: "b", ms: 20, symbol: "x", text: "", device: "d2", isNote: false)
        let c = LabTimelineItem(id: "c", ms: 30, symbol: "x", text: "", device: nil, isNote: true)
        XCTAssertNil(LabTimelineRules.currentIndex(in: [a, b, c], atMs: 5))
        XCTAssertEqual(LabTimelineRules.currentIndex(in: [a, b, c], atMs: 25), 1)
        XCTAssertEqual(LabTimelineRules.filtered([a, b, c], device: "d1").map(\.id), ["a", "c"])
        XCTAssertEqual(LabTimelineRules.filtered([a, b, c], device: nil).count, 3)
    }

    func testPlayerRules() {
        XCTAssertEqual(LabPlayerRules.timeLabel(currentMs: 65_000, totalMs: 750_000), "1:05 / 12:30")
        XCTAssertFalse(LabPlayerRules.isPlayable(.init(folderName: "x", screenFile: nil, cameraFile: nil, micFile: URL(fileURLWithPath: "/a.m4a"))))
        XCTAssertTrue(LabPlayerRules.isPlayable(.init(folderName: "x", screenFile: URL(fileURLWithPath: "/s.mp4"), cameraFile: nil, micFile: nil)))
        let lane = LabPlayerRules.laneFractions(spans: [(start: 0, end: 500), (start: 900, end: 2000)], totalMs: 1000)
        XCTAssertEqual(lane[0].upperBound, 0.5, accuracy: 0.001)
        XCTAssertEqual(lane[1].upperBound, 1)
        XCTAssertTrue(LabPlayerRules.laneFractions(spans: [(0, 1)], totalMs: 0).isEmpty)
    }
}

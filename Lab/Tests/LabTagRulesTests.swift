import XCTest
@testable import Greenroom_Lab

final class LabTagRulesTests: XCTestCase {
    private func key(_ c: String, command: Bool = false, other: Bool = false, recording: Bool = true, typing: Bool = false) -> LabTag? {
        LabTagRules.key(characters: c, command: command, otherModifiers: other, recording: recording, typing: typing)
    }

    func testKeys() {
        XCTAssertEqual(["1", "2", "3", "4"].map { key($0) }, [.confused, .bug, .quote, .delight])
        XCTAssertEqual(key("m", command: true), .moment)
        XCTAssertEqual(key("M", command: true), .moment)
        XCTAssertNil(key("m"), "bare M is Listen")
        XCTAssertNil(key("5"))
        XCTAssertNil(key("0"))
        XCTAssertNil(key("1", command: true))
        XCTAssertNil(key("1", other: true))
        XCTAssertNil(key("1", recording: false))
        XCTAssertNil(key("m", command: true, recording: false), "\u{2318}M still minimises when nothing records")
        XCTAssertNil(key("2", typing: true))
    }

    func testTargets() {
        let recorded = ["a", "b", "c"]
        XCTAssertEqual(LabTagRules.targets(.machine("b"), recorded: recorded), ["b"])
        XCTAssertEqual(LabTagRules.targets(.machine("z"), recorded: recorded), [])
        XCTAssertEqual(LabTagRules.targets(.grid([]), recorded: recorded), recorded)
        XCTAssertEqual(LabTagRules.targets(.grid(["c", "a", "z"]), recorded: recorded), ["a", "c"])
        XCTAssertEqual(LabTagRules.targets(.grid(["z"]), recorded: recorded), [], "a selection that is not recorded marks nothing")
        XCTAssertEqual(LabTagRules.noteDevices(targets: recorded, recorded: recorded), [nil])
        XCTAssertEqual(LabTagRules.noteDevices(targets: ["a", "c"], recorded: recorded), ["a", "c"])
        XCTAssertEqual(LabTagRules.noteDevices(targets: ["a"], recorded: ["a"]), ["a"])
        let labels = ["a": "Lab-01", "b": "Lab-02"]
        XCTAssertEqual(LabTagRules.who(targets: ["a"], recorded: recorded, labels: labels), "Lab-01")
        XCTAssertEqual(LabTagRules.who(targets: ["a", "b"], recorded: recorded, labels: labels), "2 machines")
        XCTAssertEqual(LabTagRules.who(targets: recorded, recorded: recorded, labels: labels), "all machines")
    }

    func testUndoWindowAndWords() {
        let at = Date(timeIntervalSince1970: 100)
        XCTAssertTrue(LabTagRules.canUndo(markedAt: at, now: at))
        XCTAssertTrue(LabTagRules.canUndo(markedAt: at, now: at.addingTimeInterval(5)))
        XCTAssertFalse(LabTagRules.canUndo(markedAt: at, now: at.addingTimeInterval(5.1)))
        let confused = LabNoteMark(tag: .confused, name: "Confused")
        XCTAssertEqual(LabTagRules.pill(confused, who: "Lab-01", ms: 192_400), "Marked: Confused \u{00B7} Lab-01 \u{00B7} 3:12")
        XCTAssertEqual(LabTagRules.pill(LabNoteMark(tag: .moment, name: "Moment"), who: "all machines", ms: 3_600_000), "Marked moment \u{00B7} all machines \u{00B7} 1:00:00")
        XCTAssertEqual(confused.line("lost"), "Confused: lost")
        XCTAssertEqual(LabNoteMark(tag: .moment, name: "Moment").line(""), "Marked moment")
    }

    func testNames() {
        XCTAssertEqual(LabTagRules.name(of: .bug, in: [:]), "Bug")
        XCTAssertEqual(LabTagRules.name(of: .bug, in: ["bug": "  Broken \n"]), "Broken")
        XCTAssertEqual(LabTagRules.name(of: .bug, in: ["bug": "   "]), "Bug")
        XCTAssertEqual(LabTagRules.name(of: .bug, in: ["bug": String(repeating: "x", count: 50)]).count, LabTagRules.maxNameLength)
        XCTAssertEqual(LabTagRules.name(of: .moment, in: ["moment": "other"]), "Moment")
    }

    func testNotesFileKeepsTagsAndOldNotesDecode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tags-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A line as an older build wrote it, and a tag from a build that knows more.
        let old = "{\"atMs\":10,\"id\":\"11111111-1111-1111-1111-111111111111\",\"markedAt\":\"2026-01-01T00:00:00Z\",\"text\":\"old\",\"v\":2}\n"
        let future = "{\"atMs\":20,\"id\":\"22222222-2222-2222-2222-222222222222\",\"markedAt\":\"2026-01-01T00:00:00Z\",\"tag\":\"new\",\"text\":\"later\",\"v\":2}\n"
        try Data((old + future).utf8).write(to: ScreenroomNotesFile.url(in: folder))
        XCTAssertTrue(LabNotesFile.marks(in: folder).isEmpty)
        let a = ScreenroomNote(atMs: 30, text: "", markedAt: Date()), b = ScreenroomNote(atMs: 40, text: "why", markedAt: Date())
        LabNotesFile.append(a, mark: LabNoteMark(tag: .bug, name: "Broken"), in: folder)
        LabNotesFile.append(b, mark: nil, in: folder)
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).map(\.atMs), [10, 20, 30, 40])
        XCTAssertEqual(LabNotesFile.marks(in: folder), [a.id: LabNoteMark(tag: .bug, name: "Broken")])
        LabNotesFile.setText("crash", of: [a.id], in: folder)
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).first { $0.id == a.id }?.text, "crash")
        XCTAssertEqual(LabNotesFile.marks(in: folder)[a.id]?.name, "Broken")
        LabNotesFile.remove([a.id], in: folder)
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).map(\.atMs), [10, 20, 40])
        XCTAssertTrue(try String(contentsOf: ScreenroomNotesFile.url(in: folder), encoding: .utf8).contains("\"tag\":\"new\""), "other lines are untouched")
    }

    func testTimelineReportAndLogCarryTheTag() {
        let note = ScreenroomNote(id: UUID(), atMs: 200, text: "", markedAt: Date())
        let typed = ScreenroomNote(id: UUID(), atMs: 300, text: "hm", markedAt: Date())
        let mark = LabNoteMark(tag: .quote, name: "Quote")
        let items = LabTimelineRules.items(events: [], notes: [note, typed], deviceNames: [:], marks: [note.id: mark])
        XCTAssertEqual(items.map(\.text), ["Quote", "hm"])
        XCTAssertEqual(items.map(\.group), [.tag, .note])
        XCTAssertEqual(items.map { $0.matches(.note) }, [false, true])
        XCTAssertEqual(items.map { $0.matches(.tag) }, [true, false])

        var take = LabReportTake(title: "Take 1")
        take.notes = [LabReportNote(ms: 1, text: "a", tester: nil), LabReportNote(ms: 2, text: "", tester: nil, mark: mark),
                      LabReportNote(ms: 3, text: "", tester: nil, mark: LabNoteMark(tag: .confused, name: "Lost"))]
        XCTAssertEqual(take.noteGroups.map(\.name), ["Lost", "Quote", "Untagged"])
        let html = LabReportHTML.build(LabReport(title: "S", date: "d", takes: [take]))
        XCTAssertTrue(html.contains("<li class=\"tags\">") && html.contains("Lost <b>1</b>") && html.contains("No words added."))

        let events = [LabEventRules.note(id: note.id.uuidString, at: 200)]
        let rows = LabLogExport.rows(takes: [("Take 1", events, [note])], deviceNames: [:], marks: [note.id: mark])
        XCTAssertEqual(rows.map(\.text), ["Quote"])
        XCTAssertEqual(rows.first?.tag, "Quote")
        XCTAssertTrue(LabLogExport.csv(rows).hasPrefix(LabLogExport.header.joined(separator: ",")))
        XCTAssertEqual(LabLogExport.header.last, "tag")
    }
}

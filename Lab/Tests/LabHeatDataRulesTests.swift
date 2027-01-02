//
//  LabHeatDataRulesTests.swift
//
//  The heatmap's data from a device's input to the player: a recording writes a fake device's clicks and moves into the
//  take, the player shows them at several playhead times, and an empty map says why.
//
import XCTest

final class LabHeatDataRulesTests: XCTestCase {
    private func input(_ events: [LabEvent], _ device: String) -> Bool { LabInputRules.wasOff(events, device: device) }

    func testInputStateAtTheStart() {
        XCTAssertEqual(LabInputRules.status(permission: true, lost: false), "on")
        XCTAssertEqual(LabInputRules.status(permission: false, lost: false), "off")
        XCTAssertEqual(LabInputRules.status(permission: true, lost: true), "off", "allowed but the input log never started")
        XCTAssertNil(LabInputRules.status(permission: nil, lost: false))
    }

    func testTheTakeRemembersThatInputWasOff() {
        XCTAssertTrue(input([LabEventRules.inputState("off", at: 0, device: "d")], "d"))
        XCTAssertFalse(input([LabEventRules.inputState("on", at: 0, device: "d")], "d"))
        XCTAssertTrue(input([LabEventRules.simple(.permissionDenied, at: 0, device: "d", detail: "input")], "d"))
        XCTAssertFalse(input([LabEventRules.simple(.permissionDenied, at: 0, device: "d", detail: "camera")], "d"))
        XCTAssertTrue(input([LabEventRules.device(connected: false, reason: "input lost", at: 900, device: "d")], "d"), "takes made before input.state")
        XCTAssertFalse(input([LabEventRules.device(connected: false, reason: "camera lost", at: 0, device: "d")], "d"))
        XCTAssertFalse(input([LabEventRules.inputState("off", at: 0, device: "other")], "d"))
    }

    func testTheHelpersRefusalIsOneSentence() {
        let helper = "Input Monitoring is off for Greenroom Lab Helper (System Settings \u{2192} Privacy & Security \u{2192} Input Monitoring)."
        XCTAssertTrue(LabInputRules.isRefusal(helper))
        XCTAssertEqual(LabAgentWords.sourceLost(device: "input", reason: helper, name: "Mac 1"),
                       "Input Monitoring is off on Mac 1: the tester's clicks and keys are not recorded.")
    }

    func testWhyThereIsNoMap() {
        func words(_ source: LabHeatmapMode, has: Bool = false, input: Bool = false, off: Bool = false, mac: Bool = true) -> String? {
            LabHeatWords.noData(source: source, hasSource: has, hasInput: input, inputWasOff: off, machine: "Mac 1", mac: mac)
        }
        XCTAssertNil(words(.clicks, has: true, off: true), "data beats a note that input was off for a while")
        XCTAssertEqual(words(.clicks, off: true), "No clicks or pointer data in this take. Input Monitoring was off on Mac 1.")
        XCTAssertEqual(words(.pointer), "No clicks or pointer data in this take. Nothing was clicked or moved on Mac 1 while it recorded.")
        XCTAssertEqual(words(.clicks, off: true, mac: false), "No clicks or pointer data in this take. Mac 1 could not read clicks and keys.")
        XCTAssertEqual(words(.clicks, input: true), "No clicks in this take.")
        XCTAssertEqual(words(.gaze, input: true), "No gaze estimate in this take.")
    }

    func testTheNoticeOverALiveMachine() {
        var i = LabMachineNoticeRules.Input(machine: "Mac 1")
        i.inputUnavailable = true
        XCTAssertEqual(LabMachineNoticeRules.resolve(i).notices, [], "nothing is being recorded or mapped")
        i.recording = true
        XCTAssertEqual(LabMachineNoticeRules.resolve(i).notices.first?.actions, [.askInput])
        XCTAssertEqual(LabMachineNoticeRules.resolve(i).notices.first?.text, "Clicks and pointer are not being recorded. Input Monitoring is off on Mac 1.")
        i.recording = false; i.inputHeatmap = true; i.mac = false
        XCTAssertEqual(LabMachineNoticeRules.resolve(i).notices.first?.actions, [])
    }

    func testAPointLandsOnTheDisplayedPictureAtAnySize() {
        for container in [CGSize(width: 900, height: 560), CGSize(width: 320, height: 800), CGSize(width: 2560, height: 1440)] {
            let picture = LabGeometryRules.fit(aspect: 1920.0 / 1240, in: container)
            XCTAssertEqual(LabHeatPlace.point(x: 0, y: 0, in: picture), CGPoint(x: picture.minX, y: picture.minY))
            XCTAssertEqual(LabHeatPlace.point(x: 1, y: 1, in: picture), CGPoint(x: picture.maxX, y: picture.maxY))
            let mid = LabHeatPlace.point(x: 0.5, y: 0.5, in: picture)
            XCTAssertEqual(mid.x, container.width / 2, accuracy: 0.5)
            XCTAssertEqual(mid.y, container.height / 2, accuracy: 0.5)
        }
    }

    func testASmoothedMapKeepsItsShape() {
        let grid = LabHeatGrid(columns: 2, rows: 1, values: [0, 1])
        let big = LabHeatmapRules.upsample(grid, by: 4)
        XCTAssertEqual([big.columns, big.rows], [8, 4])
        XCTAssertEqual(big.values.first, 0)
        XCTAssertEqual(big.values[7], 1)
        XCTAssertEqual(Array(big.values[0..<8]), Array(big.values[0..<8]).sorted())
    }

    func testBadgeWords() {
        XCTAssertEqual(LabHeatWords.badge(source: .clicks, mode: .live, shown: 0, clicks: 0, firstMs: 6400), "Clicks: nothing yet. Starts at 0:06.")
        XCTAssertEqual(LabHeatWords.badge(source: .clicks, mode: .live, shown: 1, clicks: 1, firstMs: 1), "1 click so far")
        XCTAssertEqual(LabHeatWords.badge(source: .pointer, mode: .whole, shown: 9, clicks: 3, firstMs: 1), "Pointer and 3 clicks in the whole take")
    }
}

@MainActor
final class LabHeatTakeTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lab-heat-\(UUID().uuidString)")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func picture() -> LabPicture {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return LabPicture(buffer: buffer!, hostTime: LabTakeClock.hostNow())
    }

    /// Records a take from a fake device (`events`: take ms and what happened) and opens it in the player.
    private func player(events: [(Int, LabInputEvent.Kind)], log: [LabEvent] = []) async throws -> LabPlayerModel {
        let store = LabSessionStore(root: root)
        let session = try store.create(LabSessionDraft(name: "Heat", deviceIDs: ["d1"]), devices: [LabPairedDevice(id: "d1", name: "Lab-01", pairedAt: 0)]).get()
        let folder = store.folder(session.folderName)
        let file = try XCTUnwrap(store.file(in: session.folderName))
        let folderName = LabTakeFiles.folderNames(for: ["Lab-01"])[0]
        let clock = LabTakeClock()
        let start = LabTakeClock.hostNow()
        clock.begin(at: start)
        let recorder = LabRecorder(session: folder, takeName: "Take 1", devices: [LabRecordedDevice(id: "d1", name: "Lab-01", folderName: folderName)],
                                   clock: clock, freeBytes: { 100_000_000_000 })
        recorder.start()
        recorder.picture(picture(), track: .screen, device: "d1")
        for e in log { recorder.event(e) }
        for (ms, kind) in events {
            recorder.input(LabInputEvent(kind: kind, hostTime: start + Double(ms) / 1000, button: "left"), device: "d1")
        }
        try await Task.sleep(nanoseconds: 1_600_000_000)
        _ = await recorder.stop(at: LabTakeClock.hostNow())

        let model = LabPlayerModel(session: session, file: file, folder: folder, takeName: "Take 1")
        for _ in 0..<200 where model.heatData == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertNotNil(model.heatData, model.message ?? "")
        return model
    }

    func testARecordingWritesTheInputAndThePlayerBuildsItUp() async throws {
        let model = try await player(events: [(100, .move(x: 0.1, y: 0.1)), (300, .click(x: 0.25, y: 0.5)),
                                              (500, .move(x: 0.5, y: 0.5)), (900, .click(x: 0.75, y: 0.5)), (950, .key("\u{2318}S"))])
        let written = try XCTUnwrap(LabPointerStore.load(device: model.selected, for: model.takeURL))
        XCTAssertEqual(written.t, [100, 500])
        XCTAssertEqual(written.clicks.map(\.t), [300, 900])
        XCTAssertGreaterThan(model.totalMs, 1000)
        XCTAssertNil(model.heatNoData)

        XCTAssertEqual(model.heatPoints(.clicks), [], "off draws nothing")
        model.heatMode = .live
        for (ms, clicks) in [(0, 0), (299, 0), (300, 1), (899, 1), (900, 2), (model.totalMs, 2)] {
            model.seek(toMs: ms)
            XCTAssertEqual(model.heatPoints(.clicks).count, clicks, "at \(ms)")
            XCTAssertEqual(model.heatClicks().count, clicks)
        }
        model.seek(toMs: 400)
        XCTAssertEqual(model.heatPoints(.pointer).map(\.x), [0.1], "seeking back takes it away again")

        // Whole take: everything wherever the playhead is, and the same picture Live ends with.
        model.seek(toMs: model.totalMs)
        let atEnd = model.heatPoints(.clicks)
        model.heatMode = .whole
        model.seek(toMs: 0)
        XCTAssertEqual(model.heatPoints(.clicks), atEnd)

        // The live map over the machine, fed the same events, draws the same clicks.
        var live = LabLiveHeat()
        live.click(atMs: 300, x: 0.25, y: 0.5); live.click(atMs: 900, x: 0.75, y: 0.5)
        XCTAssertEqual(live.points(.clicks, nowMs: model.totalMs, fromMs: 0), atEnd)
    }

    func testAPointerOnlyTakeOpensOnThePointerMap() async throws {
        let model = try await player(events: [(100, .move(x: 0.1, y: 0.1)), (400, .move(x: 0.6, y: 0.6))])
        model.heatMode = .live
        XCTAssertEqual(model.heatSource, .pointer, "a map that has something")
    }

    /// LW12: always all three, and one with nothing says why in the website's words.
    func testTheThreeMapsSayWhatTheyHaveOrWhyNot() {
        func hints(gaze: Bool = false, error: Double? = nil, calibrated: Bool = false, web: Bool = false, clicks: Int = 0, pointer: Bool = false,
                   loading: Bool = false) -> [String] {
            LabHeatWords.choices(loading: loading, clicks: clicks, pointer: pointer, gaze: gaze, gazeError: error, calibrated: calibrated, web: web).map(\.hint)
        }
        XCTAssertEqual(hints(), ["No clicks were recorded", "The pointer was not recorded", "Eyes were not calibrated"])
        XCTAssertEqual(hints(calibrated: true, web: true, clicks: 1, pointer: true), ["1 click", "Where the pointer rested", "Gaze is not worked out for recordings made on the web yet"])
        XCTAssertEqual(hints(calibrated: true)[2], "Gaze has not been worked out for this recording")
        XCTAssertEqual(hints(gaze: true, error: 7.4)[2], "Where they looked. Error about 7% of the width")
        XCTAssertEqual(hints(gaze: true)[2], "Where they looked. Not calibrated, so not reliable")
        XCTAssertEqual(hints(loading: true), ["Loading\u{2026}", "Loading\u{2026}", "Loading\u{2026}"])
        XCTAssertEqual(LabHeatWords.names([.clicks, .pointer]), "Clicks and pointer")
        XCTAssertEqual(LabHeatmapRules.exportName(take: "Take 1", device: "Lab-01", modes: [.clicks, .gaze]), "Take 1 Lab-01 Clicks and gaze (Experimental) heatmap.png")
        XCTAssertEqual(LabHeatmapRules.caption(take: "Take 1", device: "Lab-01", modes: [.clicks, .pointer]), "Take 1 \u{00B7} Lab-01 \u{00B7} Clicks and pointer heatmap")
        XCTAssertEqual(LabGeometryRules.keptInside(CGPoint(x: -5, y: 900), size: CGSize(width: 100, height: 50), in: CGSize(width: 800, height: 600)), CGPoint(x: 0, y: 550))
    }

    func testMapsAreSwitchedInAnyMixAndNoneComesOnByItself() async throws {
        let model = try await player(events: [(100, .move(x: 0.1, y: 0.1)), (300, .click(x: 0.25, y: 0.5))])
        XCTAssertTrue(model.heatOn.isEmpty)
        model.switchHeat(.pointer, on: true)
        model.switchHeat(.clicks, on: true)
        XCTAssertEqual(model.heatModes, [.clicks, .pointer])
        XCTAssertEqual(model.heatBadge, "Clicks and pointer so far")
        XCTAssertTrue(model.heatLive)
        model.switchHeat(.clicks, on: false)
        XCTAssertEqual(model.heatSource, .pointer)
        model.switchHeat(.pointer, on: false)
        XCTAssertEqual(model.heatMode, .off)
        XCTAssertFalse(model.canExportHeatmap)
    }

    func testANoteIsAddedAtItsTimeAndTakenOutAgain() async throws {
        let model = try await player(events: [])
        XCTAssertTrue(model.canAddNotes)
        let added = await model.addNote("  Missed the button  ", atMs: 700)
        XCTAssertTrue(added)
        let item = try XCTUnwrap(model.items.first(where: \.isNote))
        XCTAssertEqual(item.text, "Missed the button")
        XCTAssertEqual(item.ms, 700)
        XCTAssertTrue(model.mayDeleteNote(item))
        let folder = model.takeURL.deletingLastPathComponent()
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).map(\.timedFrom), ["Take 1"])
        await model.deleteNote(item)
        XCTAssertFalse(model.items.contains(where: \.isNote))
        XCTAssertTrue(ScreenroomNotesFile.load(in: folder).isEmpty)
    }

    func testATakeWithNoInputSaysWhy() async throws {
        let model = try await player(events: [], log: [LabEventRules.inputState("off", at: 0, device: "d1")])
        model.heatMode = .live
        XCTAssertEqual(model.heatNoData, "No clicks or pointer data in this take. Input Monitoring was off on Lab-01.")
        XCTAssertFalse(model.canExportHeatmap)
    }
}

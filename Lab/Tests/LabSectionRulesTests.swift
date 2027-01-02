//
//  LabSectionRulesTests.swift
//
//  Sections in recordings of real people (docs/specs/lab-web.md LW9): one laptop's times through Add, naming, remove,
//  Pause and Stop, the take's `.tasks.json` (the stored names are older), what reaches `lab-web.json` and the player, and
//  the room with several laptops. The hub has no network: nothing is ever sent to a laptop.
//
import SwiftUI
import XCTest

final class LabSectionRulesTests: XCTestCase {
    private func times(_ run: LabSectionRun) -> [String] {
        run.sections.map { "\($0.n) \($0.name) \($0.from)-\($0.to.map { "\($0)" } ?? "open")" }
    }

    private func run(_ presses: Double...) -> LabSectionRun {
        var run = LabSectionRun()
        for (i, at) in presses.enumerated() { _ = run.add(at: at, id: "s\(i + 1)") }
        return run
    }

    func testNamesAreOneCleanLineOfAtMostTwoHundred() {
        XCTAssertEqual(LabSectionRun.clean("  Find a\tbread\ntin \u{7} "), "Find a bread tin")
        XCTAssertNil(LabSectionRun.clean(" \n "))
        XCTAssertEqual(LabSectionRun.clean(String(repeating: "a", count: 250))?.count, 200)
        // The server counts UTF-16 units, so an emoji takes two.
        XCTAssertEqual(LabSectionRun.clean(String(repeating: "\u{1F35E}", count: 150))?.utf16.count, 200)
    }

    func testASectionBeginsAtThePressAndRunsUntilTheNext() {
        XCTAssertTrue(LabSectionRun().isEmpty, "nothing is prepared")
        var run = LabSectionRun()
        XCTAssertEqual(run.add(at: 40.00049, id: "a"), "a")
        XCTAssertEqual(times(run), ["1 Section 1 40.0-open"])
        XCTAssertEqual(run.add(at: 130.25, id: "b"), "b")
        XCTAssertEqual(times(run), ["1 Section 1 40.0-130.25", "2 Section 2 130.25-open"])
    }

    func testANameGivenAfterwardsKeepsThePressTimeAndAnEmptyOneIsTheDefault() {
        var run = run(40)
        XCTAssertTrue(run.rename("s1", to: "  Find a tin "))
        XCTAssertEqual(times(run), ["1 Find a tin 40.0-open"])
        XCTAssertFalse(run.rename("s1", to: "Find a tin"), "nothing changed")
        XCTAssertTrue(run.rename("s1", to: " "))
        XCTAssertEqual(run.sections.first?.name, "Section 1")
        XCTAssertFalse(run.rename("gone", to: "x"))
    }

    func testASecondPressAtTheSameMomentIsTheSameSection() {
        var run = run(10)
        XCTAssertEqual(run.add(at: 10.2, id: "b"), "s1", "a double press, or a press in the same pause")
        XCTAssertEqual(run.sections.count, 1)
        XCTAssertEqual(run.add(at: 10.4, id: "c"), "c")
    }

    func testAPauseFreezesTheSectionTime() throws {
        let clock = LabTakeClock()
        clock.begin(at: 1000)
        var run = LabSectionRun()
        _ = run.add(at: clock.position(at: 1010), id: "a")
        clock.pause(at: 1030)
        XCTAssertEqual(clock.position(at: 1090) - 10, 20, accuracy: 0.001)
        clock.resume(at: 1100)
        run.end(at: clock.position(at: 1105))
        XCTAssertEqual(try XCTUnwrap(run.sections.first?.to), 35, accuracy: 0.001, "the 70 paused seconds are not in the take")
    }

    func testARemovedSectionsTimeGoesToTheOneBeforeItOrToNone() {
        var run = run(10, 20, 30)
        run.remove("s2")
        XCTAssertEqual(times(run), ["1 Section 1 10.0-30.0", "3 Section 3 30.0-open"])
        run.remove("s3")
        XCTAssertEqual(times(run), ["1 Section 1 10.0-open"], "the one before runs again")
        _ = run.add(at: 40, id: "d")
        _ = run.add(at: 50, id: "e")
        run.remove("s1")
        XCTAssertEqual(times(run), ["2 Section 2 40.0-50.0", "3 Section 3 50.0-open"], "before the first belongs to none")
        run.remove("d")
        run.remove("e")
        XCTAssertTrue(run.isEmpty)
    }

    func testAHundredIsTheMostARecordingHolds() {
        var run = LabSectionRun()
        for i in 0..<100 { XCTAssertNotNil(run.add(at: Double(i))) }
        XCTAssertTrue(run.isFull)
        XCTAssertNil(run.add(at: 200))
        XCTAssertNil(run.running.flatMap(\.to), "the last one keeps running")
    }

    // MARK: The file

    func testSavedUnderTheStoredNamesAndNoFileWhenEmpty() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sections-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let run = run(1.23456)
        run.save(to: url)
        XCTAssertEqual(LabSectionRun.load(from: url), run)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let stored = try XCTUnwrap((json["tasks"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(stored.keys), ["id", "name", "n", "from"])
        XCTAssertEqual(json["v"] as? Int, 1)
        LabSectionRun().save(to: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(LabSectionRun.load(from: url), "a take without the file opens as before")
    }

    /// Written by the build that had a task list, with time between tasks.
    func testAnOlderTasksFileStillOpens() throws {
        let old = #"{"tasks":[{"from":10,"id":"t1","n":1,"name":"Find","to":30},{"from":45,"id":"t2","n":2,"name":"Add"}],"v":1}"#
        let run = try JSONDecoder().decode(LabSectionRun.self, from: Data(old.utf8))
        XCTAssertEqual(run.spans(takeEnd: 60), [LabSectionSpan(name: "Find", n: 1, from: 10, to: 30),
                                                LabSectionSpan(name: "Add", n: 2, from: 45, to: 60)])
    }

    func testACrashedTakeStillYieldsItsSections() {
        // Nothing ended the last one: it ends with the take.
        XCTAssertEqual(run(5, 20).spans(takeEnd: 60), [LabSectionSpan(name: "Section 1", n: 1, from: 5, to: 20),
                                                       LabSectionSpan(name: "Section 2", n: 2, from: 20, to: 60)])
        XCTAssertEqual(run(5, 20).spans(takeEnd: 0).map(\.n), [1], "a length not known yet leaves the open one out")
        var stopped = run(5)
        stopped.end(at: 5)
        XCTAssertEqual(stopped.spans(takeEnd: 60), [], "an empty stretch is left out")
    }

    // MARK: The upload and the player

    func testSectionsGoToLabWebUnderTheirLaptop() throws {
        var one = LabWebManifest.Device(name: "Lab-01", screen: "web/screen.mp4")
        one.tasks = [LabSectionSpan(name: "Find", n: 1, from: 1.00049, to: 2.5)]
        var two = LabWebManifest.Device(name: "Lab-02", screen: "web/other.mp4")
        two.tasks = []
        var none = LabWebManifest.Device(name: "Lab-03")
        none.tasks = one.tasks
        let take = LabWebManifest.Take(no: 1, name: "Take 1", seconds: 10, devices: [one, two, none])
        let manifest = LabWebCopyRules.manifest(takes: [take], notes: nil)
        XCTAssertEqual(manifest.takes.first?.devices.map(\.name), ["Lab-01", "Lab-02"], "sections alone do not keep a laptop")
        XCTAssertEqual(manifest.takes.first?.devices.first?.tasks, [LabSectionSpan(name: "Find", n: 1, from: 1, to: 2.5)])
        XCTAssertNil(manifest.takes.first?.devices.last?.tasks)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: LabWebCopyRules.encode(manifest)) as? [String: Any])
        let written = try XCTUnwrap(json["takes"] as? [[String: Any]])
        let devices = try XCTUnwrap(written.first?["devices"] as? [[String: Any]])
        XCTAssertNil(written.first?["tasks"], "never on the take")
        XCTAssertNotNil(devices[0]["tasks"])
        XCTAssertNil(devices[1]["tasks"], "left out, never empty")
    }

    func testThePlayersMoments() {
        let items = LabTimelineRules.sectionItems([LabSectionSpan(name: "Find", n: 1, from: 40, to: 130),
                                                   LabSectionSpan(name: "Add", n: 2, from: 140, to: 290)], device: "d1")
        XCTAssertEqual(items.map(\.text), ["Find", "Add"])
        XCTAssertEqual(items.map(\.ms), [40_000, 140_000])
        XCTAssertTrue(items.allSatisfy { $0.group == .section && $0.matches(.section) })
        XCTAssertEqual(LabMomentGroup.section.title, "Sections")
        XCTAssertEqual(LabEventCategory.section.title, "Sections")
        XCTAssertEqual(Set(items.map(\.id)).count, 2)
    }
}

/// The room with recorded laptops: each has its own sections, saved with the take as they are added and named.
@MainActor
final class LabSectionRoomTests: XCTestCase {
    private var dir: URL!
    private var hub: LabDeviceHub!
    private var store: LabSessionStore!
    private var fleet: LabControlRoomModel!
    private let surface = UUID()

    override func setUp() async throws {
        _ = NSApplication.shared
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-sections-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save((1...3).map { LabPairedDevice(id: "d\($0)", name: "Mac \($0)", pairedAt: 0) })
        hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        store = LabSessionStore(root: dir.appendingPathComponent("sessions"))
        fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
    }

    override func tearDown() async throws {
        LabMenus.shared.close()
        try? FileManager.default.removeItem(at: dir)
    }

    private func wait(for state: LabTakeState) async throws {
        let end = Date().addingTimeInterval(60)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    private func record(_ ids: [String] = ["d1", "d2"]) async throws -> URL {
        for tile in fleet.tiles where ids.contains(tile.id) { tile.link = .connected }
        fleet.record(ids)
        try await wait(for: .recording)
        return LabTakeFiles.takeURL(name: try XCTUnwrap(fleet.takeName), in: try XCTUnwrap(fleet.folder))
    }

    private func stop() async throws {
        fleet.stopWithoutAsking()
        try await wait(for: .idle)
    }

    private func saved(_ take: URL, _ index: Int) -> LabSectionRun? {
        LabSectionRun.load(from: LabTakeFiles.sectionsURL(device: fleet.tiles[index].folderName, for: take))
    }

    private func name(_ words: String) {
        fleet.typeSectionName(words)
        fleet.finishSectionNaming()
    }

    func testOnlyWhileALaptopRecords() async throws {
        let one = fleet.tiles[0]
        XCTAssertFalse(fleet.showsSections(for: one))
        fleet.addSection(on: one, surface: surface)
        XCTAssertNil(fleet.sectionNaming)
        let take = try await record(["d1"])
        XCTAssertTrue(fleet.showsSections(for: one))
        XCTAssertFalse(fleet.showsSections(for: fleet.tiles[1]), "not recorded")
        XCTAssertNil(saved(take, 0), "nothing on disk until a section is added")
        XCTAssertEqual(fleet.sectionRows(on: one, surface: surface).count, 0, "one laptop, no sections: no menu")
        try await stop()
        XCTAssertNil(saved(take, 0))
        XCTAssertFalse(fleet.showsSections(for: one))
    }

    func testThePressTakesTheTimeAndTheNameComesAfter() async throws {
        let take = try await record(["d1"])
        let one = fleet.tiles[0], now = LabTakeClock.hostNow()
        fleet.addSection(on: one, surface: surface, now: now + 5)
        let from = try XCTUnwrap(saved(take, 0)?.sections.first?.from)
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Section 1"], "on disk at once, for a crash")
        XCTAssertEqual(fleet.sectionNaming?.placeholder, "Section 1")
        XCTAssertEqual(fleet.sectionNaming?.draft, "")
        name("Find a tin")
        XCTAssertNil(fleet.sectionNaming)
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Find a tin"])
        XCTAssertEqual(saved(take, 0)?.sections.first?.from, from)

        // Left empty, and Escape: the default stays.
        fleet.addSection(on: one, surface: surface, now: now + 10)
        name("")
        fleet.addSection(on: one, surface: surface, now: now + 15)
        fleet.typeSectionName("No")
        fleet.finishSectionNaming(keep: false)
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Find a tin", "Section 2", "Section 3"])

        // A rename starts from the name; emptied, it is the default again.
        let first = try XCTUnwrap(fleet.sectionRuns["d1"]?.sections.first?.id)
        fleet.renameSection(first, on: one, surface: surface)
        XCTAssertEqual(fleet.sectionNaming?.draft, "Find a tin")
        XCTAssertEqual(fleet.sectionNaming?.isNew, false)
        name("")
        XCTAssertEqual(saved(take, 0)?.sections.first?.name, "Section 1")

        // Another Add keeps what was being typed.
        fleet.addSection(on: one, surface: surface, now: now + 20)
        fleet.typeSectionName("Pay")
        fleet.addSection(on: one, surface: surface, now: now + 25)
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Section 1", "Section 2", "Section 3", "Pay", "Section 5"])
        fleet.typeSectionName("Done")
        try await stop()
        XCTAssertEqual(saved(take, 0)?.sections.last?.name, "Done", "Stop keeps a name being typed")
        XCTAssertNotNil(saved(take, 0)?.sections.last?.to)
        XCTAssertTrue(fleet.sectionRuns.isEmpty)
    }

    func testAPressInAPauseLandsWhereThePauseBegan() async throws {
        let take = try await record(["d1"])
        let one = fleet.tiles[0]
        fleet.pauseOrResume()
        let now = LabTakeClock.hostNow()
        fleet.addSection(on: one, surface: surface, now: now + 100)
        name("Checkout")
        fleet.addSection(on: one, surface: surface, now: now + 200)
        XCTAssertEqual(fleet.sectionNaming?.draft, "Checkout", "the same moment is the same section, name kept")
        fleet.finishSectionNaming()
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Checkout"])
        XCTAssertLessThan(try XCTUnwrap(saved(take, 0)?.sections.first?.from), 90)
        try await stop()
    }

    func testEachLaptopHasItsOwnAndOnePressCanAddToAll() async throws {
        let take = try await record()
        let one = fleet.tiles[0], two = fleet.tiles[1], third = fleet.tiles[2], now = LabTakeClock.hostNow()
        XCTAssertEqual(fleet.sectionRows(on: one, surface: surface).map(\.title), ["Add to all recordings"])
        fleet.addSection(on: one, surface: surface, now: now + 1)
        fleet.finishSectionNaming()
        XCTAssertNil(saved(take, 1), "the button adds to the one being looked at")
        fleet.addSection(on: third, surface: surface, now: now + 2)
        XCTAssertNil(saved(take, 2))

        fleet.addSection(on: two, everywhere: true, surface: surface, now: now + 11)
        XCTAssertEqual(fleet.sectionNaming?.refs.map(\.device), ["d2", "d1"])
        XCTAssertEqual(fleet.sectionNaming?.placeholder, "Section 1", "the looked-at one's default")
        name("Pay")
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Section 1", "Pay"])
        XCTAssertEqual(saved(take, 1)?.sections.map(\.name), ["Pay"])
        XCTAssertNil(saved(take, 2))

        // Rename and remove are one laptop's.
        fleet.renameSection(try XCTUnwrap(fleet.sectionRuns["d2"]?.sections.first?.id), on: two, surface: surface)
        name("Pay by card")
        XCTAssertEqual(saved(take, 0)?.sections.last?.name, "Pay")
        fleet.removeSection(try XCTUnwrap(fleet.sectionRuns["d2"]?.sections.first?.id), on: two)
        XCTAssertNil(saved(take, 1), "its only section went, and the file with it")
        XCTAssertEqual(saved(take, 0)?.sections.count, 2)
        try await stop()

        let second = try await record()
        XCTAssertNotEqual(take, second)
        XCTAssertTrue(fleet.sectionRuns.isEmpty, "a new recording begins with none")
        try await stop()
        XCTAssertEqual(saved(take, 0)?.sections.count, 2)
    }

    func testTheMenuRenamesAndRemovesAfterAsking() async throws {
        let take = try await record(["d1"])
        let one = fleet.tiles[0], now = LabTakeClock.hostNow()
        fleet.addSection(on: one, surface: surface, now: now + 1)
        name("Find")
        fleet.addSection(on: one, surface: surface, now: now + 8)
        name("Add")
        let rows = fleet.sectionRows(on: one, surface: surface)
        XCTAssertEqual(rows.map(\.title), ["Find", "Add"])
        XCTAssertEqual(rows.first?.heading, "This recording")
        let page = try XCTUnwrap(rows.last?.page?())
        XCTAssertEqual(page.map(\.title), ["Rename", "Remove\u{2026}"])
        page[0].action()
        XCTAssertEqual(fleet.sectionNaming?.draft, "Add")
        fleet.finishSectionNaming()
        let ask = try XCTUnwrap(page[1].page?())
        XCTAssertEqual(ask.map(\.title), ["Its time goes to the section before it.", "Remove section"])
        XCTAssertTrue(ask[1].destructive)
        XCTAssertEqual(saved(take, 0)?.sections.count, 2, "asking removes nothing")
        ask[1].action()
        XCTAssertEqual(saved(take, 0)?.sections.map(\.name), ["Find"])
        try await stop()
    }

    /// In full screen with control on, the name card takes the keyboard from the tester. That must neither leave full
    /// screen nor leave the keys with the tester, and they get it back afterwards.
    func testNamingInFullScreenControlKeepsFullScreenAndTheKeys() async throws {
        _ = try await record(["d1"])
        let one = fleet.tiles[0]
        one.inControl = true
        var left = false
        let size = CGSize(width: 1200, height: 800)
        let view = LabFullScreenView(frame: CGRect(origin: .zero, size: size), safeTop: 0, tile: one, model: fleet, exit: { left = true })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.capture.isKey = { _ in true }   // never shown, so never key
        view.attach()
        XCTAssertTrue(view.capture.isCaptured)

        LabMenus.shared.show(name: "Section name", content: .view { AnyView(Text("name")) }, from: .zero, of: view)
        XCTAssertFalse(view.capture.isCaptured, "nothing typed reaches the laptop")
        XCTAssertFalse(window.firstResponder === view.capture)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(left, "full screen stays")

        LabMenus.shared.close()
        XCTAssertTrue(view.capture.isCaptured, "and the keys go back")
        view.tearDown()
        window.contentView = nil
        one.inControl = false
        try await stop()
    }

    func testEscapeIsToldApartFromClosing() {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        LabMenus.shared.show(name: "x", content: .view { AnyView(Text("x")) }, from: .zero, of: view)
        LabMenus.shared.close()
        XCTAssertFalse(LabMenus.shared.escaped)
        LabMenus.shared.show(name: "x", content: .view { AnyView(Text("x")) }, from: .zero, of: view)
        LabMenus.shared.key(code: 53, characters: "\u{1b}")
        XCTAssertNil(LabMenus.shared.open)
        XCTAssertTrue(LabMenus.shared.escaped)
        LabMenus.shared.show(name: "x", content: .view { AnyView(Text("x")) }, from: .zero, of: view)
        XCTAssertFalse(LabMenus.shared.escaped)
        LabMenus.shared.close()
    }
}

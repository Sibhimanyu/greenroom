//
//  RoomSaidAsItIsTests.swift
//  GreenroomTests
//
//  What is said is what is so: sizes, "Mute everyone", the order kept, the toolbar's width, one row for one change,
//  and "Link copied". Throwaway folders only.
//

import XCTest

@MainActor final class RoomFreedSizeTests: XCTestCase {
    private final class Door: RoomDeleteDoor {
        var gone: [URL] = []
        var freed: Int64 = 0
        var clip: URL?
        private let asked = Asked()
        var askedOnMain: Bool { asked.onMain }
        var timesAsked: Int { asked.times }
        lazy var clipFiles: @Sendable (URL) -> [URL] = { [asked, clip] take in
            asked.note()
            return take.lastPathComponent == "one.mp4" ? clip.map { [$0] } ?? [] : []
        }
        func use(of folder: URL) -> RoomFolderUse { RoomFolderUse() }
        func hasCloudCopy(_ folder: String) -> Bool { false }
        func trash(folder: URL) { take(folder) }
        func trash(files: [URL]) { files.forEach(take) }
        private func take(_ url: URL) {
            gone.append(url)
            freed += RoomFreedSizeTests.size(url)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var times = 0
        private(set) var onMain = false
        func note() { lock.withLock { times += 1; if Thread.isMainThread { onMain = true } } }
    }

    nonisolated static func size(_ url: URL) -> Int64 {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { return 0 }
        guard directory.boolValue else {
            return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        }
        return ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
            .reduce(0) { $0 + size(url.appendingPathComponent($1)) }
    }

    private var root: URL!
    private let door = Door()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RoomFreedSizeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    @discardableResult private func write(_ path: String, _ bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    private func list() async -> RoomRecordingList {
        let list = RoomRecordingList(roots: { [root] in [root!] }, isRecording: { $0.pathExtension == "mp4" })
        list.refresh()
        while !list.isRead { await Task.yield() }
        return list
    }

    private func rows(_ list: RoomRecordingList) -> [RoomRecording] {
        list.recordings.map { RoomRecording(id: $0.id, name: $0.file.lastPathComponent, when: "") }
    }

    /// A folder of its own goes whole: a short video with long layers frees more than a longer video alone.
    func testTheSizeIsWhatDeleteWouldFree() async throws {
        try write("Long/long.mp4", 5_000)
        try write("Short/short.mp4", 1_000)
        try write("Short/short layers/camera.mov", 9_000)
        try write("Short/short voices/a.m4a", 2_000)
        let list = await list()
        let sizes = RoomFreedSizes(list: list, door: door)
        _ = sizes.sorted(rows(list))
        await sizes.settled()
        let sorted = sizes.sorted(rows(list))
        XCTAssertEqual(sorted.map(\.name), ["short.mp4", "long.mp4"])
        XCTAssertEqual(sorted.map(\.size), [12_000, 5_000].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) })
    }

    /// Beside others, only its own files count, and it is what Delete then takes.
    func testOneOfSeveralCountsOnlyItsOwnAndAgreesWithDelete() async throws {
        try write("Hall/one.mp4", 1_000)
        try write("Hall/one layers/camera.mov", 3_000)
        try write("Hall/one.chat.json", 10)
        try write("Hall/two.mp4", 2_000)
        try write("Hall/two layers/camera.mov", 70_000)
        door.clip = try write("Hall/Clips/cut.mp4", 500)
        let list = await list()
        let one = try XCTUnwrap(list.recordings.first { $0.file.lastPathComponent == "one.mp4" })
        let sizes = RoomFreedSizes(list: list, door: door)
        _ = sizes.sorted(rows(list))
        await sizes.settled()
        XCTAssertEqual(sizes.bytes?[one.id], 4_510)
        let sender = RoomSender { RoomSendStandIn() }
        let deleter = RoomRecordingDeleter(list: list, sender: sender, door: door)
        var yes: (() -> Void)?
        deleter.page = .init(ask: { yes = $1 })
        deleter.ask(one.id)
        try XCTUnwrap(yes)()
        XCTAssertEqual(door.freed, 4_510)
    }

    func testNothingIsWorkedOutUntilSortedBySizeNorOnTheMainThread() async throws {
        try write("Hall/one.mp4", 1_000)
        try write("Hall/two.mp4", 2_000)
        let list = await list()
        let sizes = RoomFreedSizes(list: list, door: door)
        sizes.outdated()
        sizes.readAgain()
        await sizes.settled()
        XCTAssertEqual(door.timesAsked, 0, "not sorted by size")
        _ = sizes.sorted(rows(list))
        await sizes.settled()
        let once = door.timesAsked
        XCTAssertGreaterThan(once, 0)
        XCTAssertFalse(door.askedOnMain)
        _ = sizes.sorted(rows(list))
        await sizes.settled()
        XCTAssertEqual(door.timesAsked, once, "once until something changes")
        // Watch and back: the old sizes stand while they are worked out again.
        sizes.outdated()
        sizes.readAgain()
        XCTAssertNotNil(sizes.bytes)
        await sizes.settled()
        XCTAssertEqual(door.timesAsked, 2 * once)
        sizes.drop()
        sizes.outdated()
        sizes.readAgain()
        await sizes.settled()
        XCTAssertEqual(door.timesAsked, 2 * once)
    }
}

final class RoomSaidAsItIsTests: XCTestCase {
    func testMuteEveryoneCountsOnlyThoseWhoAreHeard() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.callMutable = true
        func guest(_ id: String, micOn: Bool) -> RoomPerson {
            RoomPerson(id: id, name: id, tint: .oat, place: "Participant", isRemote: true, micOn: micOn, menu: [.mute, .remove])
        }
        // Their sound was never connected: no "muted", and nothing to hear either.
        m.people = [guest("zoom:1", micOn: false), guest("zoom:2", micOn: true)]
        XCTAssertEqual(m.mutable, ["zoom:2"])
        XCTAssertFalse(m.offersMuteEveryone)
        m.people.append(guest("direct:a", micOn: true))
        XCTAssertEqual(m.mutable, ["zoom:2", "direct:a"])
    }

    func testSortedBySizeLastsUntilRecordingsIsLeft() {
        XCTAssertTrue(RoomShownRules.keepsLargestFirst(.recordings))
        XCTAssertTrue(RoomShownRules.keepsLargestFirst(.watch), "looking at one is not leaving")
        XCTAssertFalse(RoomShownRules.keepsLargestFirst(.rooms))
        XCTAssertFalse(RoomShownRules.keepsLargestFirst(.room))
    }

    func testTheToolbarsRuleMeasuresTheArrowAsItIsDrawn() {
        XCTAssertEqual(RoomPillRules.arrow, 28)
    }

    func testLinkCopiedIsSaidOnlyWhenOneWas() {
        var copied: [String] = []
        XCTAssertEqual(RoomShownRules.copyLink("https://example.com/s/1", copy: { copied.append($0) }), "Link copied")
        XCTAssertEqual(RoomShownRules.copyLink(nil, copy: { copied.append($0) }), "The link is off")
        XCTAssertEqual(copied, ["https://example.com/s/1"])
    }

    func testAPercentMakesOnlyItsOwnRowAgain() {
        let files = (1...40).map { URL(fileURLWithPath: "/nowhere/\($0)/talk.mp4") }
        var facts = RoomRecordingFacts()
        var cache = RoomRowsCache()
        var made = 0
        func row(_ id: String) -> RoomRowsCache.Row {
            made += 1
            let place = facts.places[URL(fileURLWithPath: id)]?.words ?? ""
            return .init(row: RoomRecording(id: id, name: "Talk", when: "", place: place), folder: nil)
        }
        func rows() -> [RoomRowsCache.Row] {
            cache.rows(of: nil, rooms: [], day: .distantPast, all: { files.map { row($0.path) } }, one: row)
        }
        _ = rows()
        XCTAssertEqual(made, 40)
        var last = facts
        for percent in 1...10 {
            facts.places[files[3]] = .copying(percent: percent)
            cache.changed(last, facts)
            last = facts
            XCTAssertEqual(rows()[3].row.place, "Uploading, \(percent)%")
        }
        XCTAssertEqual(made, 50, "one row for each percent")
        cache.changed(last, facts)
        _ = rows()
        XCTAssertEqual(made, 50, "nothing changed")
    }
}

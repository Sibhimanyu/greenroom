//
//  LabWordsTests.swift
//
//  Every row of docs/specs/lab-words.md, against what the Mac says. A row added there fails here until the Mac says it.
//
import XCTest

final class LabWordsTests: XCTestCase {
    private func table() throws -> [String: String] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/specs/lab-words.md")
        var rows: [String: String] = [:]
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard line.hasPrefix("|"), cells.count == 2, cells[0] != "key", !cells[0].hasPrefix("---") else { continue }
            rows[cells[0]] = cells[1]
        }
        return rows
    }

    func testEveryRowIsWhatTheMacSays() throws {
        let name = "{name}"
        let mine: [String: String] = [
            "asleep": LabWords.asleep(name) + ".",
            "locked": LabWords.locked(name),
            "screen_off": LabWords.screenOff(name),
            "on_battery": LabWords.onBattery,
            "waking": LabWords.waking(name, "trying"),
            "wake_failed": LabWords.waking(name, "failed"),
            "windows_reach": LabWords.windowsReach,
            "unsigned_update": LabWords.unsignedUpdate,
            "lost": LabLiveRecordRules.lost(name, asleep: false, lostAt: nil),
            "not_heard": LabLiveRecordRules.check,
            "permissions": LabPlatformCopy.needs(missing: ["screen", "mic"]) + ".",
            "low_disk": LabWords.lowDisk(name, freeBytes: 8.4e9),
            "battery_low": LabAdminRules.problem("battery", laptop: name),
            "disk_full": LabAdminRules.problem("disk", laptop: name),
            "ends_in_10": LabWords.endsSoon(name, minutes: 10),
            "ends_in_2": LabWords.endsSoon(name, minutes: 2),
            "waiting_one": LabWords.waitingUpload(LabWaiting(count: 1, bytes: 1.4e9)),
            "waiting_many": LabWords.waitingUpload(LabWaiting(count: 3, bytes: 12e9)),
            "permission_screen": LabWords.permission("screen"),
            "permission_camera": LabWords.permission("camera"),
            "permission_mic": LabWords.permission("mic"),
            "permission_accessibility": LabWords.permission("accessibility"),
            "permission_input": LabWords.permission("input"),
        ]
        let table = try table()
        XCTAssertEqual(Set(table.keys), Set(mine.keys))
        for (key, words) in table { XCTAssertEqual(mine[key], words, key) }
    }

    func testAStartThatIsRefusedNamesTheLaptopsAsTheWebsiteDoes() {
        XCTAssertEqual(LabLabsClient.startWords(code: "busy", names: ["Lab-01"]), "Lab-01 is in another session.")
        XCTAssertEqual(LabLabsClient.startWords(code: "busy", names: ["A", "B"]), "A and B are in another session.")
        XCTAssertEqual(LabLabsClient.startWords(code: "asleep", names: ["Lab-01"]), "Lab-01 is asleep. Open its lid or press a key.")
        XCTAssertEqual(LabLabsClient.startWords(code: "asleep", names: ["A", "B"]), "A and B are asleep. Open their lids or press a key on each.")
        XCTAssertEqual(LabLabsClient.startWords(code: "offline", names: ["Lab-01"]), "Lab-01 has not been heard. Check that it is awake and has internet.")
        XCTAssertEqual(LabLabsClient.startWords(code: "offline", names: ["A", "B", "C"]), "A, B and C have not been heard. Check that they are awake and have internet.")
        XCTAssertNil(LabLabsClient.startWords(code: "busy", names: []))
        func said(_ json: String) -> String? {
            LabLabsClient.startRefusal(status: 409, data: Data(json.utf8), names: ["b": "Lab-02"]).errorDescription
        }
        XCTAssertEqual(said(#"{"error":"A laptop is in another session.","code":"busy","laptops":["b"]}"#), "Lab-02 is in another session.")
        XCTAssertEqual(said(#"{"error":"No such lab.","code":"not_found"}"#), "No such lab.")
        XCTAssertEqual(said(#"{"error":"Labs need a company account.","code":"labs_domain"}"#), "Labs need a company account.")
        XCTAssertEqual(said(#"{"error":"At most 10 laptops."}"#), "At most 10 laptops.")
        XCTAssertEqual(said(#"{}"#), "Couldn\u{2019}t start the session.")
    }

    func testWhatStopsStart() {
        let why = { LabLaptopsRules.startProblem(chosen: $0, name: $1, website: $2) }
        XCTAssertEqual(why(0, "", ""), "Choose at least one laptop.")
        XCTAssertEqual(why(11, "", ""), "At most 10 laptops.")
        XCTAssertEqual(why(1, " ", ""), "Give the session a name.")
        XCTAssertEqual(why(1, "a", "ftp://x.org"), LabLaptopsRules.badWebsite)
        XCTAssertEqual(why(1, "a", "http://me:pw@x.org"), LabLaptopsRules.badWebsite)
        XCTAssertNil(why(1, "a", "shop.example.com"))
        XCTAssertNil(why(1, "a", ""))
    }

    func testALaptopsPageSaysHowItCanBeReached() throws {
        var lap = LabAdminLaptopInfo(laptop: "a", name: "Lab-01", online: true, state: "free")
        lap.screenOff = true; lap.onBattery = true; lap.canWake = true; lap.stayOnline = true
        var page = LabAdminRules.laptopPage(LabAdminLaptopPageData(laptop: lap), now: 0)
        XCTAssertEqual(page.states, [LabWords.screenOff("Lab-01"), LabWords.onBattery])
        XCTAssertTrue(page.wakeScreen)
        XCTAssertTrue(page.tryWake)
        XCTAssertEqual(page.stayOnline, true)
        XCTAssertEqual(page.windows, "")
        lap.os = "Windows 11"; lap.waking = "trying"
        page = LabAdminRules.laptopPage(LabAdminLaptopPageData(laptop: lap), now: 0)
        XCTAssertFalse(page.wakeScreen)
        XCTAssertFalse(page.tryWake)
        XCTAssertEqual(page.waking, "Trying to wake Lab-01\u{2026}")
        XCTAssertEqual(page.windows, LabWords.windowsReach)
    }
}

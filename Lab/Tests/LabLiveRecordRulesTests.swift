//
//  LabLiveRecordRulesTests.swift
//
//  Recording in a lab's session: the button and what is said, and the words held to the website's own files.
//
import XCTest

final class LabLiveRecordRulesTests: XCTestCase {
    private func laptop(_ state: String = "off", asked: Double? = nil, since: Double? = nil, problem: String? = nil,
                        connected: Bool = true, free: Double? = nil, name: String = "Lab-01", id: String = "a") -> LabLiveLaptop {
        var json: [String: Any] = ["laptop": id, "name": name, "connected": connected, "tester": "Tester 3", "finishing": ""]
        var rec: [String: Any] = ["state": state]
        if let asked { rec["asked"] = asked }
        if let since { rec["since"] = since }
        if let problem { rec["problem"] = problem }
        json["rec"] = rec
        if let free { json["freeBytes"] = free }
        return try! JSONDecoder().decode(LabLiveLaptop.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testWhatEndingTheSessionSays() {
        let crew = [("me@example.com", ""), ("grace@example.com", "Grace"), ("lin@example.com", "")]
            .map { LabLiveCrew(email: $0.0, name: $0.1, role: .moderator) }
        func words(_ laptops: [LabLiveLaptop]) -> [String] {
            LabLiveRecordRules.endWords(LabLiveSnapshot(session: "s", place: "p", lab: "Lab", name: "n", website: nil, started: 0,
                                                        you: .init(email: "me@example.com", role: .host), host: .init(email: "me@example.com", name: "Me"),
                                                        crew: crew, laptops: laptops, left: nil))
        }
        XCTAssertEqual(words([laptop("on", since: 1), laptop("on", since: 1, name: "Lab-02", id: "b")]),
                       ["Both recordings are stopped and saved: Tester 3 on Lab-01 and Tester 3 on Lab-02.",
                        "Then they upload to the host\u{2019}s WorkDrive.", "Grace and lin are disconnected."])
        XCTAssertEqual(words([laptop()]).first, "Nothing is being recorded now.")
    }

    func testTheButtonFollowsTheServer() {
        let off = LabLiveRecordRules.button(laptop(), now: 0)
        XCTAssertEqual(off, LabLiveRecordButton(words: "Record"))
        XCTAssertEqual(LabLiveRecordRules.button(laptop("starting", asked: 1000), now: 2000).words, "Starting\u{2026}")
        let late = LabLiveRecordRules.button(laptop("starting", asked: 1000), now: 21000)
        XCTAssertEqual(late.words, "Cancel recording")
        XCTAssertFalse(late.on)
        XCTAssertTrue(late.cancel)
        XCTAssertTrue(LabLiveRecordRules.button(laptop("on", since: 1), now: 2).stop)
        XCTAssertTrue(LabLiveRecordRules.button(laptop("stopping"), now: 0).disabled)
        let lost = LabLiveRecordRules.button(laptop(connected: false), now: 0)
        XCTAssertTrue(lost.disabled)
        XCTAssertEqual(lost.why, "Lab-01 has not been heard. Check that it is awake and has internet.")
    }

    func testWhatIsWrongIsSaidMostPressingFirst() {
        XCTAssertNil(LabLiveRecordRules.notice(laptop(), now: 0))
        XCTAssertEqual(LabLiveRecordRules.notice(laptop("starting", asked: 0, free: 8.4e9), now: 20000), "Not recording: Lab-01 has not answered")
        XCTAssertEqual(LabLiveRecordRules.notice(laptop(problem: "disk", free: 8e9), now: 0),
                       "The recording on Lab-01 stopped or did not start: its disk is nearly full.")
        XCTAssertEqual(LabLiveRecordRules.notice(laptop(free: 8.4e9), now: 0), "Lab-01 has 8 GB left.")
        XCTAssertEqual(LabLiveRecordRules.lowDisk("Lab-01", freeBytes: 5e8), "Lab-01 has under 1 GB left.")
    }

    func testTheClockAndRecordingBoth() {
        XCTAssertEqual(LabLiveRecordRules.chip(laptop("on", since: 1000), now: 253_000), "Recording 4:12")
        XCTAssertNil(LabLiveRecordRules.chip(laptop(), now: 0))
        XCTAssertNil(LabLiveRecordRules.recordAll([laptop()], now: 0))
        XCTAssertEqual(LabLiveRecordRules.recordAll([laptop(), laptop(id: "b")], now: 0)?.words, "Record both")
        XCTAssertEqual(LabLiveRecordRules.recordAll([laptop(), laptop(id: "b"), laptop(id: "c")], now: 0)?.words, "Record all 3")
    }

    func testAnUploadSaysWhatTheServerSaid() {
        func take(_ upload: [String: Any]) -> LabLiveTake {
            let json: [String: Any] = ["take": 1, "laptop": "a", "laptopName": "Lab-01", "owner": ["email": "me@example.com", "name": "Asha"], "upload": upload]
            return try! JSONDecoder().decode(LabLiveTake.self, from: JSONSerialization.data(withJSONObject: json))
        }
        func words(_ u: [String: Any], me: String = "me@example.com") -> String { LabLiveRecordRules.upload(take(u), me: me).words }
        XCTAssertEqual(words(["state": "uploading", "percent": 40]), "Uploading 40%")
        XCTAssertEqual(words(["state": "done"], me: "x@example.com"), "Uploaded to Asha\u{2019}s WorkDrive")
        XCTAssertEqual(words(["state": "problem", "why": "permission"]), "Allow uploads. It stays on Lab-01 until then.")
        XCTAssertEqual(LabLiveRecordRules.upload(take(["state": "problem", "why": "permission"]), me: "me@example.com").need, "permission")
        XCTAssertEqual(LabLiveRecordRules.upload(take(["state": "problem", "why": "permission"]), me: "x@example.com").need, "")
    }

    /// The website says these in its own files; the Mac says the same.
    func testTheWordsAreTheWebsites() throws {
        let web = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../server/lab/web").standardized
        let rules = try String(contentsOf: web.appendingPathComponent("live/live-rules.js"), encoding: .utf8)
        for words in ["Not recording: ", " has not answered", "Cancel recording", "Starting\u{2026}", "Saving\u{2026}", "Stop recording",
                      "Check that it is awake and has internet.", "its disk is nearly full", "the laptop did not answer",
                      "stopped or did not start: ", " GB left", "Record both", "Record all ", "not begun to record",
                      "Its recording stops and is saved when it is back.", "Nothing is being recorded now."] {
            XCTAssertTrue(rules.contains(words), words)
        }
        let upload = try String(contentsOf: web.appendingPathComponent("upload-words.js"), encoding: .utf8)
        for words in ["Connect WorkDrive again", "Allow uploads", "was removed from the lab", "Wake it and the upload starts.", "Upload paused",
                      "The upload did not finish", "Getting ready on ", "The upload starts by itself."] {
            XCTAssertTrue(upload.contains(words), words)
        }
        let start = try String(contentsOf: web.appendingPathComponent("live/live-start.js"), encoding: .utf8)
        for missing in [LabLiveRecordRules.needs(workdrive: false, uploads: nil), LabLiveRecordRules.needs(workdrive: true, uploads: false)] {
            XCTAssertTrue(start.contains(try XCTUnwrap(missing)))
        }
    }
}

//
//  UpcomingRulesTests.swift
//  GreenroomTests
//
//  One Upcoming on the Mac (docs/specs/upcoming.md U13 to U16): which service items become Stage rows, and how My Meetings
//  interleaves them with the Zoom meetings by time.
//
import XCTest

final class UpcomingRulesTests: XCTestCase {
    typealias Meeting = ZoomServerToServerClient.ScheduledMeeting
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func meeting(_ id: Int64, _ at: TimeInterval?, topic: String = "M") -> ScheduledEntry {
        .meeting(Meeting(id: id, topic: topic, startTime: at.map { t0.addingTimeInterval($0) }, isRecurring: false, joinURL: "https://zoom.us/j/\(id)"))
    }
    private func stage(_ id: String, _ at: TimeInterval, zoom: String? = nil) -> UpcomingRules.StageRow {
        .init(id: id, title: "S\(id)", start: t0.addingTimeInterval(at), zoomMeetingId: zoom, relation: "owner")
    }

    func testDecodeKeepsOwnedAndHostedSessionsOnly() throws {
        let json = """
        {"items":[
         {"kind":"session","relation":"owner","id":"1","title":"Mine","start":1800000100000,"state":"scheduled"},
         {"kind":"session","relation":"hosting","id":"2","title":"Host","start":1800000200000,"state":"live"},
         {"kind":"session","relation":"invited","id":"3","title":"Crew","start":1800000300000,"state":"scheduled"},
         {"kind":"zoom","id":"zoom-9","title":"Z","start":1800000400000,"zoomMeetingId":"9"},
         {"kind":"session","relation":"owner","id":"4","title":"Ended","start":1800000500000,"state":"ended"}],
         "zoom":{"status":"ok"}}
        """
        let rows = try XCTUnwrap(UpcomingRules.decode(Data(json.utf8)))
        XCTAssertEqual(rows.map(\.id), ["1", "2"])
        XCTAssertEqual(rows[0].start, Date(timeIntervalSince1970: 1_800_000_100))
        XCTAssertNil(UpcomingRules.decode(Data("[]".utf8)))
    }

    func testInterleavesByTimeWithRoomFirstAndUntimedLast() {
        let room = ScheduledEntry.personalRoom(ZoomPersonalRoom(number: 3542471135, joinURL: "https://zoom.us/j/3542471135", hostName: "J"))
        let rows = UpcomingRules.rows(entries: [meeting(1, 300), room, meeting(2, nil), meeting(3, 100)], stage: [stage("a", 200), stage("b", 50)])
        XCTAssertEqual(rows.map(\.id), ["personal-room", "stage-b", "meeting-3", "stage-a", "meeting-1", "meeting-2"])
    }

    func testStageLinkedToAListedMeetingIsOneRow() {
        let rows = UpcomingRules.rows(entries: [meeting(7, 100)], stage: [stage("a", 90, zoom: "7"), stage("b", 120, zoom: "8")])
        XCTAssertEqual(rows.map(\.id), ["meeting-7", "stage-b"])
    }

    func testSignedOutListIsJustTheMeetings() {
        XCTAssertEqual(UpcomingRules.rows(entries: [meeting(1, 10), meeting(2, 5)], stage: []).map(\.id), ["meeting-2", "meeting-1"])
    }

    func testRowsAreTaggedStageOrMeetingZoomAndALinkedMeetingCarriesTheTag() {
        var m = stage("a", 0, zoom: "7"); m.mode = "meeting"
        XCTAssertTrue(UpcomingRules.label(stage("b", 0)).hasPrefix("Stage \u{2014} "))
        XCTAssertTrue(UpcomingRules.label(m).hasPrefix("Meeting \u{00B7} Zoom \u{2014} "))
        XCTAssertEqual(UpcomingRules.meetingTag("7", stage: [m]), "Meeting \u{00B7} Zoom")
        XCTAssertEqual(UpcomingRules.meetingTag("8", stage: [m]), "")
    }
}

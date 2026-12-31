//
//  RoomShortPageTests.swift
//
//  Room settings' short pages: one row per question, no row with nothing to choose, and the tiles' rows.
//

import XCTest

final class RoomShortPageTests: XCTestCase {
    private func page(cameras: [String] = [], mics: [String] = []) -> RoomSetupPage {
        var page = RoomSetupPage(room: SavedRoom(name: "Weekly class"))
        page.cameras = cameras.map { RoomDeviceChoice(id: $0, name: $0) }
        page.mics = mics.map { RoomDeviceChoice(id: $0, name: $0) }
        return page
    }

    func testEveryQuestionHasOneRow() {
        var full = page(cameras: ["a", "b"], mics: ["m", "n"])
        full.extraMics = [RoomDeviceChoice(id: "n", name: "n")]
        full.secondCamera = RoomSecondCamera(chosen: "b", name: "b", isThere: true)
        XCTAssertEqual(RoomSetupRules.youRows(full), [.camera, .secondCamera, .callView, .mic, .alsoRecord, .background])
    }

    func testNothingToChooseBetweenIsNoRow() {
        XCTAssertEqual(RoomSetupRules.youRows(page(cameras: ["a"], mics: ["m"])), [.secondCamera, .background])
        XCTAssertEqual(RoomSetupRules.youRows(page()), [.background])
    }

    func testADeviceKeptButNotHereStillHasItsRow() {
        var value = page(cameras: ["a"], mics: ["m"])
        value.room.cameraUID = "gone"
        value.room.micUID = "gone"
        XCTAssertEqual(RoomSetupRules.youRows(value), [.camera, .secondCamera, .mic, .background])
        value.room.cameraUID = "a"
        value.room.micUID = ""
        XCTAssertEqual(RoomSetupRules.youRows(value), [.secondCamera, .background])
    }

    func testAnswers() {
        let list = [RoomDeviceChoice(id: "a", name: "Brio")]
        XCTAssertEqual(RoomSetupRules.deviceAnswer(nil, list, away: []), RoomSetupRules.same)
        XCTAssertEqual(RoomSetupRules.deviceAnswer("", list, away: []), RoomSetupRules.macs)
        XCTAssertEqual(RoomSetupRules.deviceAnswer("a", list, away: []), "Brio")
        XCTAssertEqual(RoomSetupRules.deviceAnswer("p", list, away: [RoomDeviceChoice(id: "p", name: "Desk phone")]),
                       "Waiting for Desk phone")
        XCTAssertEqual(RoomSetupRules.alsoRecordAnswer(list), "Nothing")
    }

    func testCountDownSegments() {
        XCTAssertEqual(RoomSetupRules.countdownSeconds(3).map(RoomSetupRules.countdownSegment), ["Off", "3 s", "5 s", "10 s"])
        XCTAssertEqual(RoomSetupRules.countdownSeconds(7), [0, 3, 5, 7, 10])
    }

    func testTilesGoThreeOrFourToARow() {
        XCTAssertEqual([2, 3, 4, 5, 6, 7, 9].map(RoomsTileRules.columns), [3, 3, 4, 3, 3, 4, 4])
        XCTAssertEqual(RoomsTileRules.rows(7, columns: 4), [0..<4, 4..<7])
        XCTAssertEqual(RoomsTileRules.rows(0, columns: 4), [])
    }
}

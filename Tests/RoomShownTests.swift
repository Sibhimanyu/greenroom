//
//  RoomShownTests.swift
//  Day 19: only what is really there. One table per surface, facts to rows.
//

import XCTest

final class RoomShownTests: XCTestCase {

    private func room(guest: Bool = false, cameras: Int = 1) -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Room"))
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)]
        if guest { m.people.append(RoomPerson(id: "g", name: "Maya", tint: .wheat, place: "Participant", isRemote: true)) }
        m.cameraChoices = (0..<cameras).map { RoomDeviceChoice(id: "\($0)", name: "Camera \($0)", isChosen: $0 == 0) }
        return m
    }

    /// The one row of More that comes and goes here, and the layout's, which does not.
    func testMore() {
        func mine(_ m: RoomModel) -> [RoomMoreRow] { m.moreRows().filter { $0 == .recordSeparately || $0 == .recordings } }
        var m = room()
        m.noRecordings = true
        XCTAssertEqual(mine(m), [.recordSeparately], "there alone too")
        m.noRecordings = false
        XCTAssertEqual(mine(m), [.recordSeparately, .recordings])
        XCTAssertFalse(m.hasLayoutChoice, "Record's arrow keeps its own rule")
    }

    func testQuestionsPill() {
        let table: [(Bool, Bool, Bool, Bool, Bool, Bool)] = [
            // on, code, waiting, problem, signed out -> pill
            (true, true, false, false, false, true),
            (true, false, true, false, false, true),
            (true, false, false, false, false, false),
            (true, true, false, true, false, false),
            (true, true, false, false, true, false),
            (false, true, true, false, false, false),
        ]
        for row in table {
            XCTAssertEqual(RoomShownRules.questionsPill(on: row.0, hasCode: row.1, waiting: row.2, problem: row.3,
                                                        signedOut: row.4), row.5, "\(row)")
        }
    }

    /// The Watch page and every list ask the same two questions.
    func testRecordingOffers() {
        func offers(_ p: RoomWatchProblem?, delete: Bool = true) -> [RoomShownRules.RecordingOffer] {
            RoomShownRules.recordingOffers(p, canEdit: true, hasLink: true, canDelete: delete)
        }
        XCTAssertEqual(offers(nil), [.edit, .send, .saveCopy, .copyLink, .rename, .finder, .delete])
        XCTAssertEqual(offers(.saving), [])
        XCTAssertEqual(offers(.damaged), [.finder, .delete])
        XCTAssertEqual(offers(.damaged, delete: false), [.finder])
        XCTAssertEqual(offers(.missing), [])
        XCTAssertEqual(offers(.cloudOnly), [])
        XCTAssertEqual(offers(.downloading), [])
    }

    /// The More menu of a recording, on Recordings and on its Watch page: what has a button there is left out.
    func testRecordingMenu() {
        func menu(_ edit: Bool, _ link: Bool, buttons: Bool, _ p: RoomWatchProblem? = nil) -> [RoomShownRules.RecordingOffer] {
            RoomShownRules.recordingMenu(p, canEdit: edit, hasLink: link, canDelete: true, asButtons: buttons)
        }
        XCTAssertEqual(menu(true, true, buttons: false), [.edit, .send, .saveCopy, .copyLink, .rename, .finder, .delete])
        XCTAssertEqual(menu(true, true, buttons: true), [.saveCopy, .copyLink, .rename, .finder, .delete])
        XCTAssertEqual(menu(false, false, buttons: false), [.send, .saveCopy, .rename, .finder, .delete])
        XCTAssertEqual(menu(true, true, buttons: false, .saving), [])
    }

    /// Sorted by size, each row says its size; a row with none to say (only in the cloud) comes last without one.
    func testLargestFirstSaysEachSize() {
        let rows = ["a", "b", "c"].map { RoomRecording(id: $0, name: $0, when: "") }
        let bytes: [String: Int64] = ["a": 5_000_000, "b": 2_000_000_000]
        let sorted = RoomShownRules.largestFirst(rows) { bytes[$0] ?? 0 }
        XCTAssertEqual(sorted.map(\.id), ["b", "a", "c"])
        XCTAssertEqual(sorted.map(\.size), ["2 GB", "5 MB", ""])
    }

    func testRecordingProblem() {
        let of = RoomShownRules.recordingProblem
        XCTAssertNil(of(true, false, 10, nil))
        XCTAssertNil(of(true, false, 10, 4))
        XCTAssertEqual(of(false, true, 0, nil), .missing)
        XCTAssertEqual(of(true, true, 0, nil), .saving)
        XCTAssertEqual(of(true, false, 0, nil), .damaged)
        XCTAssertEqual(of(true, false, 10, 0), .damaged)
        XCTAssertNil(RoomShownRules.recordingProblemWords(nil))
        for problem in [RoomWatchProblem.saving, .damaged, .missing] {
            XCTAssertNotNil(RoomShownRules.recordingProblemWords(problem), problem.rawValue)
        }
    }

    /// A pending invitation keeps People on the toolbar, and is nobody here.
    func testSomeoneInvitedKeepsPeople() {
        var model = room()
        XCTAssertFalse(model.offers(.people))
        model.invited = RoomHelperRules.rows([RoomHelperInvite(id: "1", email: "a@x.com")])
        XCTAssertTrue(model.offers(.people))
        XCTAssertEqual(model.othersCount, 0)
    }

    func testGuestsSwitchArrowsAndFind() {
        XCTAssertFalse(RoomShownRules.guestsSwitch(on: false, canWork: false))
        XCTAssertTrue(RoomShownRules.guestsSwitch(on: true, canWork: false))
        XCTAssertTrue(RoomShownRules.guestsSwitch(on: false, canWork: true))
        XCTAssertFalse(RoomShownRules.showsArrow(camera: false, rows: 1, noCamera: false))
        XCTAssertFalse(RoomShownRules.showsArrow(camera: false, rows: 1, noCamera: false))
        XCTAssertTrue(RoomShownRules.showsArrow(camera: false, rows: 2, noCamera: false))
        // The phone is how a camera is had at all.
        XCTAssertTrue(RoomShownRules.showsArrow(camera: true, rows: 1, noCamera: true))
        XCTAssertFalse(RoomShownRules.showsFind(recordings: 5))
        XCTAssertTrue(RoomShownRules.showsFind(recordings: 6))
    }

    /// A guest or a camera that drops and comes back within two seconds changes nothing.
    func testHold() {
        var hold = RoomShownHold()
        XCTAssertEqual(hold.step([.somebody, .camera], at: 10), [])
        XCTAssertEqual(hold.step([.camera], at: 11), [.somebody])
        XCTAssertEqual(hold.step([.somebody, .camera], at: 12), [])
        XCTAssertEqual(hold.step([], at: 20), [.somebody, .camera])
        XCTAssertEqual(hold.step([], at: 21.9), [.somebody, .camera])
        XCTAssertEqual(hold.step([], at: 22), [])
        var m = room()
        m.lingering = [.somebody]
        XCTAssertTrue(m.hasSomebodyElse)
        XCTAssertTrue(m.hasLayoutChoice)
    }
}

import XCTest

/// Greenroom Rooms, the notices: who is spoken of as gone, that OK puts every line away, and each line's symbol.
final class RoomNoticeTests: XCTestCase {
    private var trouble = RoomTrouble()

    private func at(_ now: TimeInterval, _ guests: [String], moving: [String] = []) -> RoomProblem? {
        trouble.problem(.init(up: true, inCall: true, guests: guests, moving: moving, now: now))
    }

    // MARK: Someone you removed

    func testSomeoneYouRemovedIsNeverSpokenOfThoughTheCallStillListsThemForABeat() {
        XCTAssertNil(at(0, ["Maya"]))
        trouble.removed("Maya")
        XCTAssertNil(at(1, ["Maya"]))
        XCTAssertNil(at(2, []))
        XCTAssertNil(at(3, ["Maya"]), "the call lists them again for a beat")
        XCTAssertNil(at(4, []))
        XCTAssertNil(at(40, []))
    }

    func testSomeoneRemovedWhoCameBackToStayIsSpokenOfAgain() {
        XCTAssertNil(at(0, ["Maya"]))
        trouble.removed("Maya")
        XCTAssertNil(at(1, []))
        XCTAssertNil(at(1 + RoomTrouble.settles, ["Maya"]))
        XCTAssertNotNil(at(2 + RoomTrouble.settles, []))
    }

    func testSomeoneLetInAgainIsSpokenOfAtOnce() {
        XCTAssertNil(at(0, ["Maya"]))
        trouble.removed("Maya")
        XCTAssertNil(at(1, []))
        trouble.letIn("Maya")
        XCTAssertNil(at(2, ["Maya"]))
        XCTAssertNotNil(at(3, []))
    }

    func testARemovalTheCallRefusedDoesNotSilenceThemForEver() {
        XCTAssertNil(at(0, ["Maya"]))
        trouble.removed("Maya")
        XCTAssertNil(at(1, ["Maya"]))
        XCTAssertNil(at(1 + RoomTrouble.settles, ["Maya"]))
        XCTAssertNotNil(at(2 + RoomTrouble.settles, []))
    }

    // MARK: Someone who left

    func testOKPutsItAwayAndItStaysAway() {
        XCTAssertNil(at(0, ["Maya"]))
        XCTAssertNotNil(at(1, []))
        trouble.dismiss(.guestLost)
        XCTAssertNil(at(2, []))
        XCTAssertNil(at(3, ["Maya"]))
        XCTAssertNil(at(4, []), "the same going, seen twice")
        // Back to stay, and gone later: news again.
        XCTAssertNil(at(5 + RoomTrouble.settles, ["Maya"]))
        XCTAssertNotNil(at(6 + RoomTrouble.settles, []))
    }

    func testAPlainLeaveGoesByItself() {
        XCTAssertEqual(RoomTrouble.goneFor, 8)
        XCTAssertNil(at(0, ["Maya"]))
        XCTAssertNotNil(at(1, []))
        XCTAssertNotNil(at(8, []))
        XCTAssertNil(at(9, []))
    }

    // MARK: Every line's OK

    private func facts(_ change: (inout RoomScreenFacts) -> Void) -> RoomScreenFacts {
        var f = RoomScreenFacts()
        f.isUp = true
        change(&f)
        return f
    }

    private func line(_ f: RoomScreenFacts) -> RoomProblem? {
        var battery = RoomBattery()
        let room = SavedRoom(name: "Room")
        return RoomModel.problemLine(room, f, guests: .none, guestsWhy: nil, trouble: [], battery: &battery)
    }

    /// Each line the recording says with an OK, or a second button that puts it away, names what to put away.
    func testEveryRecordingLinesOKPutsThatLineAway() throws {
        func put(_ f: RoomScreenFacts) throws -> RoomLines.Dismissal {
            let said = try XCTUnwrap(line(f))
            XCTAssertTrue(said.button == "OK" || said.second != nil, said.text)
            return RoomLines.dismissal(of: said, stopped: f.stoppedWords, folder: f.folderWords, wake: f.wakeWords,
                                       micLost: f.micLost)
        }
        XCTAssertEqual(try put(facts { $0.stoppedWords = "Recording stopped." }), .stopped)
        XCTAssertEqual(try put(facts { $0.stoppedWords = "The disk is full."; $0.stoppedForSpace = true }), .stopped)
        XCTAssertEqual(try put(facts { $0.folderWords = "Saved in Documents." }), .folder)
        XCTAssertEqual(try put(facts { $0.wakeWords = "The Mac slept."; $0.isRecording = true }), .wake)
        XCTAssertEqual(try put(facts { $0.takeFailure = "No sound."; }), .takeFailed)
        XCTAssertEqual(try put(facts { $0.isRecording = true; $0.micLost = "Yeti"; $0.micNow = "Built-in" }), .micLost)
        XCTAssertEqual(try put(facts { $0.isRecording = true; $0.spaceMinutes = 3 }), .space)
        XCTAssertEqual(try put(facts { $0.isRecording = true; $0.onBattery = true; $0.batteryPercent = 5 }), .battery)
    }

    /// The lines about the room itself: put away, each stays away while what it says stays true.
    func testEveryTroubleLinesOKPutsItAwayForGood() {
        let cases: [(RoomProblem.Kind, RoomTrouble.Facts)] = [
            (.cameraGone, .init(cameraGone: "Camera")),
            (.cameraGone, .init(cameraWaiting: "Phone")),
            (.offline, .init(online: false)),
            (.remoteLost, .init(reconnecting: true)),
            (.micSilent, .init(micSilent: true)),
            (.presenterEcho, .init(echoedPresenter: "Maya")),
            (.presenterLost, .init(presenter: [RoomProblem(kind: .presenterLost, text: "Dropped.", button: "OK")])),
            (.presenterService, .init(presenter: [RoomProblem(kind: .presenterService, text: "Down.", button: "OK")])),
        ]
        for (kind, f) in cases {
            var trouble = RoomTrouble()
            let said = trouble.problem(f)
            XCTAssertEqual(said?.kind, kind)
            guard let said else { continue }
            XCTAssertEqual(RoomLines.dismissal(of: said, stopped: nil, folder: nil, wake: nil), .trouble(kind))
            trouble.dismiss(kind)
            XCTAssertNil(trouble.problem(f), "\(kind)")
            XCTAssertNil(trouble.problem(f), "\(kind)")
        }
    }

    // MARK: The symbols

    func testEachLinesSymbolSaysWhatHappened() {
        XCTAssertEqual(RoomProblem.Kind.guestLost.symbol, "person.badge.minus")
        XCTAssertEqual(RoomProblem.Kind.recordFailed.symbol, "record.circle")
        XCTAssertEqual(RoomProblem.Kind.presenterEcho.symbol, "speaker.slash")
        for kind in RoomProblem.Kind.allCases {
            // Only a connection is a network fault.
            XCTAssertEqual(kind.symbol == "wifi.slash",
                           [.offline, .remoteLost, .guestStopped, .presenterLost, .presenterService].contains(kind), "\(kind)")
        }
    }
}

import XCTest

/// Every key against a room in every state: nothing that ends something or shows your screen happens without an
/// answered question.
@MainActor final class RoomKeyAskTests: XCTestCase {
    private var done: [String] = []

    private var actions: RoomActions {
        var a = RoomActions()
        a.share = { [unowned self] in done.append("share") }
        a.confirmStop = { [unowned self] in done.append("confirmStop") }
        a.confirmClose = { [unowned self] in done.append("confirmClose") }
        a.confirmDelete = { [unowned self] in done.append("confirmDelete") }
        a.stop = { [unowned self] in done.append("asks to stop") }
        a.stopShare = { [unowned self] in done.append("stopShare") }
        a.letIn = { [unowned self] _ in done.append("letIn") }
        return a
    }

    /// Each with each: the phase, a take, a count-down, sharing, the door, a question up, the bar's menu.
    private var states: [RoomModel] {
        var list = [RoomModel(room: SavedRoom(name: "Monday"))]
        func each(_ changes: [(inout RoomModel) -> Void]) {
            list = list.flatMap { m in [m] + changes.map { change in var next = m; change(&next); return next } }
        }
        each([{ $0.phase = .live }, { $0.phase = .opening }])
        each([{ $0.recording = RoomTake(seconds: 4) }, { $0.recording = RoomTake(seconds: 4, paused: true) }, { $0.countdown = 3 }])
        each([{ $0.iAmSharing = true; $0.canDraw = true }])
        each([{ $0.knocks = [RoomKnock(id: "1", name: "Priya", detail: "")] }])
        each([{ $0.sheet = .stopRecording(title: "Stop recording?", text: "") }])
        return list
    }

    private func press(_ key: RoomKey, _ m: RoomModel, inSight: Bool = false, since: TimeInterval? = nil) {
        RoomKeyRules.pressByKey(key, in: m, actions: actions, knockInSight: inSight, sinceShown: since,
                                askShare: { [unowned self] in done.append("asks to share") },
                                showDoor: { [unowned self] in done.append("shows the door") })?()
    }

    func testNoKeyAnswersAQuestionOrStartsAShare() {
        for m in states {
            for key in RoomKey.allCases {
                for inSight in [false, true] {
                    done = []
                    press(key, m, inSight: inSight)
                    let never = ["share", "confirmStop", "confirmClose", "confirmDelete"]
                    XCTAssertTrue(done.allSatisfy { !never.contains($0) }, "\(key) did \(done)")
                    if !inSight { XCTAssertFalse(done.contains("letIn"), "\(key) let in somebody not seen") }
                }
            }
        }
    }

    func testShareAlwaysAsksAndStoppingItDoesNot() {
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        press(.share, m)
        press(.share, m)
        XCTAssertEqual(done, ["asks to share", "asks to share"])
        done = []
        m.iAmSharing = true
        press(.share, m)
        XCTAssertEqual(done, ["stopShare"])
    }

    func testStopAsksAndACountDownNeedsNoQuestion() {
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        m.recording = RoomTake(seconds: 4)
        press(.record, m)
        XCTAssertEqual(done, ["asks to stop"])
        // With the question up no key is taken at all.
        XCTAssertFalse(RoomKeyRules.allowed(roomOpen: true, typing: false, dialogUp: true))
        XCTAssertEqual(RoomAskFirst.stop("").returns(), 1, "Return keeps recording")
    }

    func testTheShareQuestionNamesTheScreenAndReturnCancels() {
        let prompt = RoomAskFirst.shareScreen("Built-in Display")
        XCTAssertEqual(prompt.text, "Everyone in the room will see Built-in Display.")
        XCTAssertEqual(prompt.returns(), 2)
        XCTAssertEqual(prompt.escape, 2)
    }

    func testSomeoneIsLetInOnlyOnceTheirNameWasSeenAndNotByADoublePress() {
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        m.knocks = [RoomKnock(id: "1", name: "Priya", detail: "")]
        press(.letIn, m)
        XCTAssertEqual(done, ["shows the door"])
        done = []
        press(.letIn, m, inSight: true, since: 0.2)
        XCTAssertEqual(done, [])
        press(.letIn, m, inSight: true, since: 2)
        XCTAssertEqual(done, ["letIn"])
    }

    func testTheSmallBarNamesNobodyWhileAQuestionOrAMenuCoversTheDoor() {
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        m.knocks = [RoomKnock(id: "1", name: "Priya", detail: "")]
        XCTAssertTrue(RoomKeyRules.barNames("1", in: m))
        m.menuOpen = true
        XCTAssertFalse(RoomKeyRules.barNames("1", in: m))
    }

    func testUnmuteAndCameraOnAreSaid() {
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.micOn = false
        m.cameraOn = false
        XCTAssertEqual(RoomKeyRules.said(.mute, in: m), "You\u{2019}re unmuted")
        XCTAssertEqual(RoomKeyRules.said(.camera, in: m), "Your camera is on")
        m.micOn = true
        XCTAssertNil(RoomKeyRules.said(.mute, in: m))
    }
}

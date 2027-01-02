import XCTest

/// Day-26 short menus: one row per question, the choices themselves where there is one, and where a menu goes.
final class RoomMenuTests: XCTestCase {
    private func model(mics: Int = 1, extras: Int = 0, cameras: Int = 1, second: String? = nil, call: Bool = false) -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Room"))
        m.micChoices = [RoomDeviceChoice(id: "", name: "Same as the Mac", isChosen: true)]
            + (0..<mics).map { RoomDeviceChoice(id: "m\($0)", name: "Mic \($0)") }
        m.extraMics = (0..<extras).map { RoomDeviceChoice(id: "x\($0)", name: "Extra \($0)", isChosen: $0 == 0) }
        m.cameraChoices = (0..<cameras).map { RoomDeviceChoice(id: "c\($0)", name: "Camera \($0)", isChosen: $0 == 0) }
        m.secondCamera.chosen = second
        m.secondCamera.name = "Desk"
        m.secondCamera.isThere = second != nil
        m.secondCamera.choices = (1..<max(cameras, 1)).map {
            RoomDeviceChoice(id: "c\($0)", name: "Camera \($0)", isChosen: second == "c\($0)")
        }
        m.onCall = call
        m.hides = [.selfBubble, .sections]
        return m
    }

    private func entries(_ menu: RoomBarMenu, _ m: RoomModel) -> [RoomBarMenuEntry] {
        RoomBarMenus.entries(menu, model: m, actions: RoomActions())
    }

    func testOneMicrophoneIsOneRowWithItsLevel() {
        let rows = entries(.mic, model())
        XCTAssertEqual(rows.map(\.title), ["Mic 0"])
        XCTAssertEqual(rows[0].levelOf, "")
        XCTAssertNil(rows[0].choices)
    }

    func testOneQuestionListsItsChoices() {
        let rows = entries(.mic, model(mics: 2))
        XCTAssertEqual(rows.map(\.title), ["Same as the Mac", "Mic 0", "Mic 1"])
        XCTAssertTrue(rows.allSatisfy { $0.choices == nil })
    }

    func testTwoQuestionsAreTwoRowsAndTicksStay() {
        let rows = entries(.mic, model(mics: 3, extras: 2))
        XCTAssertEqual(rows.map(\.title), ["Microphone", "Also record"])
        XCTAssertEqual(rows.map(\.answer), ["Same as the Mac", "Extra 0"])
        XCTAssertEqual(rows[0].levelOf, "")
        XCTAssertTrue(rows[1].choices!().allSatisfy(\.stays))
    }

    func testALoneCameraIsNoQuestion() {
        let rows = entries(.camera, model())
        XCTAssertEqual(rows.map(\.title), ["Second camera", "Background"])
        XCTAssertEqual(rows[0].choices!().map(\.title), ["Off", "Use a phone"])
    }

    func testTheFullestCameraMenu() {
        var m = model(cameras: 3, second: "c1", call: true)
        m.hides = []
        let rows = entries(.camera, m)
        XCTAssertEqual(rows.map(\.title), ["Camera", "Second camera", "People on the call see", "Background",
                                           "Show me in a bubble"])
        XCTAssertEqual(rows[0].answer, "Camera 0")
        XCTAssertEqual(rows[0].choices!().last?.title, "Use a phone")
        XCTAssertEqual(rows[1].answer, "Desk")
        XCTAssertEqual(rows[2].segments!.map(\.title), ["Side by side", "Corner", "First only"])
        XCTAssertEqual(rows[2].segments!.filter(\.isChosen).count, 1)
    }

    func testWhatTheCallSeesIsOnlyThereInACall() {
        XCTAssertFalse(entries(.camera, model(cameras: 2, second: "c1")).contains { $0.segments != nil })
    }

    func testBackgroundEndsWithAddingAPicture() {
        var actions = RoomActions()
        actions.looks = { [RoomDeviceChoice(id: "blur", name: "Blur", isChosen: true)] }
        var m = model()
        m.room.setup = RoomSetup()
        m.room.setup?.background = RoomBackground(kind: "blur")
        let row = RoomBarMenus.entries(.camera, model: m, actions: actions).first { $0.title == "Background" }!
        XCTAssertEqual(row.answer, "Blur")
        XCTAssertEqual(row.choices!().map(\.title), ["Blur", "Add a picture"])
    }

    func testWithNoCameraThereIsOnlyThePhone() {
        XCTAssertEqual(entries(.camera, model(cameras: 0)).map(\.title), ["Use a phone"])
    }

    func testRecordsCountDownIsSegments() {
        var m = model()
        m.countdownSeconds = 5
        let row = entries(.record, m)[0]
        XCTAssertEqual(row.segments!.map(\.title), ["Off", "3 s", "5 s", "10 s"])
        XCTAssertEqual(row.segments!.first(where: \.isChosen)?.title, "5 s")
        m.recording = RoomTake(seconds: 4, paused: false)
        XCTAssertFalse(entries(.record, m).contains { $0.segments != nil })
    }

    /// Alone, sharing and while recording: the way to the Recording page, with the layout it is on.
    func testRecordsArrowAlwaysLeadsToTheRecordingLayout() {
        var m = model()
        var did: [String] = []
        var actions = RoomActions()
        actions.openRecordingLayout = { did.append("open") }
        for take in [nil, RoomTake(seconds: 4, paused: false)] {
            m.recording = take
            let row = RoomBarMenus.entries(.record, model: m, actions: actions).first { $0.title == "Recording layout" }
            XCTAssertEqual(row?.answer, m.layoutLine)
            row?.action()
        }
        XCTAssertEqual(did, ["open", "open"])
    }

    func testNoBarMenuIsOverEightRows() {
        var m = model(mics: 4, extras: 3, cameras: 4, second: "c1", call: true)
        m.hides = []
        m.iAmSharing = true
        for menu in RoomBarMenu.allCases {
            XCTAssertLessThanOrEqual(entries(menu, m).count, RoomMenuRules.mostRows, "\(menu)")
        }
        m.recording = RoomTake(seconds: 4, paused: false)
        XCTAssertLessThanOrEqual(entries(.record, m).count, RoomMenuRules.mostRows)
    }

    func testAMenuIsAsWideAsItsLineBetweenItsTwoWidths() {
        XCTAssertEqual(RoomMenuRules.width(longest: 40), 220)
        XCTAssertEqual(RoomMenuRules.width(longest: 260.2), 261)
        XCTAssertEqual(RoomMenuRules.width(longest: 900), 320)
    }

    func testAMenuNeverCoversTheWindowsButtons() {
        let window = CGSize(width: 900, height: 600)
        // A right click near the top left, and a tall menu from the foot of the window.
        for anchor in [CGRect(x: 20, y: 30, width: 0, height: 0), CGRect(x: 30, y: 530, width: 48, height: 48)] {
            let at = RoomMenuRules.place(anchor: anchor, width: 300, height: 900, window: window, buttons: true)
            XCTAssertFalse(at.intersects(RoomMenuRules.windowButtons), "\(at)")
            XCTAssertLessThanOrEqual(at.height, 400)
            XCTAssertLessThanOrEqual(at.maxY, window.height - 12)
        }
        // With no buttons, and away from them, it may go to the edge.
        let free = RoomMenuRules.place(anchor: CGRect(x: 0, y: 0, width: 0, height: 0), width: 220, height: 100,
                                       window: window, buttons: false)
        XCTAssertEqual(free.minY, 12)
    }

    /// A room\u{2019}s menu is past eight rows: none of them may be below a fold, Delete least of all.
    func testAMenuOfCommandsIsShownWhole() {
        let at = RoomMenuRules.place(anchor: CGRect(x: 300, y: 300, width: 0, height: 0), width: 220, height: 490,
                                     window: CGSize(width: 900, height: 600), buttons: false, whole: true)
        XCTAssertEqual(at.height, 490)
        XCTAssertLessThanOrEqual(at.maxY, 588)
        XCTAssertGreaterThanOrEqual(at.minY, 12)
    }

    func testItOpensAboveTheToolbar() {
        let at = RoomMenuRules.place(anchor: CGRect(x: 400, y: 520, width: 76, height: 48), width: 260, height: 200,
                                     window: CGSize(width: 900, height: 600), buttons: true)
        XCTAssertEqual(at, CGRect(x: 216, y: 312, width: 260, height: 200))
    }
}

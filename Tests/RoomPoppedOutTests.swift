//
//  RoomPoppedOutTests.swift
//  GreenroomTests
//
//  A panel in a window of its own is only there (day 19), and the toolbar shows only what has something behind it.
//

import XCTest

final class RoomPoppedOutTests: XCTestCase {
    private func model() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Office"))
        m.people = [RoomPerson(id: "you", name: "You", tint: .wheat, place: "This Mac", isYou: true)]
        return m
    }

    private func guest(_ id: String = "maya") -> RoomPerson {
        RoomPerson(id: id, name: "Maya", tint: .wheat, place: "Participant", isRemote: true)
    }

    /// The panel beside the picture, as a press leaves it.
    private func beside(_ panel: RoomPanel) -> RoomModel {
        var m = model()
        m.people.append(guest())
        m.room.questionsOn = true
        switch panel {
        case .people: m.cardOpen = true; m.tab = .people
        case .chat: m.cardOpen = true; m.tab = .chat
        case .questions: m.cardOpen = true; m.tab = .questions
        case .feedback:
            var helper = guest("helper"); helper.pass = .crew
            m.people.append(helper)
            m.cardOpen = true; m.tab = .feedback
        case .recording: m.layoutPanel = RoomRecordingView()
        case .audience:
            var audience = RoomAudience()
            audience.isCardOpen = true; audience.asked = true
            m.audience = audience
        case .reactions: m.reactionsCardOpen = true
        case .add, .person, .door, .saved, .recordings, .roomSettings, .takeSounds, .faces, .gallery: XCTFail("\(panel) has no window")
        }
        return m
    }

    private func out(_ panel: RoomPanel, _ m: inout RoomModel) {
        switch panel {
        case .people: m.peopleIsOut = true
        case .chat: m.chatPanel.isOut = true
        case .recording: m.layoutPanel = RoomRecordingView(isOut: true)
        default: m.windowsOut.insert(panel)
        }
    }

    /// Actions that write down what was asked of them.
    private func recording(_ did: @escaping (String) -> Void) -> RoomActions {
        var a = RoomActions()
        a.unfold = { did("unfold") }
        a.chooseTab = { did("open \($0.panel.rawValue)") }
        a.closeCard = { did("closeCard") }
        a.showDoor = { did("open door") }
        a.openRecordingLayout = { did("open recording") }
        a.toggleAudienceScreen = { did("open audience") }
        a.openReactions = { did("open reactions") }
        a.audience.openCard = { did("open audience") }
        a.audience.closeCard = { did("closeAudience") }
        a.peoplePopOut = { did("front people") }
        a.chatPopOut = { did("front chat") }
        a.recordingPanelPopOut = { did("front recording") }
        a.panelPopOut = { did("front \($0.rawValue)") }
        a.peopleBringBack = { did("back") }
        a.chatBringBack = { did("back") }
        a.recordingPanelBringBack = { did("back") }
        a.panelBringBack = { _ in did("back") }
        a.closeRecordingPanel = { did("closeRecording") }
        return a
    }

    /// Every press that would open the panel. A new panel has to be named here to compile.
    private func waysIn(_ panel: RoomPanel, _ m: RoomModel? = nil) -> [(RoomActions) -> Void] {
        switch panel {
        case .people: return [{ $0.chooseTab(.people) }, { $0.showDoor() }]
        case .chat: return [{ $0.chooseTab(.chat) }]
        case .questions: return [{ $0.chooseTab(.questions) }]
        case .feedback: return [{ $0.chooseTab(.feedback) }]
        case .recording: return [{ $0.openRecordingLayout() }, { $0.showRecordingLayout(in: m) }]
        case .audience: return [{ $0.audience.openCard() }, { $0.toggleAudienceScreen() }]
        case .reactions: return [{ $0.openReactions() }]
        case .add, .person, .door, .saved, .recordings, .roomSettings, .takeSounds, .faces, .gallery: return []
        }
    }

    func testEveryPanelWithAWindowIsOnlyEverInOnePlace() {
        for panel in RoomPanel.allCases.filter(\.popsOut) {
            var m = beside(panel)
            XCTAssertNotNil(m.card, "\(panel) beside the picture")
            out(panel, &m)
            XCTAssertTrue(m.isOut(panel))
            XCTAssertNil(m.card, "\(panel) popped out: the picture takes the space back")

            var did: [String] = []
            let actions = recording { did.append($0) }.keepingOut { m.isOut($0) }
            XCTAssertFalse(waysIn(panel).isEmpty, "\(panel)")
            for (i, way) in waysIn(panel, m).enumerated() {
                did = []
                way(actions)
                XCTAssertEqual(did.filter { $0 != "unfold" }, ["front \(panel.rawValue)"], "\(panel), way \(i)")
            }
        }
    }

    func testAWayIntoAPanelThatIsNotOutOpensIt() {
        for panel in RoomPanel.allCases.filter(\.popsOut) {
            var did: [String] = []
            let actions = recording { did.append($0) }.keepingOut { _ in false }
            for way in waysIn(panel) {
                did = []
                way(actions)
                XCTAssertFalse(did.contains { $0.hasPrefix("front") }, "\(panel): \(did)")
                XCTAssertTrue(did.contains { $0.hasPrefix("open") }, "\(panel): \(did)")
            }
        }
    }

    /// A key, the Room menu or another window's button, while the room is folded into the bar.
    func testWithTheRoomFoldedAPanelOpensInItsOwnWindowWhereverItIsAskedFor() {
        for panel in [RoomPanel.people, .chat, .questions, .feedback, .reactions, .recording] {
            var did: [String] = []
            let actions = recording { did.append($0) }.keepingOut(folded: { true }) { _ in false }
            switch panel {
            case .reactions: actions.openReactions()
            case .recording: actions.openRecordingLayout()
            default: actions.chooseTab(RoomTab.allCases.first { $0.panel == panel }!)
            }
            XCTAssertEqual(did.last, "front \(panel.rawValue)", "\(did)")
        }
    }

    func testPutBackOpensItAndCloseOpensNothing() {
        for panel in RoomPanel.allCases.filter(\.popsOut) {
            var m = beside(panel)
            out(panel, &m)
            var did: [String] = []
            let actions = recording { did.append($0) }
            actions.putBack(panel)
            XCTAssertEqual(Array(did.prefix(2)), ["back", "unfold"], "\(panel)")
            XCTAssertTrue(did.last?.hasPrefix("open") == true, "\(panel): \(did)")

            did = []
            actions.closeWindow(panel, in: m)
            XCTAssertFalse(did.contains { $0.hasPrefix("open") || $0 == "unfold" }, "\(panel): \(did)")
            XCTAssertTrue(did.contains("back"), "\(panel)")
            if did.contains("closeCard") { m.cardOpen = false; m.reactionsCardOpen = false }
            if did.contains("closeAudience") { m.audience?.isCardOpen = false; m.audience?.asked = false }
            // The window is gone.
            m.peopleIsOut = false; m.chatPanel.isOut = false; m.windowsOut = []
            if did.contains("closeRecording") { m.layoutPanel = nil }
            XCTAssertNil(m.card, "\(panel) closed")
        }
    }

    func testAnotherPanelCanBeBesideWhileOneIsOutAndTheDoorIsInThePeopleWindow() {
        for panel in RoomPanel.allCases.filter(\.popsOut) {
            var m = beside(panel)
            out(panel, &m)
            m.cardOpen = true
            m.tab = panel == .chat ? .people : .chat
            XCTAssertEqual(m.card, .people, "beside \(panel)")
        }
        var m = model()
        m.knocks = [RoomKnock(id: "a", name: "Noor", detail: "")]
        XCTAssertEqual(m.card, .knock)
        m.peopleIsOut = true
        XCTAssertNil(m.card)
    }

    func testTheBarOverOtherAppsStaysFoldedForAPanelThatIsOut() {
        for panel in RoomPanel.allCases.filter(\.popsOut) {
            var m = beside(panel)
            out(panel, &m)
            var did: [String] = []
            let full = recording { did.append($0) }.keepingOut { m.isOut($0) }
            for way in waysIn(panel, m) {
                did = []
                way(full.openingTheRoom(for: m))
                XCTAssertFalse(did.contains("unfold"), "\(panel): \(did)")
                XCTAssertNil(m.card)
            }
        }
    }

    func testTheBarOverOtherAppsOnlyUnfoldsForWhatTheRoomAloneCanShow() {
        var did: [String] = []
        var full = recording { did.append($0) }
        full.toggleQuestions = { did.append("questions") }
        full.showPastSessions = { did.append("past") }
        full.showRoomSettings = { did.append("settings") }
        full.askToClose = { did.append("close") }
        func press(_ m: RoomModel, _ way: (RoomActions) -> Void) -> [String] {
            did = []
            way(full.openingTheRoom(for: m))
            return did
        }
        var m = model()
        XCTAssertEqual(press(m) { $0.toggleQuestions() }, ["questions", "front questions"])
        XCTAssertEqual(press(m) { $0.chooseTab(.questions) }, ["front questions"])
        XCTAssertEqual(press(m) { $0.openRecordingLayout() }, ["open recording", "front recording"])
        XCTAssertEqual(press(m) { $0.toggleAudienceScreen() }, ["open audience", "front audience"])
        XCTAssertEqual(press(m) { $0.audience.openCard() }, ["open audience", "front audience"])
        var audience = RoomAudience()
        audience.hasNewScreen = true
        m.audience = audience
        XCTAssertEqual(press(m) { $0.audience.openCard() }, ["open audience"], "the bar asks about the new screen")
        // The room is the only place for these.
        XCTAssertEqual(press(m) { $0.showPastSessions() }, ["unfold", "past"])
        XCTAssertEqual(press(m) { $0.showRoomSettings() }, ["unfold", "settings"])
        XCTAssertEqual(press(m) { $0.askToClose() }, ["close"], "asked on the bar, the room stays folded")
    }

    // MARK: The toolbar, in the room and over other apps

    func testTheToolbarShowsOnlyWhatHasSomethingBehindIt() {
        let knock = RoomKnock(id: "a", name: "Noor", detail: "")
        let line = RoomChatLine(id: "1", name: "Maya", text: "Hi", mine: false)
        var helper = guest("helper"); helper.pass = .crew
        var phone = guest("phone"); phone.isRemote = false; phone.isYourDevice = true
        let table: [(String, (inout RoomModel) -> Void, [RoomPillButton])] = [
            ("alone", { _ in }, []),
            ("your phone", { $0.people.append(phone) }, []),
            ("your phone, whose microphone can be turned on", {
                var phone = phone; phone.menu = [.turnMicOn]; $0.people.append(phone)
            }, [.people]),
            ("questions on", { $0.room.questionsOn = true }, [.questions]),
            ("a guest", { $0.people.append(self.guest()) }, [.people, .chat]),
            ("a guest just dropped", { $0.lingering = [.somebody] }, [.people, .chat]),
            ("a helper", { $0.people.append(helper) }, [.people, .chat]),
            ("at the door", { $0.knocks = [knock] }, [.people]),
            ("messages to read", { $0.chat = [line] }, [.chat]),
            ("people watching", { $0.audienceCount = 4 }, [.people]),
            ("everything", { $0.people.append(self.guest()); $0.room.questionsOn = true; $0.knocks = [knock] },
             [.people, .chat, .questions]),
        ]
        for (name, change, room) in table {
            var m = model()
            change(&m)
            XCTAssertEqual(m.toolbarButtons, room, name)
            XCTAssertTrue(m.moreRows().contains(.questions), "\(name), More's switch is always there")
        }
    }

    func testAnOpenPanelKeepsItsButtonAndNothingMovesUnderThePointer() {
        for button in RoomPillButton.allCases {
            var m = model()
            m.tab = button.tab
            m.cardOpen = true
            if button == .questions { m.room.questionsOn = true }
            if button == .feedback { m.feedback = [RoomFeedbackLine(id: "1", text: "Slower", byline: "Maya, at 0:10")] }
            XCTAssertTrue(m.toolbarButtons.contains(button), "\(button) open")
            m.cardOpen = false
            m.room.questionsOn = false
            m.feedback = []
            out(button.tab.panel, &m)
            XCTAssertEqual(m.toolbarButtons, [button], "\(button) in its window")
        }
        var m = model()
        XCTAssertEqual(m.toolbarButtons(held: [.people, .chat]), [.people, .chat], "the guest left, the pointer is there")
        m.people.append(guest())
        XCTAssertEqual(m.toolbarButtons(held: []), [], "one came, the pointer is there")
        m.room.questionsOn = true
        XCTAssertEqual(m.toolbarButtons(held: []), [.questions], "switched on in the menu: there at once")
        m.room.questionsOn = false
        XCTAssertEqual(m.toolbarButtons(held: [.questions]), [], "switched off in the menu: gone at once")
        XCTAssertEqual(m.toolbarButtons, [.people, .chat])
    }
}

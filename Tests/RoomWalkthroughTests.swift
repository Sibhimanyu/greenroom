import XCTest

/// plans/rooms/briefs/day-17-walkthrough-fixes.md: the pure rules behind the fixes.
@MainActor final class RoomWalkthroughTests: XCTestCase {
    private func room(_ state: String = "room-on-your-own") throws -> RoomModel {
        var m = try XCTUnwrap(SampleRoomStore(state: state).current)
        m.cardOpen = false
        return m
    }

    private func noScreenHere(_ laptop: RoomLaptopPanel?) throws -> RoomModel {
        var m = try room()
        var audience = RoomAudience()
        audience.laptop = laptop
        m.audience = audience
        return m
    }

    private func panel(needsChrome: Bool = false, waiting: String? = nil, live: String? = nil,
                       lost: String? = nil) -> RoomLaptopPanel {
        RoomLaptopPanel(rows: [.init(slot: nil, title: "My Mac", detail: ""),
                               .init(slot: 1, title: "Maya\u{2019}s laptop", detail: "", needsChrome: needsChrome)],
                        waiting: waiting, live: live, lost: lost)
    }

    // MARK: 1. A screen only a presenter's laptop has

    func testMoreHasTheAudienceScreenWithOrWithoutAScreenForIt() throws {
        for laptop in [nil, panel(needsChrome: true), panel()] {
            let m = try noScreenHere(laptop)
            XCTAssertTrue(m.moreRows().contains(.displays))
            XCTAssertNil(m.audiencePill, "nothing is on a laptop yet")
        }
    }

    func testThePillShowsWhileALaptopHasTheScreenOrHasLostIt() throws {
        for laptop in [panel(waiting: "Maya"), panel(live: "Maya"), panel(lost: "It came off.")] {
            let m = try noScreenHere(laptop)
            XCTAssertEqual(m.audiencePill?.title, "Audience screen")
            XCTAssertTrue(m.moreRows().contains(.displays))
        }
        XCTAssertEqual(try noScreenHere(panel(live: "Maya")).audienceLine, "On")
        var open = try noScreenHere(panel(live: "Maya"))
        open.audience?.isCardOpen = true
        XCTAssertNil(open.audiencePill, "the card is up")
    }

    // MARK: 2. A different layout, and its panel away

    func testADifferentLayoutOffScreenIsSaidOnThePicture() throws {
        var m = try room()
        XCTAssertNil(m.offScreenLayoutWords)
        m.separate = RoomRecordingView()
        XCTAssertEqual(m.card, .recordingView)
        XCTAssertNil(m.offScreenLayoutWords, "its panel is beside the picture")
        m.separate?.isHidden = true
        XCTAssertEqual(m.offScreenLayoutWords, "Will record a different layout")
        m.recording = RoomTake(seconds: 12)
        XCTAssertEqual(m.offScreenLayoutWords, "Recording a different layout")
        m.separate?.isHidden = false
        m.cardOpen = true
        XCTAssertEqual(m.offScreenLayoutWords, "Recording a different layout", "another card is in its place")
        m.separate?.isOut = true
        XCTAssertNil(m.offScreenLayoutWords, "it has a window of its own")
    }

    // MARK: 3. Opening the panel changes nothing

    func testThePanelOpenWithSameAsMyViewRecordsNothingDifferently() throws {
        var m = try room()
        m.layoutPanel = RoomRecordingView()
        XCTAssertNil(m.separate)
        XCTAssertEqual(m.card, .recordingView)
        XCTAssertNil(m.offScreenLayoutWords)
        m.cardOpen = true
        XCTAssertNil(m.offScreenLayoutWords, "nothing differs, so nothing to say when it is covered")
        m.cardOpen = false
        m.layoutPanel?.isOut = true
        XCTAssertNil(m.card)
        XCTAssertTrue(m.isOut(.recording))
    }

    // MARK: 7 and 8. Words


    // MARK: Day 18, 4. Closing a panel closes it

    /// Every panel beside the picture, as `LiveRoomStore` holds it: one press puts the others away, then asks.
    private enum Panel: CaseIterable {
        case add, person, people, questions, sounds, recordings, saved, audience, layoutSame, layoutSeparate, door
    }

    private struct Desk {
        var visit = RoomVisitState()
        var layout = RoomLayoutPanel()
        var listOpen = false
        var audienceCardOpen = false
        var recording = false
        var knocks: [RoomKnock] = []
        let base: RoomModel

        var model: RoomModel {
            var m = base
            m.add = visit.add.map { RoomAddState(panel: $0) }
            m.personOpen = visit.person
            m.tab = visit.tab
            m.cardOpen = visit.cardOpen
            m.recording = recording ? RoomTake(seconds: 12) : nil
            m.recordingCardOpen = visit.recordingCardOpen
            m.recordingsOpen = listOpen
            m.justSaved = visit.saved?.take
            var audience = RoomAudience()
            audience.isCardOpen = audienceCardOpen
            m.audience = audience
            if layout.exists {
                var view = RoomRecordingView()
                view.isHidden = layout.hidden
                view.isOut = layout.isOut
                if layout.on { m.separate = view } else { m.layoutPanel = view }
            }
            m.knocks = knocks
            m.doorSeen = visit.doorSeen
            return m
        }

        mutating func putAway() {
            visit.putAwayPanels(doorShowing: model.card == .knock ? knocks.map(\.id) : [])
            listOpen = false
            audienceCardOpen = false
            layout.putAway()
        }

        mutating func open(_ panel: Panel) {
            putAway()
            switch panel {
            case .add: visit.add = .participant
            case .person: visit.person = base.people.first?.id; visit.cardOpen = true
            case .people: visit.tab = .people; visit.cardOpen = true
            case .questions: visit.tab = .questions; visit.cardOpen = true
            case .sounds: recording = true; visit.recordingCardOpen = true
            case .recordings: listOpen = true
            case .saved:
                recording = false
                visit.saved = (RoomSavedTake(seconds: 5, line: ""), URL(fileURLWithPath: "/nowhere.mp4"))
            case .audience: audienceCardOpen = true
            case .layoutSame: layout.ask()
            case .layoutSeparate: layout.ask(); layout.set(separate: true)
            case .door: knocks = [RoomKnock(id: "k", name: "Ana", detail: "")]; visit.doorSeen = []
            }
        }

        /// The panel's own X.
        mutating func close(_ panel: Panel) {
            switch panel {
            case .add: visit.add = nil
            case .person: visit.person = nil; visit.cardOpen = false
            case .people, .questions: visit.cardOpen = false
            case .sounds: visit.recordingCardOpen = false
            case .recordings: listOpen = false
            case .saved: visit.saved = nil
            case .audience: audienceCardOpen = false
            case .layoutSame, .layoutSeparate: layout.close()
            case .door: visit.doorSeen = Set(knocks.map(\.id))
            }
        }
    }

    private func card(of panel: Panel) -> RoomCard {
        switch panel {
        case .add: return .add
        case .person: return .person
        case .people: return .people
        case .questions: return .questions
        case .sounds: return .recording
        case .recordings: return .recordings
        case .saved: return .saved
        case .audience: return .audience
        case .layoutSame, .layoutSeparate: return .recordingView
        case .door: return .knock
        }
    }

    func testClosingAPanelBringsNothingOlderBackForAnyPair() throws {
        var base = try room()
        base.room.questionsOn = true
        for first in Panel.allCases {
            for second in Panel.allCases {
                var desk = Desk(base: base)
                desk.open(first)
                XCTAssertEqual(desk.model.card, card(of: first), "\(first)")
                desk.open(second)
                XCTAssertEqual(desk.model.card, card(of: second), "\(second) over \(first)")
                desk.close(second)
                XCTAssertNil(desk.model.card, "closing \(second) brought back what was under it, after \(first)")
            }
        }
    }

    func testTheLayoutPanelNeverComesUpByItself() {
        var panel = RoomLayoutPanel()
        panel.set(separate: true)
        XCTAssertFalse(panel.isUp, "a layout chosen elsewhere says so on the picture")
        panel.set(separate: false)
        XCTAssertFalse(panel.exists)
        panel.ask()
        panel.set(separate: true)
        XCTAssertTrue(panel.isUp, "chosen on the panel, it stays")
        panel.set(separate: false)
        XCTAssertTrue(panel.isUp)
        panel.popOut()
        panel.putAway()
        XCTAssertTrue(panel.isOut && panel.isUp, "a window is not a card")
    }

    // MARK: Day 18, 1 and 5

    func testADuplicateKeepsWhoCanJoin() {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var library = RoomLibrary(folder: folder)
        let room = library.add(name: "Monday")
        library.update(room.id) { $0.remotePeople = .askToComeIn }
        XCTAssertEqual(library.duplicate(room.id)?.remotePeople, .askToComeIn)
    }

    func testSettingsGoesBackToTheRecordingBeingWatched() {
        XCTAssertEqual(RoomPeopleRules.afterSettings(from: .watch, roomOpen: false), .watch)
        XCTAssertEqual(RoomPeopleRules.afterSettings(from: .watch, roomOpen: true), .watch)
        XCTAssertEqual(RoomPeopleRules.afterSettings(from: .recordings, roomOpen: false), .recordings)
        XCTAssertEqual(RoomPeopleRules.afterSettings(from: .rooms, roomOpen: false), .rooms)
        XCTAssertEqual(RoomPeopleRules.afterSettings(from: .recordings, roomOpen: true), .room)
    }
}

import XCTest

/// The card under the menu bar icon with a room open: only what can be pressed now, and the keys in it.
@MainActor final class RoomsStatusCardTests: XCTestCase {
    private typealias Rules = RoomsStatusRules

    private func room() throws -> RoomModel {
        var m = try XCTUnwrap(SampleRoomStore(state: "room-remote-people").current)
        m.phase = .open
        m.recording = nil
        m.countdown = nil
        m.keepsClips = false
        m.isBusy = nil
        m.knocks = []
        m.micOn = true
        m.cameraOn = true
        return m
    }

    private func rows(_ card: Rules.Card) -> [Rules.Row] { card.sections.flatMap { $0.map(\.row) } }
    private func item(_ row: Rules.Row, _ card: Rules.Card) -> Rules.Item? {
        (card.rounds + card.sections.flatMap { $0 } + card.foot).first { $0.row == row }
    }

    func testWithNoRoomItIsTheShortMenu() {
        let card = Rules.card(nil, updates: false)
        XCTAssertNil(card.head)
        XCTAssertEqual(card.rounds, [])
        XCTAssertEqual(rows(card), [.open, .settings, .quit])
        XCTAssertEqual(card.sections.first?.first?.title, "Open Greenroom")
    }

    func testAnOpenRoomInOrder() throws {
        let card = Rules.card(try room(), updates: true)
        XCTAssertEqual(card.head?.state, "Not recording")
        XCTAssertEqual(card.head?.dot, false)
        XCTAssertEqual(card.rounds.map(\.row), [.mic, .camera, .share])
        XCTAssertEqual(rows(card), [.record, .participants, .chat, .end])
        XCTAssertEqual(card.foot.map(\.row), [.settings, .quit])
    }

    func testARunningTakeHasPauseStopAndItsDot() throws {
        var m = try room()
        m.recording = RoomTake(seconds: 724)
        let card = Rules.card(m, updates: false)
        XCTAssertEqual(card.head?.state, "Recording 12:04")
        XCTAssertEqual(card.head?.dot, true)
        XCTAssertEqual(Array(rows(card).prefix(3)), [.pause, .stop, .clips])

        m.recording = RoomTake(seconds: 724, paused: true)
        let paused = Rules.card(m, updates: false)
        XCTAssertEqual(paused.head?.state, "Paused 12:04")
        XCTAssertEqual(paused.head?.dot, false)
        XCTAssertEqual(Array(rows(paused).prefix(2)), [.resume, .stop])
    }

    func testNothingThatCannotBePressed() throws {
        var m = try room()
        m.isBusy = "Saving the last take"
        XCTAssertFalse(rows(Rules.card(m, updates: false)).contains(.record))
        m.recording = RoomTake(seconds: 3)
        let busy = rows(Rules.card(m, updates: false))
        XCTAssertFalse(busy.contains(.pause))
        XCTAssertTrue(busy.contains(.stop), "a rolling take can always be stopped")

        var opening = try room()
        opening.phase = .opening
        let card = Rules.card(opening, updates: false)
        XCTAssertEqual(card.head?.state, "Opening\u{2026}")
        XCTAssertEqual(card.rounds, [])
        XCTAssertEqual(rows(card), [.end])
    }

    func testTheCountDownCanOnlyBeCancelled() throws {
        var m = try room()
        m.countdown = 3
        let card = Rules.card(m, updates: false)
        XCTAssertEqual(rows(card).first, .cancelCountdown)
        XCTAssertEqual(item(.cancelCountdown, card)?.title, "Starting in 3. Cancel")
        XCTAssertFalse(rows(card).contains(.record))
    }

    func testSaveAClipIsThereOnlyWithSomethingToClipAndOpensInPlace() throws {
        var m = try room()
        XCTAssertFalse(rows(Rules.card(m, updates: false)).contains(.clips))
        m.keepsClips = true
        XCTAssertEqual(Array(rows(Rules.card(m, updates: false)).prefix(2)), [.record, .clips])
        let open = Rules.card(m, updates: false, clipsOpen: true)
        XCTAssertEqual(Array(rows(open).prefix(7)), [.record, .clips] + RoomClipRules.lengths.map(Rules.Row.clip))
        XCTAssertEqual(item(.clip(1), open)?.title, "Last minute")
        XCTAssertEqual(item(.clip(5), open)?.title, "Last 5 minutes")
        XCTAssertEqual(item(.clip(1), open)?.indented, true)
    }

    func testTheDoorAndUnreadMessagesAreSaid() throws {
        var m = try room()
        m.knocks = [RoomKnock(id: "a", name: "Ana", detail: ""), RoomKnock(id: "b", name: "Bo", detail: "")]
        m.chatPanel.unread = 4
        let card = Rules.card(m, updates: false)
        XCTAssertEqual(item(.participants, card)?.detail, "2 waiting")
        XCTAssertEqual(item(.participants, card)?.spoken, "Participants, 2 waiting")
        XCTAssertEqual(item(.chat, card)?.count, 4)
        XCTAssertEqual(item(.chat, card)?.spoken, "Chat, 4 unread")
    }

    /// The same rule as the toolbar\u{2019}s buttons.
    func testParticipantsAndChatFollowTheToolbar() throws {
        for state in ["room-remote-people", "room-on-your-own"] {
            let m = try XCTUnwrap(SampleRoomStore(state: state).current, state)
            let there = rows(Rules.card(m, updates: false))
            XCTAssertEqual(there.contains(.participants), m.offers(.people), state)
            XCTAssertEqual(there.contains(.chat), m.offers(.chat), state)
        }
    }

    func testMicAndCameraSayHowTheyAreAndWhatAPressDoes() throws {
        var m = try room()
        m.micOn = false
        let card = Rules.card(m, updates: false)
        XCTAssertEqual(item(.mic, card)?.title, "Unmute")
        XCTAssertEqual(item(.mic, card)?.spoken, "Microphone, off")
        XCTAssertEqual(item(.mic, card)?.red, true)
        XCTAssertEqual(item(.camera, card)?.title, "Camera off")
        XCTAssertEqual(item(.camera, card)?.spoken, "Camera, on")
        XCTAssertEqual(item(.share, card)?.title, m.iAmSharing ? m.stopShareWords : "Share")
    }

    func testOnlyMicCameraAndSaveAClipKeepTheCardUp() {
        let all: [Rules.Row] = [.open, .head, .mic, .camera, .share, .record, .pause, .resume, .stop, .clips,
                                .clip(2), .participants, .chat, .end, .settings, .quit]
        XCTAssertEqual(all.filter(\.stays), [.mic, .camera, .clips])
        XCTAssertEqual(all.filter(\.asks), [.share, .stop, .end])
    }

    func testTheKeysGoDownTheCardAndAlongItsLines() throws {
        let lines = Rules.lines(Rules.card(try room(), updates: false))
        XCTAssertEqual(lines, [[.head], [.mic, .camera, .share], [.record], [.participants], [.chat], [.end],
                               [.settings, .quit]])
        XCTAssertEqual(Rules.move(nil, .down, in: lines), .head)
        XCTAssertEqual(Rules.move(nil, .up, in: lines), .settings)
        XCTAssertEqual(Rules.move(.head, .down, in: lines), .mic)
        XCTAssertEqual(Rules.move(.mic, .right, in: lines), .camera)
        XCTAssertEqual(Rules.move(.mic, .left, in: lines), .share)
        XCTAssertEqual(Rules.move(.camera, .down, in: lines), .record)
        XCTAssertEqual(Rules.move(.end, .down, in: lines), .settings)
        XCTAssertEqual(Rules.move(.quit, .down, in: lines), .head)
        XCTAssertEqual(Rules.move(.head, .up, in: lines), .settings)
        XCTAssertEqual(Rules.move(.pause, .down, in: lines), .head, "a row that has gone starts again")
        XCTAssertNil(Rules.move(nil, .down, in: []))
    }
}

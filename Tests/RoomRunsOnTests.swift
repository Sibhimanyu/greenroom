//
//  RoomRunsOnTests.swift
//
//  "Say it runs on Greenroom": who is told, when and how, with a clock; what your chat lists; and that the line goes
//  nowhere that is shown or recorded. Made-up people only.
//

import XCTest

final class RoomRunsOnTests: XCTestCase {
    /// A call on a clock: each second is one beat, as the room\u{2019}s, and everything sent is kept.
    private struct Call {
        var says = RoomRunsOn()
        var at = 0
        var people: [RoomRunsOn.Person]? = []
        var on = true
        var can = RoomRunsOn.Can()
        /// Whether the call takes it.
        var takes: (RoomRunsOn.Send) -> Bool = { _ in true }
        var sent: [(at: Int, to: RoomRunsOn.Send)] = []
        private let start = Date(timeIntervalSince1970: 1_000_000)

        mutating func run(to second: Int) {
            while at < second {
                at += 1
                let now = start + TimeInterval(at)
                guard let send = says.next(present: people, on: on, can: can, now: now) else { continue }
                let went = takes(send)
                sent.append((at, send))
                says.answered(went: went, present: people ?? [], can: can, now: now)
            }
        }

        mutating func join(_ ids: UInt32...) { people?.append(contentsOf: ids.map(Call.person)) }
        mutating func leave(_ id: UInt32) { people?.removeAll { $0.id == id } }
        static func person(_ id: UInt32) -> RoomRunsOn.Person { .init(id: id, name: "Guest \(id)", ref: "p\(id)") }

        var everyone: [Int] { sent.filter { $0.to == .everyone }.map(\.at) }
        var privately: [UInt32] { sent.compactMap { if case .one(let id) = $0.to { return id }; return nil } }
    }

    func testOneLineAMinuteAfterTheFirstAndNothingToAnEmptyCall() {
        var call = Call()
        call.run(to: 300)
        XCTAssertTrue(call.sent.isEmpty)
        call.join(1)
        call.run(to: 330)
        call.leave(1)
        call.run(to: 500)
        XCTAssertTrue(call.sent.isEmpty, "left before the minute: not said to an empty call")
        call.join(2)
        call.run(to: 900)
        XCTAssertEqual(call.everyone, [561])
        XCTAssertEqual(call.privately, [])
    }

    func testFortyAtOnceHaveTheOneLine() {
        var call = Call()
        for id in 1...40 { call.join(UInt32(id)) }
        call.run(to: 600)
        XCTAssertEqual(call.everyone, [61])
        XCTAssertEqual(call.privately, [])
        XCTAssertNil(call.says.note)
    }

    func testFortyArrivingOverTwoMinutesGetTheLineOrAPrivateOneNeverBoth() {
        var call = Call()
        for id in 1...40 {
            call.join(UInt32(id))
            call.run(to: id * 3)
        }
        call.run(to: 400)
        // The line is at second 61; who had joined by then (ids 1 to 21) have had it.
        XCTAssertEqual(call.everyone, [61])
        XCTAssertEqual(call.privately, (22...40).map { UInt32($0) })
    }

    func testALateOneTwentySecondsAfterJoining() {
        var call = Call()
        call.join(1)
        call.run(to: 200)
        call.join(2)
        call.run(to: 220)
        XCTAssertEqual(call.privately, [])
        call.run(to: 221)
        XCTAssertEqual(call.privately, [2])
        call.run(to: 2_000)
        XCTAssertEqual(call.sent.count, 2)
        XCTAssertEqual(call.says.note?.text, "Sent privately to 1 person who joined later")
        XCTAssertEqual(call.says.note?.toNames, ["Guest 2"])
    }

    func testFortyLateAtOnceAreSpacedASecondApartInOrder() {
        var call = Call()
        call.join(100)
        call.run(to: 100)
        for id in 1...40 { call.join(UInt32(id)) }
        call.run(to: 400)
        XCTAssertEqual(call.privately, (1...40).map { UInt32($0) })
        XCTAssertEqual(call.sent.dropFirst().map(\.at), Array(121...160))
        XCTAssertEqual(call.says.note?.text, "Sent privately to 40 people who joined later")
    }

    func testWhoeverWasThereBeforeGetsNothingOnComingBack() {
        var call = Call()
        call.join(1, 2)
        call.run(to: 100)
        call.leave(1)
        call.join(3)
        call.run(to: 200)
        XCTAssertEqual(call.privately, [3])
        call.leave(3)
        call.run(to: 250)
        call.join(1, 3)
        // The same name under another id: unsure, so nothing.
        call.people?.append(.init(id: 77, name: "Guest 2", ref: "u77"))
        call.run(to: 400)
        XCTAssertEqual(call.sent.count, 2)
    }

    func testLeftBeforeTheTwentySecondsIsNotToldOnReturn() {
        var call = Call()
        call.join(1)
        call.run(to: 100)
        call.join(2)
        call.run(to: 110)
        call.leave(2)
        call.run(to: 130)
        call.join(2)
        call.run(to: 300)
        XCTAssertEqual(call.privately, [])
    }

    func testRestartAndReconnectDoNotStartOver() {
        var call = Call()
        call.join(1, 2)
        call.run(to: 100)
        call.people = nil
        call.run(to: 160)
        // Restart call: the same people under new numbers, and one who is new.
        call.people = [.init(id: 11, name: "Guest 1", ref: "u11"), .init(id: 12, name: "Guest 2", ref: "u12")]
        call.join(3)
        call.run(to: 400)
        XCTAssertEqual(call.everyone, [61])
        XCTAssertEqual(call.privately, [3])
    }

    func testEachChatSetting() {
        var noPrivate = Call()
        noPrivate.can = .init(everyone: true, one: false)
        noPrivate.join(1)
        noPrivate.run(to: 100)
        noPrivate.join(2)
        noPrivate.run(to: 300)
        XCTAssertEqual(noPrivate.everyone, [61])
        XCTAssertEqual(noPrivate.privately, [], "Everyone\u{2019}s line only")

        var noEveryone = Call()
        noEveryone.can = .init(everyone: false, one: true)
        noEveryone.join(1, 2)
        noEveryone.run(to: 100)
        noEveryone.join(3)
        noEveryone.run(to: 300)
        XCTAssertEqual(noEveryone.everyone, [])
        XCTAssertEqual(noEveryone.privately, [1, 2, 3])
        XCTAssertEqual(noEveryone.says.note?.text, "Sent privately to 3 people")

        var none = Call()
        none.can = .init(everyone: false, one: false)
        none.join(1)
        none.run(to: 100)
        none.join(2)
        none.run(to: 300)
        XCTAssertTrue(none.sent.isEmpty)
    }

    func testOffSendsNothingAndOnLaterTakesAMinute() {
        var call = Call()
        call.on = false
        call.join(1)
        call.run(to: 500)
        XCTAssertTrue(call.sent.isEmpty)
        call.on = true
        call.run(to: 700)
        XCTAssertEqual(call.everyone, [561])
        XCTAssertEqual(call.privately, [])
    }

    func testSwitchedOffMidwayNothingMoreGoes() {
        var call = Call()
        call.join(100)
        call.run(to: 100)
        for id in 1...10 { call.join(UInt32(id)) }
        call.run(to: 123)
        XCTAssertEqual(call.privately, [1, 2, 3])
        call.on = false
        call.run(to: 200)
        call.join(11)
        call.run(to: 250)
        call.on = true
        call.run(to: 600)
        XCTAssertEqual(call.privately, [1, 2, 3], "nothing queued or missed is sent later")
    }

    func testARefusalIsTriedOnceMoreAndThenLeft() {
        var call = Call()
        call.join(100)
        call.run(to: 100)
        var tries = 0
        call.takes = { send in
            guard send == .one(1) else { return true }
            tries += 1
            return false
        }
        call.join(1, 2)
        call.run(to: 400)
        XCTAssertEqual(tries, 2)
        XCTAssertEqual(call.privately, [1, 1, 2])
        XCTAssertEqual(call.sent.dropFirst().map(\.at), [121, 126, 127])
        XCTAssertEqual(call.says.note?.toNames, ["Guest 2"])
    }

    func testSeveralRefusalsInARowStopForThatCallOnly() {
        var call = Call()
        call.join(100)
        call.run(to: 100)
        call.takes = { _ in false }
        for id in 1...10 { call.join(UInt32(id)) }
        call.run(to: 400)
        XCTAssertEqual(call.privately, [1, 1, 2, 2, 3, 3])
        call.join(11)
        call.run(to: 500)
        XCTAssertEqual(call.privately.count, 6)
        call.people = nil
        call.run(to: 510)
        call.takes = { _ in true }
        call.people = [Call.person(100), Call.person(12)]
        call.run(to: 600)
        XCTAssertEqual(call.privately.last, 12)
    }

    func testEveryonesLineRefusedTwiceGoesPrivately() {
        var call = Call()
        call.takes = { $0 != .everyone }
        call.join(1, 2)
        call.run(to: 300)
        XCTAssertEqual(call.everyone, [61, 66])
        XCTAssertEqual(call.privately, [1, 2])
    }

    func testHelpersAndYourOwnOtherDeviceDoNotCount() {
        let people = RoomRunsOn.participants([(1, "Meera", "A"), (2, "Ravi", "B"), (3, "Test Host", nil), (4, "Lee", nil)],
                                             helpers: ["zoom:2"], myName: "Test Host")
        XCTAssertEqual(people.map(\.name), ["Meera", "Lee"])
        XCTAssertEqual(people.last?.ref, "u4")
    }

    func testTheLinkFollowsTheOnePlaceThatDecidesRoomLinks() {
        let origin = "https://greenroom.example"
        XCTAssertEqual(RoomRunsOn.link(base: nil, origin: origin), origin + "/feedback")
        XCTAssertEqual(RoomRunsOn.link(base: origin + "/go/#", origin: origin), origin + "/feedback")
        XCTAssertEqual(RoomRunsOn.link(base: "https://short.example/", origin: origin), "https://short.example/feedback")
        XCTAssertNotNil(RoomLinkName.problem("feedback"), "no room can take the page\u{2019}s address")
    }

    // MARK: Your chat, and everything that is not

    private let words = RoomRunsOn.words("https://greenroom.example/feedback")

    private func line(_ id: String, _ text: String, mine: Bool, with partner: String? = nil) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: mine ? "You" : "Meera", text: text)
        line.mine = mine
        line.partner = partner
        line.privateWith = partner == nil ? nil : "Meera"
        line.toEveryone = partner == nil
        line.at = Date(timeIntervalSince1970: TimeInterval(Int(id) ?? 0))
        return line
    }

    func testPrivateOnesMakeNoConversationUntilTheyAnswer() {
        let quiet = [line("1", words, mine: true), line("2", words, mine: true, with: "zoom:2"),
                     line("3", words, mine: true, with: "zoom:3")]
        let shown = RoomRunsOn.shown(quiet, note: nil)
        XCTAssertEqual(shown.map(\.id), ["1"])
        XCTAssertEqual(RoomChatRules.partners(shown, open: nil), [])
        XCTAssertTrue(RoomChatRules.unread(shown, readID: nil).isEmpty, "no unread mark")

        let answered = RoomRunsOn.shown(quiet + [line("4", "Lovely", mine: false, with: "zoom:2")], note: nil)
        XCTAssertEqual(RoomChatRules.lines(answered, with: "zoom:2").map(\.id), ["2", "4"])
        XCTAssertEqual(RoomChatRules.partners(answered, open: nil), ["zoom:2"])
    }

    func testTheGreyLineStandsInEveryoneAtItsTimeAndNowhereElse() {
        var call = Call()
        call.join(1)
        call.run(to: 100)
        call.join(2)
        call.run(to: 130)
        guard let note = call.says.note else { return XCTFail("no grey line") }
        var later = line("9", "Hello", mine: false)
        later.at = note.at.map { $0 + 5 }
        let shown = RoomRunsOn.shown([line("1", words, mine: true), later], note: note)
        XCTAssertEqual(shown.map(\.id), ["1", "runsOn:sent", "9"])
        XCTAssertEqual(RoomChatRules.lines(shown, with: nil).count, 3)
        XCTAssertTrue(RoomChatRules.lineButtons(note).isEmpty)
        XCTAssertEqual(RoomChatRules.unread(shown, readID: nil).map(\.id), ["9"])
        XCTAssertEqual(RoomOpenChat.lines(shown).map(\.id), ["9"], "neither line on a screen, a share or a recording")
    }

    func testTheSameWordsFromSomebodyElseAreAnOrdinaryLine() {
        XCTAssertEqual(RoomOpenChat.lines([line("1", words, mine: false)]).count, 1)
    }

    // MARK: The setting

    func testOffForEveryRoomUntilTurnedOnAndKeptWithIt() throws {
        var room = SavedRoom(name: "Book club")
        XCTAssertNil(room.saysRunsOn)
        let old = try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room))
        XCTAssertNil(old.saysRunsOn)
        room.saysRunsOn = true
        let kept = try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room))
        XCTAssertEqual(kept.saysRunsOn, true)
    }
}

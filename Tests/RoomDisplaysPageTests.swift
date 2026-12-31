//
//  RoomDisplaysPageTests.swift
//
//  Displays, by device (day 27): the words, what each card and tile is, and the laptops\u{2019} presses.
//

import XCTest

final class RoomDisplaysPageTests: XCTestCase {
    private let room = DisplayShow.audience(layout: RoomAudienceLayout.room.word)
    private let gallery = DisplayShow.mine([.everyone, .chat], own: nil)

    private func known(_ id: String, _ show: DisplayShow, here: Bool = true, name: String? = nil) -> DisplayKnown {
        DisplayKnown(id: id, name: name ?? id, show: show, isHere: here)
    }

    // MARK: Words

    func testADisplayIsNeverCalledJustMeOrYourScreen() {
        let words = [RoomDisplaysRules.privateHeading, RoomDisplaysRules.privateLine, RoomDisplaysRules.privateFoot,
                     RoomDisplaysRules.question, RoomDisplaysRules.empty, RoomDisplaysRules.screensHeading,
                     RoomSetupPart.second.title, RoomAudienceRules.mirrored, RoomAudienceRules.noDisplay,
                     RoomAudienceRules.unplugged]
        for word in words {
            XCTAssertFalse(word.lowercased().contains("just me"), word)
            XCTAssertFalse(word.lowercased().contains("your screen"), word)
            XCTAssertFalse(word.lowercased().contains("second screen"), word)
        }
    }

    func testAskingAgainNamesTheScreen() {
        let mine = [RoomMyScreen(id: "mine"), RoomMyScreen(id: "mine2", name: "Chat screen"), RoomMyScreen(id: "mine3")]
        XCTAssertEqual(RoomDisplaysRules.again(.mine("mine"), in: mine), "Show My screen again?")
        XCTAssertEqual(RoomDisplaysRules.again(.mine("mine2"), in: mine), "Show Chat screen again?")
        XCTAssertEqual(RoomDisplaysRules.again(.mine("mine3"), in: mine), "Show My third screen again?")
        XCTAssertEqual(RoomDisplaysRules.again(.audience, in: mine), "Show the Audience screen again?")
        XCTAssertEqual(RoomDisplaysRules.who(gallery), "Only you see it")
        XCTAssertEqual(RoomDisplaysRules.who(room), "Everyone in the room sees it")
        XCTAssertNil(RoomDisplaysRules.who(.nothing))
    }

    func testTheCountIsSaidOnlyWhileSeveralWait() {
        XCTAssertNil(RoomDisplaysRules.count(DisplayAsk(id: "a", name: "A")))
        XCTAssertNil(RoomDisplaysRules.count(DisplayAsk(id: "a", name: "A", at: 1, of: 1)))
        XCTAssertEqual(RoomDisplaysRules.count(DisplayAsk(id: "a", name: "A", at: 2, of: 3)), "Display 2 of 3")
    }

    func testKnownAgainHasShowItSomethingElseAndNotNow() {
        let prompt = RoomAskFirst.displayAgain("LG TV", "Show Gallery again?")
        XCTAssertEqual(prompt.buttons, ["Show it", "Something else", "Not now"])
        XCTAssertEqual(prompt.escape, 2)
        XCTAssertEqual(RoomAskFirst.forgetDisplay("LG TV").prompt.presses.map(\.kind), [.destructive, .wayOut])
    }

    // MARK: Cards

    func testHereFirstThenRememberedAndTheAskedOneHasNoCard() {
        let lists = RoomDisplaysRules.lists([known("a", room), known("b", gallery), known("c", gallery, here: false)],
                                            plugged: [], asking: "b")
        XCTAssertEqual(lists.here.map(\.name), ["a"])
        XCTAssertEqual(lists.away.map(\.name), ["c"])
    }

    func testOnePutOffWithTheXStillHasACard() {
        let lists = RoomDisplaysRules.lists([known("a", room)],
                                            plugged: [RoomAudienceDisplay(id: "a", name: "a"),
                                                      RoomAudienceDisplay(id: "n", name: "New")], asking: nil)
        XCTAssertEqual(lists.here.map(\.name), ["a", "New"])
        XCTAssertNil(lists.here[1].show)
    }

    func testDisplaysOfOneNameAreNumbered() {
        let lists = RoomDisplaysRules.lists([known("a", room, name: "LG"), known("b", gallery, here: false, name: "LG")],
                                            plugged: [], asking: nil)
        XCTAssertEqual(lists.here.map(\.name) + lists.away.map(\.name), ["LG 1", "LG 2"])
    }

    // MARK: Tiles

    private func setup(_ screens: Int) -> RoomSetup {
        var setup = RoomSetup()
        for _ in 1..<screens { setup.edit(.add) }
        return setup
    }

    func testADisplayCanBeTheAudienceScreenOneOfYoursOrNothing() {
        XCTAssertEqual(RoomDisplayOptions.screens(setup(1)).map(\.title),
                       ["Audience screen", "My screen", "New screen for me", "Nothing"])
        XCTAssertEqual(RoomDisplayOptions.screens(setup(1))[2].role, .mine("mine2"))
        XCTAssertEqual(RoomDisplayOptions.screens(setup(3)).map(\.title),
                       ["Audience screen", "My screen", "My second screen", "My third screen", "Nothing"])
    }

    func testTheTileForWhatItIsIsMarked() {
        let tiles = RoomDisplayOptions.screens(setup(2), current: .mine("mine2"))
        XCTAssertEqual(tiles.filter(\.chosen).map(\.title), ["My second screen"])
        XCTAssertEqual(RoomDisplayOptions.screens(setup(2)).filter(\.chosen).count, 0)
        XCTAssertEqual(RoomDisplayOptions.screens(setup(1), current: .nothing).filter(\.chosen).map(\.title), ["Nothing"])
    }

    // MARK: Presenters\u{2019} laptops

    private func laptops(selected: Bool, waiting: String? = nil, live: String? = nil) -> RoomAudience {
        var audience = RoomAudience()
        audience.laptop = RoomLaptopPanel(rows: [.init(slot: nil, title: "My Mac", detail: ""),
                                                 .init(slot: 1, title: "Maya\u{2019}s laptop", detail: "", selected: selected)],
                                          waiting: waiting, live: live, lost: nil)
        return audience
    }

    func testALaptopsCardGivesAndTakesTheAudience() {
        let idle = laptops(selected: false), waiting = laptops(selected: true, waiting: "Maya"),
            live = laptops(selected: true, live: "Maya")
        let first = { (a: RoomAudience) in RoomDisplaysRules.laptopCards(a)[0] }
        XCTAssertEqual(RoomDisplaysRules.press(.audience, on: first(idle), idle), [.laptop(1)])
        XCTAssertEqual(RoomDisplaysRules.press(.nothing, on: first(idle), idle), [])
        XCTAssertEqual(RoomDisplaysRules.press(.nothing, on: first(waiting), waiting), [.laptop(nil)])
        XCTAssertEqual(RoomDisplaysRules.press(.nothing, on: first(live), live), [.turnOffLaptop])
    }

    func testARememberedLaptopIsShownBeforeAnyoneJoinsAndCanBeCalledOff() {
        let nobody = RoomAudience()
        XCTAssertEqual(RoomDisplaysRules.laptopCards(nobody), [])
        let cards = RoomDisplaysRules.laptopCards(nobody, remembered: true)
        XCTAssertEqual(cards.map(\.name), ["Presenter\u{2019}s laptop"])
        XCTAssertEqual(cards.first?.chosen, .audience)
        XCTAssertEqual(RoomDisplaysRules.press(.nothing, on: cards[0], nobody), [.laptop(nil)])
        XCTAssertEqual(RoomDisplaysRules.press(.audience, on: cards[0], nobody), [])
        // Their own card takes its place once they are here.
        let here = laptops(selected: true, waiting: "Maya")
        XCTAssertEqual(RoomDisplaysRules.laptopCards(here, remembered: true).map(\.name), ["Maya\u{2019}s laptop"])
    }

    func testALostLaptopSaysSoWithTheWayBack() {
        var audience = RoomAudience()
        var panel = RoomLaptopPanel(rows: [.init(slot: nil, title: "My Mac", detail: "")], waiting: nil, live: nil,
                                    lost: "It came off.")
        panel.lostName = "Maya"
        audience.laptop = panel
        let cards = RoomDisplaysRules.laptopCards(audience)
        XCTAssertEqual(cards.map(\.takeBack), [true])
        XCTAssertEqual(cards.first?.line, "It came off.")
    }

    // MARK: Edit layout

    private let room2 = UUID()

    private func owned(_ id: String, _ roles: [RoomLayoutRole], name: String) -> RoomOwnLayout {
        var layout = RoomOwnLayout(name: name, parts: roles.map {
            RoomLayoutPart(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        })
        layout.id = id
        return layout
    }

    private func facts(own: [RoomOwnLayout] = [], settings: Bool = false, _ change: (inout RoomSetup) -> Void = { _ in })
        -> RoomDisplaysRules.EditFacts {
        var setup = RoomSetup()
        setup.ownLayouts = own
        change(&setup)
        return .init(room: room2, setup: setup, fromSettings: settings)
    }

    func testAScreensReadyMadeLayoutOpensAsACopyForItInTheDisplaysShape() throws {
        let facts = facts { setup in
            setup.edit(.add)
            setup.edit(.layout("mine2", [.speaker, .chat], own: nil))
        }
        let made = try XCTUnwrap(RoomDisplaysRules.request(.mine("mine2"), display: "DELL", shape: 9.0 / 16, facts))
        XCTAssertTrue(made.isNew && made.forMine)
        XCTAssertEqual(made.screen, "mine2")
        XCTAssertEqual(made.heading, "DELL")
        XCTAssertEqual(made.nothingYet, "Add something to see.")
        var other = made
        other.place = .recording
        XCTAssertEqual(other.nothingYet, "Add something to record.")
        other.place = .audience
        XCTAssertEqual(other.nothingYet, "Add something to show.", "an audience screen is not a recording")
        XCTAssertEqual(made.canvasShape, 9.0 / 16, accuracy: 0.001)
        XCTAssertEqual(Set(RoomMineLayouts.pieces(made.layout)), [.speaker, .chat])
        for part in made.layout.parts {
            XCTAssertTrue(part.rect.x >= 0 && part.rect.x + part.rect.w <= 1.001)
            XCTAssertTrue(part.rect.y >= 0 && part.rect.y + part.rect.h <= 1.001)
        }
    }

    func testAScreensOwnLayoutOpensItselfAndAskedWithNoDisplayIsCalledByTheScreen() throws {
        let own = owned("o", [.chat], name: "Mine")
        let facts = facts(own: [own], settings: true) { $0.edit(.layout("mine", [.chat], own: "o")) }
        let made = try XCTUnwrap(RoomDisplaysRules.request(.mine("mine"), facts))
        XCTAssertFalse(made.isNew)
        XCTAssertEqual(made.layout.id, "o")
        XCTAssertEqual(made.heading, "My screen")
        XCTAssertNil(RoomDisplaysRules.request(.nothing, facts))
    }

    func testTheAudienceScreenAlwaysHasALayoutToEdit() throws {
        let made = try XCTUnwrap(RoomDisplaysRules.request(.audience, display: "TV", shape: 4.0 / 3, facts(settings: true)))
        XCTAssertTrue(made.forAudience && made.isNew && made.fromSettings)
        XCTAssertNil(made.screen)
        XCTAssertEqual(made.heading, "TV")
        XCTAssertEqual(made.canvasShape, 4.0 / 3, accuracy: 0.001)
    }

    func testTheOtherDisplaysWithTheSameScreenAreNamed() {
        var mine = known("d", gallery), away = known("e", gallery, here: false)
        (mine.role, away.role) = ("mine", "mine")
        let all = [known("a", room), known("b", room, name: "DELL U2720Q"), known("c", room, here: false), mine, away]
        XCTAssertEqual(RoomDisplaysRules.shownOn(.mine("mine"), known: all), "On d and e.")
    }

    func testAClosedRoomsAudienceDisplaysShowItsOneLayout() {
        let out = RoomDisplaysRules.onePicture([known("a", room), known("b", gallery)], layout: "own:x")
        XCTAssertEqual(out.map(\.show), [.audience(layout: "own:x"), gallery])
    }

    /// A closed card says where its screen is, in one line.
    func testAClosedCardSaysWhereItsScreenIs() {
        func on(_ id: String, _ name: String, here: Bool) -> DisplayKnown {
            DisplayKnown(id: id, name: name, show: gallery, isHere: here, role: "mine")
        }
        func line(_ known: [DisplayKnown], open: Bool = true, window: Bool? = nil) -> String? {
            RoomDisplaysRules.whereShown(.mine("mine"), known: known, knowsPlugged: open, window: window)
        }
        XCTAssertEqual(line([on("a", "DELL", here: true)]), "On DELL")
        XCTAssertEqual(line([on("a", "DELL", here: true), on("b", "LG TV", here: true)]), "On 2 displays")
        XCTAssertEqual(line([on("a", "DELL", here: false)]), "Not plugged in")
        XCTAssertEqual(line([]), "Not plugged in")
        XCTAssertNil(line([], window: true), "it is a window on this Mac")
        XCTAssertEqual(line([on("a", "DELL", here: false)], open: false), "On DELL", "a closed room says where it was")
        XCTAssertNil(line([], open: false))
    }

    func testEachScreenSaysWhetherItCanBeUsed() {
        XCTAssertEqual(RoomDisplaysRules.useLine(gallery), "Only you see this. You can click and type in it.")
        XCTAssertEqual(RoomDisplaysRules.useLine(room), "Everyone sees this. It only shows, nothing can be clicked.")
        XCTAssertNil(RoomDisplaysRules.useLine(.nothing))
        let mine = RoomLayoutEditRequest(room: room2, layout: owned("o", [.chat], name: "M"), isNew: false, place: .recording)
        XCTAssertNil(mine.useLine)
    }
}

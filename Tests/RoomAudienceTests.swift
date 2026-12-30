import CoreImage
import SwiftUI
import XCTest

final class RoomAudienceTests: XCTestCase {
    private func blocked(guest: String? = nil, on: Bool = true, signIn: String? = nil, recording: Bool = true,
                         code: Bool = true) -> String? {
        RoomAudienceRules.codeBlocked(guestReason: guest, questionsOn: on, signInReason: signIn,
                                      recording: recording, hasCode: code)
    }

    func testCodeAndQuestionNeedQuestionsRunning() {
        XCTAssertNil(blocked())
        XCTAssertEqual(blocked(guest: "guest"), "guest")
        XCTAssertNotNil(blocked(on: false))
        XCTAssertEqual(blocked(signIn: "sign in"), "sign in")
        XCTAssertNotEqual(blocked(recording: false, code: false), blocked(code: false))
    }

    private typealias Part = RoomAudiencePart
    private let every = Set(RoomAudiencePart.allCases)
    /// Everything there.
    private let all = RoomAudienceFacts(roomPicture: true, sharing: true, separateRecording: true, people: true, chat: true,
                                        questionsOn: true, questionWaits: true, picture: true)

    private func lit(_ wanted: Set<Part>, _ there: Set<Part>, _ now: RoomAudienceNow = RoomAudienceNow()) -> Set<Part> {
        RoomAudienceRules.shown(wanted, there, now)
    }

    func testFactsToTiles() {
        let off = "off"
        let table: [(RoomAudienceFacts, Set<Part>)] = [
            (RoomAudienceFacts(askReason: off), []),
            (RoomAudienceFacts(people: true, askReason: off), [.people]),
            (RoomAudienceFacts(sharing: true, askReason: off), [.sharedScreen]),
            (RoomAudienceFacts(sharing: true, chat: true, askReason: off), [.sharedScreen, .chat]),
            (RoomAudienceFacts(separateRecording: true, askReason: off), [.recording]),
            (RoomAudienceFacts(questionsOn: true, askReason: off), []),
            (RoomAudienceFacts(questionsOn: true, questionWaits: true, askReason: off), [.questions]),
            (RoomAudienceFacts(questionsOn: true, questionUp: true, askReason: off), [.questions]),
            (RoomAudienceFacts(questionsOn: true, questionsReason: "sign in", questionWaits: true, askReason: off), []),
            (RoomAudienceFacts(), [.code]),
            (all, every),
        ]
        for (facts, tiles) in table { XCTAssertEqual(RoomAudienceRules.there(facts), tiles, "\(facts)") }
    }

    /// A wanted thing that is not there stays wanted, and goes up when it comes.
    func testWhatIsWantedIsKeptWhileItIsMissing() {
        let wanted: Set<Part> = [.sharedScreen, .chat, .questions]
        XCTAssertEqual(lit(wanted, [.people]), [])
        XCTAssertEqual(lit(wanted, [.people, .chat]), [.chat])
        XCTAssertEqual(lit(wanted, every), wanted)
        var show = RoomAudienceShow(wanted: wanted), now = RoomAudienceNow()
        RoomAudienceRules.press(.people, &show, &now, there: [.people])
        XCTAssertEqual(show.wanted, wanted.union([.people]))
        RoomAudienceRules.press(.people, &show, &now, there: [.people])
        XCTAssertEqual(show.wanted, wanted)
    }

    /// Alone, with Chat chosen: nothing shows until the host writes, and that first line does. Older lines never do.
    func testTheHostAloneCanWriteToTheScreen() {
        func line(_ id: String) -> RoomChatLine { RoomChatLine(id: id, name: "You", text: id, toEveryone: true) }
        func there(_ lines: [RoomChatLine]) -> Set<Part> {
            RoomAudienceRules.there(RoomAudienceFacts(chat: RoomAudienceRules.chatThere(hasRemote: false, lines: lines), askReason: "off"))
        }
        XCTAssertEqual(lit([.chat], there([])), [], "chosen, nothing written and nobody here: rest, quietly")
        XCTAssertEqual(lit([.chat], there([line("a")])), [.chat])
        var toOne = line("p"), unknown = line("u")
        toOne.partner = "helper:1"; unknown.toEveryone = false
        XCTAssertEqual(lit([.chat], there([toOne, unknown])), [], "private lines alone offer the audience nothing")
        XCTAssertTrue(RoomAudienceRules.chatThere(hasRemote: true, lines: []))

        var chat = RoomAudienceChat()
        chat.follow(wantedOnScreen: true, [])
        chat.follow(wantedOnScreen: true, [line("first")])
        XCTAssertEqual(RoomAudienceRules.screenLines([line("first")], before: chat.before ?? [], removed: []).map(\.id), ["first"])

        chat.follow(wantedOnScreen: false, [line("first")])
        chat.follow(wantedOnScreen: true, [line("first")])
        chat.follow(wantedOnScreen: true, [line("first"), line("next")])
        XCTAssertEqual(RoomAudienceRules.screenLines([line("first"), line("next")], before: chat.before ?? [], removed: []).map(\.id), ["first", "next"])
    }

    /// Day 30: what was said while chat had been on the screen stays, however the screen goes and comes (a laptop
    /// rejoins, the layout is changed, chat is taken off and put back). Only what came before the first time is left out.
    func testAHelloSurvivesARejoin() {
        func line(_ id: String) -> RoomChatLine { RoomChatLine(id: id, name: "Priya", text: id, toEveryone: true) }
        var chat = RoomAudienceChat()
        chat.follow(wantedOnScreen: false, [line("old")])
        chat.follow(wantedOnScreen: true, [line("old")])
        chat.follow(wantedOnScreen: true, [line("old"), line("hello")])
        chat.follow(wantedOnScreen: false, [line("old"), line("hello")])
        chat.follow(wantedOnScreen: true, [line("old"), line("hello")])
        var secret = line("secret"); secret.partner = "helper:1"
        let lines = [line("old"), line("hello"), secret, line("gone")]
        XCTAssertEqual(RoomAudienceRules.screenLines(lines, before: chat.before ?? [], removed: ["gone"]).map(\.id), ["hello"])
        XCTAssertEqual(RoomAudienceRules.noChatLines, "No messages yet")
    }

    func testTheRecordingIsAWholePicture() {
        var show = RoomAudienceShow(wanted: [.sharedScreen, .people, .chat]), now = RoomAudienceNow()
        RoomAudienceRules.press(.recording, &show, &now, there: every)
        XCTAssertEqual(show.wanted, [.recording, .chat])
        RoomAudienceRules.press(.people, &show, &now, there: every)
        XCTAssertEqual(show.wanted, [.people, .chat])
    }

    /// With no layout of its own the recording is stood in for: by the share, else the people, else nothing.
    func testTheRecordingWithoutItsOwnLayout() {
        let wanted: Set<Part> = [.recording, .chat]
        XCTAssertEqual(lit(wanted, every), [.recording, .chat])
        XCTAssertEqual(lit(wanted, [.sharedScreen, .people, .chat]), [.sharedScreen, .chat])
        XCTAssertEqual(lit(wanted, [.people, .chat]), [.people, .chat])
        XCTAssertEqual(lit(wanted, []), [])
        // What stands in is what a press changes.
        var show = RoomAudienceShow(wanted: wanted), now = RoomAudienceNow()
        RoomAudienceRules.press(.sharedScreen, &show, &now, there: [.sharedScreen, .people, .chat])
        XCTAssertEqual(show.wanted, [.chat])
        show.wanted = wanted
        RoomAudienceRules.press(.people, &show, &now, there: [.sharedScreen, .people, .chat])
        XCTAssertEqual(show.wanted, [.sharedScreen, .people, .chat])
    }

    func testAShareStartingAndEnding() {
        let without: Set<Part> = [.people, .chat, .code], sharing = without.union([.sharedScreen])
        func after(_ wanted: Set<Part>, blank: Bool = false) -> (Set<Part>, Set<Part>) {
            var now = RoomAudienceNow(blank: blank)
            RoomAudienceRules.follow(&now, wanted, without)
            RoomAudienceRules.follow(&now, wanted, sharing)
            let up = lit(wanted, sharing, now)
            RoomAudienceRules.follow(&now, wanted, without)
            return (up, lit(wanted, without, now))
        }
        // At rest, or with only the code up, the share goes up by itself and leaves as it came.
        XCTAssertEqual(after([]).0, [.sharedScreen])
        XCTAssertEqual(after([]).1, [])
        XCTAssertEqual(after([.code]).0, [.sharedScreen, .code])
        XCTAssertEqual(after([.code]).1, [.code])
        // Blank counts as rest, and the share is all there is.
        XCTAssertEqual(after([.people], blank: true).0, [.sharedScreen])
        XCTAssertEqual(after([.people], blank: true).1, [])
        // Something else up: the tile appears and the host decides.
        XCTAssertEqual(after([.people]).0, [.people])
        // Wanted already: it is up whenever it is there.
        XCTAssertEqual(after([.sharedScreen, .people]).0, [.sharedScreen, .people])
    }

    func testBlankIsForNowOnly() {
        var show = RoomAudienceShow(wanted: [.people, .chat]), now = RoomAudienceNow(blank: true)
        XCTAssertEqual(lit(show.wanted, every, now), [])
        XCTAssertEqual(show.wanted, [.people, .chat])
        // Every tile reads off, so a press starts again from nothing.
        RoomAudienceRules.press(.chat, &show, &now, there: every)
        XCTAssertEqual(show.wanted, [.chat])
        XCTAssertFalse(now.blank)
    }

    func testADropUnderTwoSecondsIsHeld() {
        var hold = RoomAudienceHold()
        XCTAssertFalse(hold.holds(false, at: 0))
        XCTAssertTrue(hold.holds(true, at: 10))
        XCTAssertTrue(hold.holds(false, at: 11.9))
        XCTAssertTrue(hold.isWaiting(at: 11.9))
        XCTAssertFalse(hold.holds(false, at: 12))
        XCTAssertFalse(hold.isWaiting(at: 12))
    }

    func testAQuestionTakesThePageOnlyAtRest() {
        let up = RoomAudienceFacts(questionsOn: true, questionUp: true)
        XCTAssertTrue(RoomAudienceRules.questionTakesPage([], up))
        XCTAssertTrue(RoomAudienceRules.questionTakesPage([.code], up))
        for part: Part in [.sharedScreen, .people, .chat, .questions] {
            XCTAssertFalse(RoomAudienceRules.questionTakesPage([part], up), "\(part)")
        }
        XCTAssertFalse(RoomAudienceRules.questionTakesPage([], RoomAudienceFacts()))
    }

    func testEveryOldSavedRoomOpens() throws {
        func read(_ json: String) throws -> Set<Part> {
            try JSONDecoder().decode(RoomAudienceShow.self, from: Data(json.utf8)).wanted
        }
        XCTAssertEqual(try read(#"{"main":"sharedScreen","corner":true}"#), [.room], "never adjusted")
        XCTAssertEqual(try read(#"{"main":"sharedScreen","beside":"chat","corner":false}"#), [.sharedScreen, .chat])
        XCTAssertEqual(try read(#"{"main":"recording","questionsBeside":true,"chatBeside":true,"corner":true}"#),
                       [.recording, .questions, .chat])
        XCTAssertEqual(try read(#"{"main":"people","chatBeside":true,"corner":true}"#), [.people])
        XCTAssertEqual(try read(#"{"main":"allQuestions"}"#), [.questions])
        XCTAssertEqual(try read(#"{"main":"thisQuestion"}"#), [.questions])
        XCTAssertEqual(try read(#"{"main":"code","codeKind":"join"}"#), [.code])
        // Blank is not kept, and an empty or unknown value is no failure.
        XCTAssertEqual(try read(#"{"main":"blank"}"#), [.room])
        XCTAssertEqual(try read("{}"), [.room])
        XCTAssertEqual(try read(#"{"parts":["chat","later"]}"#), [.chat])
        let kept = RoomAudienceShow(wanted: [.people, .chat])
        XCTAssertEqual(try JSONDecoder().decode(RoomAudienceShow.self, from: JSONEncoder().encode(kept)), kept)
    }

    func testTheTilesFillTheirRows() {
        for count in 0...Part.allCases.count {
            let tiles = Array(Part.allCases.prefix(count))
            let rows = RoomAudienceRules.rows(tiles)
            XCTAssertEqual(rows.flatMap { $0 }, tiles)
            XCTAssertTrue(rows.allSatisfy { count < 4 || (2...3).contains($0.count) }, "\(rows)")
        }
        XCTAssertEqual(RoomAudienceRules.rows(Array(1...6), columns: 2), [[1, 2], [3, 4], [5, 6]])
        XCTAssertEqual(RoomAudienceRules.rows(Array(1...3), columns: 2), [[1, 2], [3]])
        XCTAssertEqual(Part.code.title, "Code to ask")
    }

    /// A face keeps its place; a new speaker takes the quietest one's, after a second, not too often.
    func testWhoIsInTheColumn() {
        var faces = RoomAudienceFaces()
        let room = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(faces.step(room, talking: [], slots: 3, at: 0), ["a", "b", "c"])
        XCTAssertEqual(faces.step(room, talking: ["d"], slots: 3, at: 10), ["a", "b", "c"])
        XCTAssertEqual(faces.step(room, talking: ["d"], slots: 3, at: 11.1), ["d", "b", "c"])
        _ = faces.step(room, talking: ["e"], slots: 3, at: 12)
        XCTAssertEqual(faces.step(room, talking: ["e"], slots: 3, at: 13.5), ["d", "b", "c"])
        XCTAssertEqual(faces.step(room, talking: ["e"], slots: 3, at: 15.5), ["d", "e", "c"])
        XCTAssertEqual(faces.step(room, talking: [], slots: 1, at: 20), ["e"])
        XCTAssertEqual(faces.step(["a"], talking: [], slots: 3, at: 21), ["a"])
    }

    func testOnlyOpenChatSinceItWentUpGoesOnTheScreen() {
        var secret = RoomChatLine(id: "p", name: "A", text: "psst")
        secret.privateWith = "You"
        var file = RoomChatLine(id: "f", name: "A", text: "")
        file.file = RoomChatFile(name: "a.pdf", size: "1 KB", state: .sent)
        var own = RoomChatLine(id: "q", name: "You", text: "bot")
        own.quiet = true
        file.toEveryone = true
        own.toEveryone = true
        let lines = [RoomChatLine(id: "old", name: "A", text: "before", toEveryone: true), secret, file, own,
                     RoomChatLine(id: "off", name: "A", text: "rude", toEveryone: true),
                     RoomChatLine(id: "new", name: "A", text: "hello", toEveryone: true)]
        XCTAssertEqual(RoomAudienceRules.screenLines(lines, before: ["old"], removed: ["off"]).map(\.id), ["new"])
    }
}

/// Day 19: nothing of the page before is left on the audience screen. `ImageRenderer.cgImage` handed back what it had
/// drawn last for a page with nothing over it, so People's name tags stayed on Chat.
@MainActor final class RoomAudiencePictureTests: XCTestCase {
    private let size = CGSize(width: 640, height: 360)
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    private struct Page: View {
        let tags: Bool
        var body: some View {
            ZStack(alignment: .topLeading) {
                if tags { Text("Maya and Omar").font(.system(size: 30)).padding(8).background(.black).offset(x: 40, y: 280) }
            }
            .frame(width: 640, height: 360, alignment: .topLeading)
        }
    }

    private func bytes(_ image: CIImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(size.width * size.height) * 4)
        context.render(image, toBitmap: &out, rowBytes: Int(size.width) * 4, bounds: CGRect(origin: .zero, size: size),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return out
    }

    private func marked(_ image: CIImage) -> Int {
        let data = bytes(image)
        return stride(from: 3, to: data.count, by: 4).reduce(0) { $0 + (data[$1] != 0 ? 1 : 0) }
    }

    func testAPageWithNothingOnItIsClearEveryTime() throws {
        var held: [CIImage] = []
        for turn in 0..<60 {
            let tags = turn % 3 != 0
            let image = try XCTUnwrap(RoomAudienceFeed.picture(of: Page(tags: tags), size: size))
            if tags { XCTAssertGreaterThan(marked(image), 1000) } else { XCTAssertEqual(marked(image), 0, "turn \(turn)") }
            held = Array((held + [image]).suffix(turn % 3))
        }
    }

    /// People to Chat and back, as the projector composes and fades it.
    func testNothingOfTheLastPageIsLeftOnceTheFadeIsOver() throws {
        let under = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        let feed = RoomAudienceFeed()
        let white = bytes(under)
        for turn in 0..<20 {
            let people = turn % 2 == 0
            // What `LiveAudiencePicture` hands over: `over` only where there is something over it.
            let content = RoomAudienceFeed.Content(key: people ? "people" : "chat", under: under,
                                                   over: RoomAudienceFeed.picture(of: Page(tags: people), size: size), size: size)
            let composed = RoomAudienceFeed.compose(content, screen: nil, me: nil)
            let at = Double(turn) * 10
            _ = feed.faded(composed, key: content.key, at: at)
            let after = bytes(feed.faded(composed, key: content.key, at: at + RoomAudienceFeed.fade + 0.1))
            XCTAssertEqual(after == white, !people, "turn \(turn)")
        }
    }

    // MARK: Same as the room (day 22)

    func testANewRoomsAudienceScreenIsTheRoom() throws {
        XCTAssertEqual(RoomAudienceShow().wanted, [.room])
        XCTAssertEqual(RoomSetup().audience.wanted, [.room])
        func read(_ json: String) throws -> Set<RoomAudiencePart> {
            try JSONDecoder().decode(RoomAudienceShow.self, from: Data(json.utf8)).wanted
        }
        // Never adjusted, in either old form.
        XCTAssertEqual(try read(#"{"parts":["code","sharedScreen"]}"#), [.room])
        XCTAssertEqual(try read(#"{"main":"sharedScreen","corner":true}"#), [.room])
        XCTAssertEqual(try read(#"{"parts":["sharedScreen"]}"#), [.sharedScreen])
        XCTAssertEqual(try read(#"{"parts":["recording"]}"#), [.recording])
        XCTAssertEqual(try read(#"{"parts":[]}"#), [])
        // The same two chosen since are the host\u{2019}s own.
        let chosen = try JSONEncoder().encode(RoomAudienceShow(wanted: [.sharedScreen, .code]))
        XCTAssertEqual(try JSONDecoder().decode(RoomAudienceShow.self, from: chosen).wanted, [.sharedScreen, .code])
    }

    func testTheRoomIsChangedOnTopAndOneWholePictureAtATime() {
        let there: Set<RoomAudiencePart> = [.room, .sharedScreen, .recording, .people, .chat, .code]
        var show = RoomAudienceShow(), now = RoomAudienceNow()
        RoomAudienceRules.press(.chat, &show, &now, there: there)
        RoomAudienceRules.press(.people, &show, &now, there: there)
        XCTAssertEqual(show.wanted, [.people, .chat], "the people are in the room\u{2019}s picture already")
        RoomAudienceRules.press(.sharedScreen, &show, &now, there: there)
        XCTAssertEqual(show.wanted, [.sharedScreen, .chat, .people])
        RoomAudienceRules.press(.recording, &show, &now, there: there)
        XCTAssertEqual(show.wanted, [.recording, .chat])
        RoomAudienceRules.press(.room, &show, &now, there: there)
        XCTAssertEqual(show.wanted, [.room, .chat])
        // A share does not take the room\u{2019}s place: it is in the room\u{2019}s picture.
        RoomAudienceRules.follow(&now, [.room], [.room, .sharedScreen])
        XCTAssertFalse(now.brought)
    }

    func testSameAsRecordingAloneReadsSameAsTheRoom() {
        let one: Set<RoomAudiencePart> = [.room, .people]
        XCTAssertEqual(RoomAudienceRules.shown([.recording, .chat], one.union([.chat])), [.room, .chat])
        var setup = RoomSetup()
        setup.audience.wanted = [.recording]
        XCTAssertFalse(RoomSetupRules.parts(setup).contains(.recording))
        XCTAssertEqual(RoomSetupRules.wanted(setup), [.room])
        setup.separateRecording = true
        XCTAssertEqual(RoomSetupRules.parts(setup).prefix(2), [.room, .recording])
        XCTAssertEqual(RoomSetupRules.wanted(setup), [.recording])
        // Put on the screen with nothing separate, it stays as kept until the host presses.
        var show = RoomAudienceShow(wanted: [.recording]), now = RoomAudienceNow()
        RoomAudienceRules.press(.room, &show, &now, there: one)
        XCTAssertEqual(show.wanted, [])
    }

    func testTheRoomOffersWhatIsThereAndWhatIsChosen() {
        let there: Set<RoomAudiencePart> = [.room, .people]
        var show = RoomAudienceShow(wanted: [.room, .chat]), now = RoomAudienceNow()
        let tiles = RoomAudienceRules.tiles(show.wanted, there, now, separate: false)
        XCTAssertEqual(tiles.offered, [.room, .people, .chat])
        XCTAssertEqual(tiles.waiting, [.chat])
        // Pressed while nothing of it is there, it comes off.
        RoomAudienceRules.press(.chat, &show, &now, there: there)
        XCTAssertEqual(show.wanted, [.room])
        XCTAssertEqual(RoomAudienceRules.tiles([.recording], there, now, separate: false).waiting, [])
        // The recording waiting: taken off, what stood in stays up.
        show.wanted = [.recording]
        XCTAssertEqual(RoomAudienceRules.tiles(show.wanted, there, now, separate: true).offered, [.room, .recording, .people])
        RoomAudienceRules.press(.recording, &show, &now, there: there)
        XCTAssertEqual(show.wanted, [.room])
    }

    func testNobodyIsOnTheAudienceScreenTwice() throws {
        let there: Set<RoomAudiencePart> = [.room, .recording, .sharedScreen, .people, .chat, .questions, .code]
        // Whatever is pressed, in any order, from anywhere.
        var states: Set<Set<RoomAudiencePart>> = [[.room]], seen = states
        while !states.isEmpty {
            var next: Set<Set<RoomAudiencePart>> = []
            for wanted in states {
                for part in there {
                    var show = RoomAudienceShow(wanted: wanted), now = RoomAudienceNow()
                    RoomAudienceRules.press(part, &show, &now, there: there)
                    XCTAssertFalse(show.wanted.contains(.people) && !show.wanted.isDisjoint(with: [.room, .recording]),
                                   "\(wanted) then \(part)")
                    if !seen.contains(show.wanted) { next.insert(show.wanted); seen.insert(show.wanted) }
                }
            }
            states = next
        }
        XCTAssertTrue(seen.contains([.sharedScreen, .people]), "a shared screen has no faces")
        // Saved with both, it keeps the whole picture.
        for (saved, kept) in [(#"{"parts":["people","room","chat"],"rooms":true}"#, Set<RoomAudiencePart>([.room, .chat])),
                              (#"{"parts":["people","recording"]}"#, [.recording])] {
            XCTAssertEqual(try JSONDecoder().decode(RoomAudienceShow.self, from: Data(saved.utf8)).wanted, kept, saved)
        }
        // However it came about, and with any of it missing: a stand-in or a held share too.
        for wanted: Set<RoomAudiencePart> in [[.room, .people], [.recording, .people]] {
            for missing: Set<RoomAudiencePart> in [[], [.recording], [.recording, .room], [.sharedScreen]] {
                let lit = RoomAudienceRules.shown(wanted, there.subtracting(missing))
                XCTAssertFalse(lit.contains(.people) && !lit.isDisjoint(with: [.room, .recording]), "\(wanted) - \(missing)")
            }
        }
        var setup = RoomSetup()
        RoomSetupRules.press(RoomAudiencePart.people, &setup)
        XCTAssertEqual(setup.audience.wanted, [.people])
        RoomSetupRules.press(RoomAudiencePart.room, &setup)
        XCTAssertEqual(setup.audience.wanted, [.room])
    }

    func testTheRoomIsTheWholePage() {
        let page = CGSize(width: 1920, height: 1080)
        let alone = AudienceScreenLayout.arrange(page: page, parts: [.room], people: 3, aspect: 16.0 / 9)
        XCTAssertEqual(alone.screen, CGRect(origin: .zero, size: page))
        XCTAssertTrue(alone.people.isEmpty)
        let beside = AudienceScreenLayout.arrange(page: page, parts: [.room, .chat], people: 3, aspect: 16.0 / 9)
        XCTAssertNotNil(beside.chat)
        XCTAssertLessThan(beside.screen?.width ?? 0, page.width)
    }
}

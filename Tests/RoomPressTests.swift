import XCTest

/// Step 17, part B: presses that did nothing, cards that did not come forward, and people nobody saw.
final class RoomPressTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    private func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func swift(under folder: String, without: [String] = []) throws -> String {
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
        var all = ""
        for case let url as URL in walk where url.pathExtension == "swift" {
            if without.contains(where: { url.path.contains($0) }) { continue }
            all += try String(contentsOf: url, encoding: .utf8) + "\n"
        }
        return all
    }

    private func matches(_ pattern: String, in text: String) throws -> Set<String> {
        let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range(at: 1), in: text)!])
        })
    }

    // MARK: A button and what it does

    /// Why a button the views hold may stay unconnected: it is never on screen in the app.
    private enum Never {
        /// Hidden by this extra, which the live store lists in `notYet`.
        case hidden(String)
        /// The live side never does what would show it: this text is nowhere in it.
        case never(String)
        /// Not a button.
        case noButton
    }

    private static let unconnected: [String: Never] = [
        "inviteToRoom": .hidden("invite"), "scheduleRoom": .hidden("schedule"),
        "toggleSelfBubble": .hidden("selfBubble"),
        "markSection": .hidden("sections"),
        "showMyCamera": .never("kind: .waitingForShare"),
    ]

    func testEveryButtonThatShowsIsConnected() throws {
        let declared = try matches(#"^    var (\w+): [^=\n]*-> Void"#, in: text("App/UI/Rooms/Store/RoomActions.swift")
            + text("App/UI/Rooms/Store/RoomAudienceRules.swift"))
        XCTAssertGreaterThan(declared.count, 60)
        let views = try swift(under: "App/UI/Rooms", without: ["/Store/", "/Live/"])
        let live = try swift(under: "App/UI/Rooms/Live") + text("App/UI/Rooms/RoomsScreen.swift")
        let used = try matches(#"\b(?:actions|full)(?:\.audience|\.pictures)?\.(\w+)\b"#, in: views)
        let connected = try matches(#"\ba(?:ctions)?(?:\.audience|\.pictures)?\.(\w+) = "#, in: live)
        let loose = declared.intersection(used).subtracting(connected)
        XCTAssertEqual(loose.subtracting(Self.unconnected.keys).sorted(), [], "a press that does nothing: connect it or remove its button")

        let store = try text("App/UI/Rooms/Live/LiveRoomStore.swift")
        let notYet = try XCTUnwrap(store.range(of: #"notYet: Set<RoomExtra> = \[[^\]]*\]"#, options: .regularExpression).map { String(store[$0]) })
        let liveOnly = try swift(under: "App/UI/Rooms/Live")
        for (name, why) in Self.unconnected where loose.contains(name) {
            switch why {
            case .hidden(let extra): XCTAssertTrue(notYet.contains(".\(extra)"), "\(name) shows: .\(extra) is not hidden")
            case .never(let sign): XCTAssertFalse(liveOnly.contains(sign), "\(name) can show now: connect it")
            case .noButton: break
            }
        }
    }

    /// Every press there is, whether or not a view holds it yet: the room's, its settings' and the audience screen's.
    func testEveryPressIsNamedAndDoesSomething() throws {
        let store = try text("App/UI/Rooms/Store/RoomActions.swift")
        let pictures = try XCTUnwrap(store.range(of: "struct RoomPictureActions"))
        let setup = try XCTUnwrap(store.range(of: "struct RoomSetupActions"))
        let own = try XCTUnwrap(store.range(of: "struct RoomOwnActions"))
        let main = try XCTUnwrap(store.range(of: "struct RoomActions {"))
        let faces = try XCTUnwrap(store.range(of: "struct RoomFacesActions"))
        let gallery = try XCTUnwrap(store.range(of: "struct RoomGalleryActions"))
        let audience = try text("App/UI/Rooms/Store/RoomAudienceRules.swift")
        let other = try XCTUnwrap(audience.range(of: "struct RoomAudienceActions"))
        let after = try text("App/UI/Rooms/Store/RoomAfterValues.swift")
        let afterPresses = try XCTUnwrap(after.range(of: "struct RoomAfterActions"))
        let youtube = try text("App/UI/Rooms/Store/RoomYouTubeValues.swift")
        let youtubePresses = try XCTUnwrap(youtube.range(of: "struct RoomYouTubeActions"))
        let press = #"^    var (\w+)(?:: [^=\n]*->| = \{)"#
        let groups = ["": try matches(press, in: String(store[main.lowerBound...])),
                      "pictures.": try matches(press, in: String(store[pictures.lowerBound...])
                        .components(separatedBy: "\n}")[0]),
                      "setup.": try matches(press, in: String(store[setup.lowerBound..<own.lowerBound])),
                      "own.": try matches(press, in: String(store[own.lowerBound..<main.lowerBound])),
                      "faces.": try matches(press, in: String(store[faces.lowerBound...])
                        .components(separatedBy: "\n}")[0]),
                      "gallery.": try matches(press, in: String(store[gallery.lowerBound...])
                        .components(separatedBy: "\n}")[0]),
                      "after.": try matches(press, in: String(after[afterPresses.lowerBound...])
                        .components(separatedBy: "\n}")[0]),
                      "youtube.": try matches(press, in: String(youtube[youtubePresses.lowerBound...])
                        .components(separatedBy: "\n}")[0]),
                      "audience.": try matches(press, in: String(audience[other.lowerBound...])
                        .components(separatedBy: "\n}")[0])]
        // Nothing read past: not presses are the eight groups themselves (`own` is in Room settings too) and `overOtherApps`.
        XCTAssertEqual(groups[""]?.count, Mirror(reflecting: RoomActions()).children.count - 9)
        XCTAssertEqual(groups["pictures."]?.count, Mirror(reflecting: RoomPictureActions()).children.count)
        XCTAssertEqual(groups["setup."]?.count, Mirror(reflecting: RoomSetupActions()).children.count - 1)
        XCTAssertEqual(groups["own."]?.count, Mirror(reflecting: RoomOwnActions()).children.count)
        XCTAssertEqual(groups["faces."]?.count, Mirror(reflecting: RoomFacesActions()).children.count)
        XCTAssertEqual(groups["gallery."]?.count, Mirror(reflecting: RoomGalleryActions()).children.count)
        XCTAssertEqual(groups["after."]?.count, Mirror(reflecting: RoomAfterActions()).children.count)
        XCTAssertEqual(groups["youtube."]?.count, Mirror(reflecting: RoomYouTubeActions()).children.count)
        XCTAssertEqual(groups["audience."]?.count, Mirror(reflecting: RoomAudienceActions()).children.count)
        let declared = Set(groups.flatMap { prefix, names in names.map { prefix + $0 } })
        let live = try swift(under: "App/UI/Rooms/Live") + text("App/UI/Rooms/RoomsScreen.swift")
        // The audience screen's two files fill its own struct, so their presses carry no "audience." of their own.
        let theirs = try text("App/UI/Rooms/Live/LiveRoomAudience.swift") + text("App/UI/Rooms/Live/RoomAudienceScreens.swift")
        // Both `own` groups are filled by one function, on their own struct.
        let presses = try text("App/UI/Rooms/Live/RoomSetupPresses.swift")
        let ownFill = try XCTUnwrap(presses.range(of: "var a = RoomOwnActions()"))
        let ownPresses = try matches(#"(?<![\w.])a\.(\w+) = "#, in: String(presses[ownFill.lowerBound...]).components(separatedBy: "return a")[0])
        let connected = try matches(#"(?<![\w.])a(?:ctions)?\.((?:setup\.|audience\.|pictures\.|faces\.|gallery\.|after\.|youtube\.)?\w+) = "#, in: live)
            .union(matches(#"(?<![\w.])a\.(\w+) = "#, in: theirs).map { "audience." + $0 })
            .union(ownPresses.map { "own." + $0 })
        XCTAssertEqual(declared.subtracting(connected).subtracting(Self.unconnected.keys).sorted(), [],
                       "a press nobody answers: its area connects it")
        XCTAssertEqual(try matches(#"(?<![\w.])a(?:ctions)?\.((?:setup\.|audience\.|pictures\.|faces\.|gallery\.|after\.|youtube\.)?\w+) = \{(?: *_(?:, _)* in)? *\}"#, in: live),
                       [], "a press that is answered with nothing")
        XCTAssertEqual(Set(Self.unconnected.keys).intersection(connected).sorted(), [], "connected now: delete from `unconnected`")
    }

    /// The store joins the areas' presses; it answers only the two that turn its own page.
    func testTheStoreOnlyJoinsThePresses() throws {
        let store = try text("App/UI/Rooms/Live/LiveRoomStore.swift")
        let own = try matches(#"(?<![\w.])a\.((?:setup\.|faces\.)?\w+) = "#, in: store)
        XCTAssertEqual(own.sorted(), ["audience", "showRecordings", "showRoom"], "a press belongs to its area's owner")
    }

    func testTheRowsThatDidNothingAreGone() throws {
        let views = try swift(under: "App/UI/Rooms")
        for words in ["Chat in its own window", "Breakout rooms", "Meeting security", "Move the card"] {
            XCTAssertFalse(views.contains("\"\(words)\""), words)
        }
    }

    // MARK: One card, the one asked for

    private func room() -> RoomModel {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.knocks = [RoomKnock(id: "maya", name: "Maya", detail: "Waiting to come in")]
        return model
    }

    func testSomeoneAtTheDoorWaitsBehindWhatWasAskedFor() {
        var model = room()
        XCTAssertEqual(model.card, .knock)
        model.recordingsOpen = true
        XCTAssertEqual(model.card, .recordings)
        model.cardOpen = true
        XCTAssertEqual(model.card, .people)
        XCTAssertEqual(model.doorWords, "Maya is waiting")
        model.knocks.append(RoomKnock(id: "ravi", name: "Ravi", detail: ""))
        XCTAssertEqual(model.doorWords, "2 are waiting")
    }

    func testAScreensQuestionWaitsAndItsPillBringsItForward() {
        var model = room()
        model.knocks = []
        var audience = RoomAudience()
        audience.isCardOpen = true   // raised by the screen
        model.audience = audience
        XCTAssertEqual(model.card, .audience)
        model.recordingsOpen = true
        XCTAssertEqual(model.card, .recordings)
        model.audience?.asked = true   // pressed
        XCTAssertEqual(model.card, .audience)
    }

    // MARK: From the bar

    func testTheBarMakesWayForThePhonesCode() {
        XCTAssertFalse(RoomSharing.needsRoom(sheet: false, page: .room, phonePairing: false))
        XCTAssertTrue(RoomSharing.needsRoom(sheet: false, page: .room, phonePairing: true))
        XCTAssertTrue(RoomSharing.needsRoom(sheet: false, page: .settings, phonePairing: false))
    }

    func testANewScreenIsAskedAboutFromTheBar() {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        var audience = RoomAudience()
        audience.ask = DisplayAsk(id: "lg", name: "LG TV")
        audience.hasNewScreen = true
        model.audience = audience
        XCTAssertEqual(RoomBarCard.current(model, seenQuestions: []), .screen(DisplayAsk(id: "lg", name: "LG TV")))
        model.audience?.ask = nil
        XCTAssertEqual(RoomBarCard.current(model, seenQuestions: []), .newScreen)
        model.toast = RoomToast(text: "Saved", button: "OK")
        XCTAssertEqual(RoomBarCard.current(model, seenQuestions: []), .message(RoomToast(text: "Saved", button: "OK")))
    }

    // MARK: Other pages, and feedback

    func testTheDoorShowsOnPagesWithoutTheRoom() {
        for page in [RoomsPage.watch, .settings, .recordings] { XCTAssertEqual(room().doorNotice(on: page)?.id, "maya") }
        for page in [RoomsPage.room, .roomSettings, .rooms] { XCTAssertNil(room().doorNotice(on: page)) }
    }

    func testAFeedbackLineSaysWhoAndWhen() {
        XCTAssertEqual(RoomFeedbackLine.byline("Ana", take: 760, at: Date()), "Ana, at 12:40")
        XCTAssertTrue(RoomFeedbackLine.byline("Lee", take: nil, at: Date()).hasPrefix("Lee, "))
    }

    // MARK: Step 20: cards, pages and words

    func testNoWordSaysOnePersonDiffersFromAnother() throws {
        // `RoomWordRules`, `RoomHearing`, `RoomSituations` and `RoomLongText` hold what people may type, not what the app says.
        let views = try swift(under: "App/UI/Rooms",
                              without: ["/RoomWordRules.swift", "/RoomHearing.swift", "/RoomSituations.swift",
                                        "/RoomLongText.swift", "/RoomPartsRead.swift"])
        let literals = try matches(#""((?:[^"\\\n]|\\.)*)""#, in: views)
        let told = literals.filter {
            !$0.contains("-") && $0.range(of: #"\b(remote|in person|on stage|somewhere else)\b|\bends? (the call )?for everyone"#,
                                          options: [.regularExpression, .caseInsensitive]) != nil
        }
        XCTAssertEqual(told.sorted(), [])
    }

    func testTimesAreWrittenOneWay() {
        XCTAssertEqual(RoomsClock.mmss(151), "2:31")
        XCTAssertEqual(RoomsClock.mmss(2900), "48:20")
        XCTAssertEqual(RoomsClock.mmss(4210), "1:10:10")
    }

    func testAnotherLaptopsCodeIsOnThePresentersPage() {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.add = RoomAddState(panel: .presenter, presenter: .code(code: "482 913", address: "greenroom.example"))
        XCTAssertEqual(model.card, .add)
        XCTAssertEqual(RoomGuestMailRules.presentLink(address: "greenroom.example", code: "482 913"),
                       "https://greenroom.example/present/#482913")
    }

    /// Every window shape, very tall and very wide among them.
    func testThePictureFitsIsCentredAndIsNeverUnderTheBar() {
        let room: CGFloat = 98
        for space in [CGSize(width: 1148, height: 676), CGSize(width: 868, height: 516), CGSize(width: 520, height: 516),
                      CGSize(width: 868, height: 1500), CGSize(width: 2400, height: 700)] {
            let bounds = CGRect(origin: .zero, size: space).insetBy(dx: -0.5, dy: -0.5)
            let whole = RoomPictureFrame.place(in: space, kind: .whole, barRoom: room)
            XCTAssertTrue(bounds.contains(whole))
            XCTAssertLessThanOrEqual(whole.maxY, space.height - room + 0.5)
            XCTAssertEqual(whole.width / whole.height, 16.0 / 9, accuracy: 0.01)
            XCTAssertEqual(whole.midY, (space.height - room) / 2, accuracy: 0.5)
            XCTAssertEqual(whole.midX, space.width / 2, accuracy: 0.5)
            XCTAssertTrue(abs(whole.width - space.width) < 0.5 || abs(whole.height - (space.height - room)) < 0.5)
            let camera = RoomPictureFrame.place(in: space, kind: .camera, barRoom: room)
            XCTAssertTrue(bounds.contains(camera))
            XCTAssertGreaterThanOrEqual(camera.width / camera.height, min(RoomPictureFrame.tallest, space.width / space.height) - 0.01)
            XCTAssertLessThanOrEqual(camera.width / camera.height, RoomPictureFrame.widest + 0.01)
        }
        // The usual window: your camera alone fills everything, the bar on it.
        let usual = CGSize(width: 1148, height: 676)
        XCTAssertEqual(RoomPictureFrame.place(in: usual, kind: .camera, barRoom: room), CGRect(origin: .zero, size: usual))
    }
}

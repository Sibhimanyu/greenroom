import CoreGraphics
import XCTest

/// Which picture stands for whom (day 30), the letters where there is none, and where no picture ever goes.
final class RoomFaceTests: XCTestCase {
    private func known(visit: Int = 0, me: UInt32 = 1) -> RoomFaceRules.Known {
        RoomFaceRules.Known(visit: visit, myCallID: me, myEmail: "host@x.com", emails: ["crew:a": "ana@x.com"])
    }

    private func person(_ id: String, _ name: String) -> RoomPerson {
        RoomPerson(id: id, name: name, tint: .honey, place: "Participant")
    }

    private func line(_ id: String, from sender: String?, mine: Bool = false) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: "Maya", text: "hello")
        line.senderID = sender
        line.mine = mine
        line.toEveryone = true
        return line
    }

    private func model() -> RoomModel { RoomModel(room: SavedRoom(name: "Physics")) }

    func testWhoGetsWhichPicture() {
        XCTAssertEqual(RoomFaceRules.face(of: "zoom:7", known())?.call, RoomCallFace(visit: 0, id: 7))
        XCTAssertNil(RoomFaceRules.face(of: "zoom:7", known())?.email)
        // You: the call picture, else the account photo.
        XCTAssertEqual(RoomFaceRules.face(of: "you", known()), RoomFace(call: .init(visit: 0, id: 1), email: "host@x.com"))
        XCTAssertEqual(RoomFaceRules.face(of: "you", known(me: 0)), RoomFace(email: "host@x.com"))
        XCTAssertEqual(RoomFaceRules.face(of: "crew:a", known()), RoomFace(email: "ana@x.com"))
        // By code only, by our link, on a laptop: initials.
        for id in ["crew:b", "direct:k", "laptop:1", "joining:p", "zoom:x"] {
            XCTAssertNil(RoomFaceRules.face(of: id, known()), id)
        }
        XCTAssertNil(RoomFace(email: "not an address"))
    }

    func testTwoWithOneNameKeepTheirOwnPictures() {
        var m = model()
        m.people = [person("zoom:7", "Maya"), person("zoom:8", "Maya")]
        m.chat = [line("1", from: "zoom:7"), line("2", from: "zoom:8"), line("3", from: nil), line("4", from: "zoom:7", mine: true)]
        var book: [String: RoomFace] = [:]
        RoomFaceRules.apply(&m, known(), book: &book)
        XCTAssertEqual(m.people.map { $0.face?.call?.id }, [7, 8])
        XCTAssertEqual(m.chat.map { $0.face?.call?.id }, [7, 8, nil, nil])
        var mine = line("5", from: nil, mine: true)
        mine.name = "You"
        m.chat = [mine]
        RoomFaceRules.apply(&m, known(), book: &book)
        XCTAssertEqual(m.chat.first?.face?.call?.id, 1)
    }

    func testALineKeepsItsPictureThroughANewCallAndALeaving() {
        var m = model()
        m.chat = [line("1", from: "zoom:7")]
        var book: [String: RoomFace] = [:]
        RoomFaceRules.apply(&m, known(), book: &book)
        // The call started again, and 7 is somebody else now; nobody is listed any more.
        m.chat = [line("1", from: "zoom:7"), line("2", from: "zoom:7")]
        RoomFaceRules.apply(&m, known(visit: 1), book: &book)
        XCTAssertEqual(m.chat.map { $0.face?.call?.visit }, [0, 1])
    }

    func testAPrivateHelperLineIsTheirsAndATeamLineIsNot() {
        var m = model()
        var theirs = line("1", from: nil)
        theirs.partner = "crew:a"
        var team = theirs
        team.id = "2"
        team.team = true
        m.chat = [theirs, team]
        var book: [String: RoomFace] = [:]
        RoomFaceRules.apply(&m, known(), book: &book)
        XCTAssertEqual(m.chat.map { $0.face?.email }, ["ana@x.com", nil])
    }

    func testTheNextRoomFindsNothingOfTheLast() {
        var held = RoomFaceHeld()
        XCTAssertTrue(held.enter(UUID()))
        held.book = ["1": RoomFace(email: "ana@x.com")!]
        held.wanted = [RoomFace(email: "ana@x.com")!]
        let same = held.roomID!
        XCTAssertFalse(held.enter(same))
        XCTAssertEqual(held.book.count, 1)
        // The store gives the next room\u{2019}s addresses before it asks for faces.
        held.emails = ["joining:b": "ben@x.com"]
        XCTAssertTrue(held.enter(UUID()))
        XCTAssertTrue(held.book.isEmpty && held.wanted.isEmpty)
        XCTAssertEqual(held.emails, ["joining:b": "ben@x.com"])
    }

    /// Addresses are read apart from the listing, which keeps none (RoomHelperCodeRulesTests).
    func testTheCrewsAddressesAreReadApart() {
        let data = Data(#"{"cohosts":[{"id":"a","name":"Ana","email":"ana@x.com"},{"id":"b","name":"Ben"}]}"#.utf8)
        XCTAssertEqual(CoHostRules.decodeAddresses(data), ["a": "ana@x.com"])
        XCTAssertEqual(CoHostRules.decodeAddresses(Data("x".utf8)), [:])
    }

    func testInitialsAreTheFirstLetters() {
        XCTAssertEqual(["Sibhi -8A", "Maya Rao", "Omar", "Sam Ali Khan", "Li (2)", "42", ""].map(FaceTile.initials),
                       ["SA", "MR", "OM", "SA", "LI", "42", ""])
    }

    func testAWindowOthersSeeCarriesNoPicture() {
        var m = model()
        m.people = [person("zoom:7", "Maya")]
        m.chat = [line("1", from: "zoom:7")]
        var book: [String: RoomFace] = [:]
        RoomFaceRules.apply(&m, known(), book: &book)
        for shown in [RoomSeenRules.forEveryone(m), RoomSeenRules.listForEveryone(m)] {
            XCTAssertTrue(shown.people.allSatisfy { $0.face == nil } || shown.chat.allSatisfy { $0.face == nil })
        }
        XCTAssertNil(RoomSeenRules.forEveryone(m).chat.first?.face)
        XCTAssertNil(RoomSeenRules.listForEveryone(m).people.first?.face)
    }

    /// The recording\u{2019}s and the call\u{2019}s card: the same lines and the same bytes, pictures on the shelf or not.
    func testARecordingsCardIsAsItWasAndTheAudiencesHasCircles() throws {
        let plain = [line("1", from: "zoom:7")]
        var faced = plain
        faced[0].face = RoomFace(call: RoomCallFace(visit: 9, id: 7))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
        RoomFaceShelf.shared.put(context.makeImage()!, for: .call(RoomCallFace(visit: 9, id: 7)))
        defer { RoomFaceShelf.shared.clear() }
        func card(_ lines: [RoomChatLine], faces: Bool) throws -> (lines: [RoomPanelLine], bytes: Data) {
            var colours = RoomPersonColours()
            let made = RoomPanelFeed.open(lines, host: "Omar", colours: &colours, faces: faces)
            let art = try XCTUnwrap(RoomPanelArt.chat(made, size: CGSize(width: 480, height: 600)))
            return (made, try XCTUnwrap(art.dataProvider?.data) as Data)
        }
        let before = try card(plain, faces: false), recording = try card(faced, faces: false)
        XCTAssertEqual(recording.lines, before.lines)
        XCTAssertNil(recording.lines.first?.circle)
        XCTAssertEqual(recording.bytes, before.bytes)
        let audience = try card(faced, faces: true)
        XCTAssertNotNil(audience.lines.first?.circle?.picture)
        XCTAssertNotEqual(audience.bytes, before.bytes)
        let initials = try card(plain, faces: true)
        XCTAssertEqual(initials.lines.first?.circle, RoomPanelCircle(initials: "MA"))
    }

    func testTheAudienceReadsYourNameAndNeverYou() {
        var mine = line("1", from: nil, mine: true)
        mine.name = "You"
        var reply = line("2", from: "zoom:7")
        reply.quote = "You: hello"
        let named = RoomFaceRules.named([mine, reply], host: "Meera Rao")
        XCTAssertEqual(named.map(\.name), ["Meera Rao", "Maya"])
        XCTAssertEqual(named[1].quote, "Meera Rao: hello")
        XCTAssertEqual(RoomFaceRules.named([mine], host: "").first?.name, "Host")
        var colours = RoomPersonColours()
        let card = RoomPanelFeed.open(named, host: "Somebody Else", colours: &colours, faces: true, quotes: true)
        XCTAssertEqual(card.map(\.name), ["Meera Rao", "Maya"])
        XCTAssertEqual(card.first?.circle?.initials, "MR")
        XCTAssertEqual(card.last?.quote, "Meera Rao: hello")
        XCTAssertEqual(card.last?.quoteTint, RoomPersonColours.you)
    }
}

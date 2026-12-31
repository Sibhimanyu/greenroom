import XCTest

/// Night 4, round 3: one count of the people, and acting on people from their own window.
@MainActor final class RoomRoundThreeTests: XCTestCase {
    private func model() -> RoomModel {
        var m = SampleRoomStore(state: "room-on-your-own").current!
        let you = m.people[0]
        var phone = RoomPerson(id: "phone:1", name: "Phone", tint: .oat, place: "Phone", isYourDevice: true)
        phone.menu = [.remove]
        let guest = RoomPerson(id: "zoom:7", name: "Li", tint: .sage, place: "Participant", isRemote: true, menu: [.message, .remove])
        let helper = RoomPerson(id: "crew:2", name: "Noor", tint: .sage, pass: .crew, place: "Moderator", menu: [.remove])
        let coming = RoomPerson(id: "joining:3", name: "Ravi", tint: .sage, pass: .crew, place: RoomHelperCodeRules.joining, menu: [.remove])
        m.people = [you, phone, guest, helper, coming]
        return m
    }

    func testThePeopleAreThoseWhoAreHereAndNotYourOwnThings() {
        XCTAssertEqual(model().counted.map(\.name), ["You", "Li"])
    }

    func testThePeopleButtonCountsTheSamePeopleButYou() {
        var m = model()
        XCTAssertEqual(m.pillCount(.people), m.counted.count - 1)
        m.people[2].away = RoomPersonAway()
        XCTAssertEqual(m.counted.map(\.name), ["You"], "away is not here")
    }
}

/// A wait says what it is waiting for, and does not stand there for ever.
final class RoomLinkWaitWordsTests: XCTestCase {
    func testTheWaitForAParticipantsLinkIsSaid() {
        XCTAssertEqual(RoomHelperRules.getting("link", late: false), "Getting the link\u{2026}")
        XCTAssertEqual(RoomHelperRules.getting("link", late: true), "Still getting the link. Check the connection.")
        XCTAssertEqual(RoomHelperRules.getting("code", late: false), "Getting the code\u{2026}")
    }
}

/// A drive with an unfinished take on it that comes back after launch.
final class RoomDriveBackRecoveryTests: XCTestCase {
    private let inHome = URL(fileURLWithPath: "/Users/x/Movies/Greenroom")
    private let onDrive = URL(fileURLWithPath: "/Volumes/Takes/Greenroom")

    func testOnlyTheFoldersOnTheDriveThatCameBackAreLookedThrough() {
        let drive = URL(fileURLWithPath: "/Volumes/Takes", isDirectory: true)
        XCTAssertEqual(CrashRecoveryRules.roots([inHome, onDrive], cameBackWith: drive, recording: false), [onDrive])
        XCTAssertEqual(CrashRecoveryRules.roots([URL(fileURLWithPath: "/Volumes/Takes 2/Greenroom")],
                                                cameBackWith: drive, recording: false), [], "not a name that begins alike")
    }

    func testNothingIsTouchedWhileRecording() {
        XCTAssertEqual(CrashRecoveryRules.roots([onDrive], cameBackWith: URL(fileURLWithPath: "/Volumes/Takes"),
                                                recording: true), [])
    }
}

/// A last row that is not full: nothing is painted where there is no tile.
final class RoomEmptyPlaceTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/" + path), encoding: .utf8)
    }

    func testTheDarkBehindThePictureStopsShortOfItsEdge() throws {
        XCTAssertTrue(try source("Room/RoomPicture.swift").contains("shape.inset(by: 1).fill(Brand.stageDark)"))
    }

    func testAnEmptyPlaceAmongTheCallTilesIsThePageItself() throws {
        let tiles = try source("Live/RoomCallPicture.swift")
        XCTAssertTrue(tiles.contains(".background(Brand.ground)"))
        XCTAssertFalse(tiles.contains(".background(Brand.quietDeep)"))
    }
}

/// A moderator\u{2019}s and an operator\u{2019}s page leads with the code, and says so while there is none.
final class RoomHelperCodeFirstTests: XCTestCase {
    private func page() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let all = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/People/InvitePages.swift"), encoding: .utf8)
        return String(all[all.range(of: "struct HelpInvitePage")!.lowerBound..<all.range(of: "struct InvitedRow")!.lowerBound])
    }

    func testTheCodeComesBeforeTheEmailBox() throws {
        let page = try page()
        let code = try XCTUnwrap(page.range(of: "codePlace\n")), email = try XCTUnwrap(page.range(of: "InviteByEmail("))
        XCTAssertLessThan(code.lowerBound, email.lowerBound)
    }

    func testAPlaceWithNoCodeYetIsNeverEmpty() {
        XCTAssertEqual(RoomHelperCodeRules.gap(why: nil), .getting)
        XCTAssertEqual(RoomHelperCodeRules.gap(why: RoomHelperCodeRules.getting), .getting)
        XCTAssertEqual(RoomHelperCodeRules.gap(why: RoomHelperCodeRules.notNow), .failed(RoomHelperCodeRules.notNow))
        XCTAssertEqual(RoomHelperCodeRules.gap(why: RoomHelperCodeRules.webIsOff), .said(RoomHelperCodeRules.webIsOff))
    }
}

/// Nothing in a menu that cannot be used.
@MainActor final class RoomMenuOfferTests: XCTestCase {
    func testNoBubbleIsOfferedWithNoCamera() {
        var m = SampleRoomStore(state: "room-on-your-own").current!
        m.cameraChoices = []
        let rows = RoomBarMenus.entries(.camera, model: m, actions: RoomActions()).map(\.title)
        XCTAssertFalse(rows.contains("Show me in a bubble"), "\(rows)")
    }
}

/// Your own phone is not "they".
final class RoomOwnPhoneWordsTests: XCTestCase {
    func testYourOwnPhonesMicrophoneIsItsMicrophone() {
        let phone = RoomPerson(id: "phone:1", name: "Phone", tint: .oat, place: "Phone", isYourDevice: true)
        XCTAssertEqual(phone.cardTitle(.turnMicOn), "Turn its microphone on")
        XCTAssertEqual(phone.cardTitle(.turnMicOff), "Turn its microphone off")
        let guest = RoomPerson(id: "zoom:1", name: "Li", tint: .oat, place: "Participant")
        XCTAssertEqual(guest.cardTitle(.turnMicOn), "Turn their microphone on")
    }
}

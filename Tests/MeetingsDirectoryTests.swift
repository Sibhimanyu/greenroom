//
//  MeetingsDirectoryTests.swift
//  GreenroomTests
//
//  The My Meetings list as one module: loading (room first, then the meetings),
//  what a failed or missing part does, create / edit / delete, the warmed host
//  key, and what picking a meeting puts in the Start form. A fake service
//  stands in for Zoom; nothing here touches the network or the Keychain.
//
// Spec: studio-recording R-arch (account-meetings refactor, behaviour-preserving)
import XCTest

@MainActor
final class MeetingsDirectoryTests: XCTestCase {
    typealias Meeting = ZoomServerToServerClient.ScheduledMeeting

    private func meeting(_ id: Int64, _ topic: String = "Class") -> Meeting {
        Meeting(id: id, topic: topic, startTime: nil, isRecurring: false, joinURL: "https://zoom.us/j/\(id)")
    }
    private let room = ZoomPersonalRoom(number: 3542471135, joinURL: "https://zoom.us/j/3542471135?pwd=abc", hostName: "Jill")
    private let account = ZoomPersonalRoom.Account(name: "Jill", email: "jill@example.com")

    final class FakeService: ZoomMeetingsService {
        var lookup: ZoomPersonalRoom.Lookup = .missingScope
        var meetings: [Meeting] = []
        var warning: String?
        var listError: Error?
        var zak = "zak-1"
        var details: [String: Any] = [:]
        var calls: [String] = []
        var deleted: [Int64] = []
        var zakFetches = 0

        func personalRoom() async -> ZoomPersonalRoom.Lookup { calls.append("room"); return lookup }
        func listScheduledMeetings() async throws -> (meetings: [Meeting], warning: String?) {
            calls.append("list")
            if let listError { throw listError }
            return (meetings, warning)
        }
        func createScheduledMeeting(_ spec: NewMeetingRequest) async throws -> ZoomServerToServerClient.CreatedScheduledMeeting {
            calls.append("create")
            return .init(id: 99, topic: spec.trimmedName, joinURL: "https://zoom.us/j/99", password: "")
        }
        func meetingDetails(id: Int64) async throws -> [String: Any] { details }
        func patchMeeting(id: Int64, body: [String: Any]) async throws { calls.append("patch") }
        func deleteScheduledMeeting(id: Int64) async throws { deleted.append(id) }
        func fetchZAK() async throws -> String { zakFetches += 1; return zak }
    }

    private var lines: [String] = []
    private var suite: UserDefaults!
    private var service: FakeService!
    private var available = true
    private var clock = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        lines = []
        available = true
        clock = Date(timeIntervalSince1970: 1_000_000)
        service = FakeService()
        let name = "MeetingsDirectoryTests.\(UUID().uuidString)"
        suite = UserDefaults(suiteName: name)
    }

    private func directory() -> MeetingsDirectory {
        MeetingsDirectory(service: { [unowned self] in available ? service : nil },
                          unavailableText: { "Zoom isn't set up." },
                          log: { [unowned self] in lines.append($0) },
                          defaults: suite,
                          now: { [unowned self] in clock })
    }

    func testRefreshListsTheRoomFirstThenTheMeetings() async {
        service.lookup = .room(room, account)
        service.meetings = [meeting(1), meeting(2)]
        let d = directory()
        await d.refresh()?.value
        XCTAssertEqual(d.scheduledMeetings.map(\.id), [1, 2])
        XCTAssertEqual(d.personalRoom, room)
        XCTAssertEqual(d.account, account)
        XCTAssertEqual(d.entries.count, 3)
        XCTAssertFalse(d.isLoading)
    }

    func testAMissingRoomScopeNeverCostsTheList() async {
        service.lookup = .missingScope
        service.meetings = [meeting(1)]
        let d = directory()
        await d.refresh()?.value
        XCTAssertNil(d.personalRoom)
        XCTAssertEqual(d.scheduledMeetings.count, 1)
        XCTAssertTrue(lines.contains { $0.contains("personal room isn") })
    }

    func testAnEmptyAccountSaysSoOnce() async {
        service.lookup = .noRoom(account)
        let d = directory()
        await d.refresh()?.value
        XCTAssertEqual(lines.filter { $0.hasPrefix("No scheduled meetings") }.count, 1)
    }

    func testAListFailureIsLoggedAndLoadingEnds() async {
        service.listError = NSError(domain: "t", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"])
        let d = directory()
        await d.refresh()?.value
        XCTAssertTrue(lines.contains("boom"))
        XCTAssertFalse(d.isLoading)
    }

    func testRefreshWithoutZoomSaysWhy() {
        available = false
        let d = directory()
        XCTAssertNil(d.refresh())
        XCTAssertEqual(lines, ["Can't list your Zoom meetings \u{2014} Zoom isn't set up."])
        XCTAssertFalse(d.isLoading)
    }

    func testOnlyOneRefreshRunsAtATime() async {
        let d = directory()
        let first = d.refresh()
        XCTAssertNotNil(first)
        XCTAssertNil(d.refresh())
        await first?.value
        XCTAssertEqual(service.calls.filter { $0 == "list" }.count, 1)
    }

    func testCreateAppendsAMeetingTheListDoesNotYetHave() async throws {
        let d = directory()
        let made = try await d.create(NewMeetingRequest(name: "Maths"))
        XCTAssertEqual(made.meeting.id, 99)
        XCTAssertEqual(made.joinURL, "https://zoom.us/j/99")
        XCTAssertEqual(d.scheduledMeetings.map(\.id), [99])
    }

    func testCreateWithoutZoomThrowsTheRoutesWords() async {
        available = false
        do {
            _ = try await directory().create(NewMeetingRequest(name: "x"))
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Zoom isn't set up.")
        }
    }

    func testDeleteRemovesAndRefreshes() async throws {
        service.meetings = [meeting(1), meeting(2)]
        let d = directory()
        await d.refresh()?.value
        service.meetings = [meeting(2)]
        try await d.delete(id: 1, name: "One")
        XCTAssertEqual(service.deleted, [1])
        XCTAssertEqual(d.scheduledMeetings.map(\.id), [2])
        XCTAssertTrue(lines.contains("Deleted One."))
    }

    func testTheWarmedHostKeyIsForOneNumberAndExpiresAfterTenMinutes() async {
        let d = directory()
        await d.prefetchZAK(for: "123456789")?.value
        XCTAssertEqual(d.freshZAK(for: "123456789"), "zak-1")
        XCTAssertNil(d.freshZAK(for: "987654321"))
        clock = clock.addingTimeInterval(601)
        XCTAssertNil(d.freshZAK(for: "123456789"))
    }

    func testForgettingTheListDropsTheHostKeyToo() async {
        service.lookup = .room(room, account)
        service.meetings = [meeting(1)]
        let d = directory()
        await d.refresh()?.value
        await d.prefetchZAK(for: "1")?.value
        d.forgetList()
        XCTAssertTrue(d.scheduledMeetings.isEmpty)
        XCTAssertNil(d.personalRoom)
        XCTAssertNil(d.freshZAK(for: "1"))
        XCTAssertEqual(d.account, account)   // the identity stays until the keys or the route change
    }

    func testTheAccountIsStoredAndRestoredOnlyWhileTheKeysAreComplete() async {
        service.lookup = .noRoom(account)
        let d = directory()
        await d.refreshAccount()?.value
        XCTAssertEqual(d.account, account)

        let again = directory()
        again.restoreStoredAccount(keep: true)
        XCTAssertEqual(again.account, account)

        let incomplete = directory()
        incomplete.restoreStoredAccount(keep: false)
        XCTAssertNil(incomplete.account)
        let afterwards = directory()
        afterwards.restoreStoredAccount(keep: true)
        XCTAssertNil(afterwards.account, "an incomplete restore clears what was stored")
    }

    func testAFailedAccountReadKeepsWhatIsStored() async {
        service.lookup = .noRoom(account)
        let d = directory()
        await d.refreshAccount()?.value
        service.lookup = .failed("offline")
        await d.refreshAccount()?.value
        XCTAssertEqual(d.account, account)
    }

    func testSignOutForgetsEverything() async {
        service.lookup = .room(room, account)
        let d = directory()
        await d.refresh()?.value
        d.forgetEverything()
        XCTAssertNil(d.account)
        XCTAssertNil(d.personalRoom)
        XCTAssertNil(suite.data(forKey: MeetingsDirectory.accountKey))
    }

    // MARK: What a pick means

    func testPickingAMeetingTakesTheNumberAndPasscodeFromItsLink() {
        var m = meeting(81234567890)
        m = Meeting(id: m.id, topic: "x", startTime: nil, isRecurring: true,
                    joinURL: "https://us05web.zoom.us/j/81234567890?pwd=abc123")
        XCTAssertEqual(MeetingChoice.scheduled(m), MeetingChoice(number: "81234567890", password: "abc123"))
    }

    func testPickingAMeetingWithAnOddLinkFallsBackToItsID() {
        let m = Meeting(id: 5551234, topic: "x", startTime: nil, isRecurring: false, joinURL: "nonsense")
        XCTAssertEqual(MeetingChoice.scheduled(m), MeetingChoice(number: "5551234", password: ""))
    }

    func testPickingTheRoomTakesItsPMIAndAnyPasscode() {
        XCTAssertEqual(MeetingChoice.personalRoom(room), MeetingChoice(number: "3542471135", password: "abc"))
    }
}

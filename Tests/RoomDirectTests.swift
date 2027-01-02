//
//  RoomDirectTests.swift
//  Greenroom Rooms
//
//  Night 6, items 4 to 6: one meeting and one address for a room however many ask at once, a direct guest's picture
//  on the people screens, and a direct guest's words in the recording's chat.
//

import XCTest

/// A meeting service that takes a moment to make a meeting, as the real one does.
@MainActor
private final class SlowService: RoomMeetingService {
    var made = 0
    var fails = 0
    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws -> ZoomServerToServerClient.CreatedScheduledMeeting {
        try await Task.sleep(nanoseconds: 30_000_000)
        if fails > 0 { fails -= 1; throw URLError(.notConnectedToInternet) }
        made += 1
        return .init(id: Int64(made), topic: spec.trimmedName, joinURL: "https://example.invalid/j/\(made)", password: "p")
    }
    func meetingDetails(id: Int64) async throws -> [String: Any] { [:] }
    func patchMeeting(id: Int64, body: [String: Any]) async throws {}
    func deleteScheduledMeeting(id: Int64) async throws {}
    func liveMeetings() async -> [Int64] { [] }
}

@MainActor
final class RoomDirectTests: XCTestCase {
    /// The stored link, as rooms.json keeps it.
    private var stored: RoomGuestLink?

    private func find(_ turns: RoomLinkTurns, _ meetings: RoomMeetings) async throws -> String {
        try await turns.take("room") {
            let found = try await meetings.link(name: "Hall", stored: self.stored)
            self.stored = found.link
            return found.link.joinURL
        }
    }

    func testCopyingWhileTheRoomOpensMakesOneMeeting() async throws {
        let service = SlowService()
        let turns = RoomLinkTurns(), meetings = RoomMeetings(service: service, account: "me")
        async let copied = find(turns, meetings)
        async let opened = find(turns, meetings)
        async let again = find(turns, meetings)
        let all = try await [copied, opened, again]
        XCTAssertEqual(service.made, 1)
        XCTAssertEqual(Set(all), [stored?.joinURL])
    }

    func testAFailedTurnDoesNotHoldUpTheNext() async throws {
        let service = SlowService()
        service.fails = 1
        let turns = RoomLinkTurns(), meetings = RoomMeetings(service: service, account: "me")
        let first = Task { try await self.find(turns, meetings) }
        let second = Task { try await self.find(turns, meetings) }
        let firstResult = await first.result
        XCTAssertThrowsError(try firstResult.get())
        let link = try await second.value
        XCTAssertEqual(link, stored?.joinURL)
        XCTAssertEqual(service.made, 1)
    }

    func testOneRoomDoesNotWaitForAnother() async throws {
        let turns = RoomLinkTurns()
        var order: [String] = []
        async let slow: Void = turns.take("a") {
            try await Task.sleep(nanoseconds: 80_000_000)
            order.append("a")
        }
        async let quick: Void = turns.take("b") { order.append("b") }
        _ = try await (slow, quick)
        XCTAssertEqual(order, ["b", "a"])
    }

    func testAPersonsPictureNumber() {
        let direct: (String) -> UInt32? = { $0 == "k1" ? GuestLinkRules.firstID : nil }
        XCTAssertEqual(RoomPeopleScreenContent.pictureID("zoom:5", direct: direct), 5)
        XCTAssertEqual(RoomPeopleScreenContent.pictureID("direct:k1", direct: direct), GuestLinkRules.firstID)
        XCTAssertNil(RoomPeopleScreenContent.pictureID("direct:gone", direct: direct))
        XCTAssertNil(RoomPeopleScreenContent.pictureID("laptop:1", direct: direct))
        XCTAssertNil(RoomPeopleScreenContent.pictureID("you", direct: direct))
    }

    /// The three places that draw a person's picture read the number one way.
    func testNoScreenReadsADirectGuestAsACallGuest() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        // The audience screen's page is put together in `+Put`; neither of its files may read the number itself.
        for (file, draws) in [("LiveRoomPeopleScreen", true), ("LiveAudiencePicture", false), ("LiveAudiencePicture+Put", true)] {
            let text = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/PeopleScreen/\(file).swift"), encoding: .utf8)
            XCTAssertFalse(text.contains("dropFirst(\"zoom:\""), file)
            if draws { XCTAssertTrue(text.contains("pictureID("), file) }
        }
    }

    /// Both sides of a direct chat are kept, and the copy passed on to a call is not kept a second time.
    func testDirectGuestsChatIsKeptOnce() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let line = try String(contentsOf: root.appendingPathComponent("App/GuestLink/CoordinatorController+OneLink.swift"), encoding: .utf8)
        XCTAssertTrue(line.contains("keepOneLinkChat(id: message.id"), "what a guest writes")
        XCTAssertTrue(line.contains("if oneLinkGuestCount > 0 && !zoomChatBridge.isAttached"), "what the host writes with no call")
        XCTAssertTrue(line.contains("recorder?.openChatLog()"), "a guest who arrives during a take")
        let call = try String(contentsOf: root.appendingPathComponent("App/CoordinatorController.swift"), encoding: .utf8)
        XCTAssertTrue(call.contains("guard !oneLinkEchoes(message.content, mine: message.isOutgoing) else { continue }"))
    }

    // night 6, "no difference between people"

    private func block(_ level: Int16) -> [Int16] { [Int16](repeating: level, count: GuestLinkRules.blockSamples) }

    func testTalkingUsesTheAppsNumbers() {
        XCTAssertEqual(GuestTalking.levelDB, SpeechActivity.minimumDB)
        XCTAssertEqual(GuestTalking.startSeconds, Double(SpeechActivity.minimumVoicedMs) / 1000)
        XCTAssertEqual(GuestTalking.joinSeconds, Double(SpeechActivity.joinMs) / 1000)
        XCTAssertTrue(GuestTalking.isLoud(block(200)), "about -44 dBFS")
        XCTAssertFalse(GuestTalking.isLoud(block(80)), "about -52 dBFS")
    }

    func testAClickIsNotTalkingAndAPauseDoesNotFlicker() {
        var talking = GuestTalking()
        var now = 100.0
        func run(_ blocks: Int, _ level: Int16) -> Set<Bool> {
            var seen: Set<Bool> = []
            for _ in 0..<blocks {
                talking.hear(7, block(level), at: now)
                seen.insert(talking.talking(at: now) == [7])
                now += 0.01
            }
            return seen
        }
        XCTAssertEqual(run(3, 4000), [false], "a click")
        XCTAssertEqual(run(50, 0), [false])
        _ = run(8, 4000)
        XCTAssertEqual(talking.talking(at: now), [7], "80 ms of speech")
        XCTAssertEqual(run(80, 0), [true], "a breath")
        XCTAssertEqual(run(20, 4000), [true])
        _ = run(110, 0)
        XCTAssertEqual(talking.talking(at: now), [], "a second of quiet")
    }

    func testAMutedGuestIsNeverTalking() {
        let sound = GuestSound()
        var told: [[UInt32]] = []
        sound.talkingChanged = { told.append($0) }
        var now = 0.0
        func beats(_ count: Int) {
            for _ in 0..<count { sound.heard(7, block(4000)); sound.beat(at: now); now += 0.01 }
        }
        beats(20)
        XCTAssertEqual(told, [[7]])
        sound.silence(7, true)
        beats(1)
        XCTAssertEqual(told.last, [], "off at once when muted")
        beats(30)
        XCTAssertEqual(told.count, 2)
        sound.silence(7, false)
        beats(20)
        sound.forget(7)
        beats(1)
        XCTAssertEqual(told.last, [], "and when removed")
    }

    func testThePageProtocolOfAPrivateLine() {
        func read(_ words: [String: Any]) -> GuestLinkRules.PageMessage? {
            GuestLinkRules.pageMessage(try! JSONSerialization.data(withJSONObject: words))
        }
        XCTAssertEqual(read(["type": "private", "text": "hi"]), .privately("hi", nil))
        XCTAssertEqual(read(["type": "private", "text": "yes", "reply": ["name": "Host", "text": "ready?"]]),
                       .privately("yes", GuestQuote(name: "Host", text: "ready?")))
        XCTAssertEqual(read(["type": "hello", "private": true]), .takesPrivate)
        XCTAssertNil(read(["type": "hello"]))
        XCTAssertEqual(read(["type": "chat", "text": "hi"]), .chat("hi"), "an older page")
    }

    /// Nothing private goes on to the call, where everyone reads it.
    func testAPrivateLineNeverGoesToTheCallsChat() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let line = try String(contentsOf: root.appendingPathComponent("App/GuestLink/CoordinatorController+OneLink.swift"), encoding: .utf8)
        XCTAssertTrue(line.contains("guard let self, !message.isPrivate, self.roomIsCall"))
    }

    func testPrivateLinesNeverGoOnThePicture() throws {
        XCTAssertNil(OverlayRules.admit(content: "for you", isPrivate: true))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let line = try String(contentsOf: root.appendingPathComponent("App/GuestLink/CoordinatorController+OneLink.swift"), encoding: .utf8)
        XCTAssertTrue(line.contains("content: text, isPrivate: isPrivate)"), "a direct guest's line reaches the picture's chat")
    }
}

import XCTest

/// One start and one end for every call (plans/rooms/briefs/jan-2-one-start-and-end-of-a-call.md): a room's second
/// call, after a drop, starts with no facts about the first, and a video the person stopped stays stopped.
final class RoomCallFactsTests: XCTestCase {

    private let plainCameraOn = ShareDeliveryRules.State(delivery: .asShare, sharesNothing: true, cameraOff: false)
    private let plainCameraOff = ShareDeliveryRules.State(delivery: .asShare, sharesNothing: true, cameraOff: true)
    /// One picture, a screen shared, your camera off: the video is wanted for the screen.
    private let pictureCameraOff = ShareDeliveryRules.State(delivery: .inMyVideo, sharesNothing: false, cameraOff: true)

    /// The join read, as the coordinator decides it.
    private func join(_ facts: inout CallFacts, _ status: OwnVideoStatus, _ state: ShareDeliveryRules.State,
                      heldOff: Bool = false) -> StopVideoRules.JoinAction {
        let wanted = CallFacts.videoWanted(rule: ShareDeliveryRules.zoomVideoShouldBeOn(state), heldOff: heldOff)
        let action = facts.joinAction(status: status, videoWanted: wanted)
        if action != .none { facts.autoStartedVideoThisMeeting = true }
        if action == .stop { facts.ownerStoppedVideoThisMeeting = true }
        return action
    }

    func testAFreshCallKnowsNothing() {
        let facts = CallFacts()
        XCTAssertFalse(facts.ownerStoppedVideoThisMeeting)
        XCTAssertFalse(facts.autoStartedVideoThisMeeting)
        XCTAssertFalse(facts.videoStoppedByHost)
        XCTAssertNil(facts.lastZoomVideoWanted)
        XCTAssertNil(facts.sessionStartMode)
        XCTAssertNil(facts.meetingCreatedHere)
        XCTAssertFalse(facts.warnedMeetingVideoLow)
        XCTAssertFalse(facts.reconnectingMeeting)
        XCTAssertFalse(facts.meetingAudioWaiting)
    }

    func testTheSecondCallStartsTheVideoAgain() {
        var first = CallFacts()
        XCTAssertEqual(join(&first, .off, plainCameraOn), .start)
        var stale = first
        XCTAssertEqual(join(&stale, .off, plainCameraOn), .none, "the first call\u{2019}s facts would hold it off")
        var second = CallFacts()
        XCTAssertEqual(join(&second, .off, plainCameraOn), .start)
    }

    func testCameraOffBeforeTheDropStaysOff() {
        var second = CallFacts()
        XCTAssertEqual(join(&second, .off, plainCameraOff), .none)
        var again = CallFacts()
        XCTAssertEqual(join(&again, .on, plainCameraOff), .stop)
    }

    /// Stop video with the plain camera turns the camera off too, and the camera state is what holds it.
    func testStoppedByHandWithThePlainCameraNeedsNoHold() {
        var first = CallFacts()
        first.ownerStoppedVideoThisMeeting = true
        XCTAssertFalse(first.holdsVideoOff(videoStopped: true,
                                           ruleWantsVideo: ShareDeliveryRules.zoomVideoShouldBeOn(plainCameraOff)))
    }

    /// With One picture and a screen shared, camera Off still wants the video: only the stop itself holds it off.
    func testStoppedByHandWhileTheVideoCarriesTheScreenStaysOff() {
        XCTAssertTrue(ShareDeliveryRules.zoomVideoShouldBeOn(pictureCameraOff))
        var first = CallFacts()
        first.ownerStoppedVideoThisMeeting = true
        let held = first.holdsVideoOff(videoStopped: true, ruleWantsVideo: true)
        XCTAssertTrue(held)
        var second = CallFacts()
        XCTAssertEqual(join(&second, .off, pictureCameraOff, heldOff: held), .none)
        var other = CallFacts()
        XCTAssertEqual(join(&other, .on, pictureCameraOff, heldOff: held), .stop)
    }

    func testStoppedByTheHostIsHeldToo() {
        var first = CallFacts()
        first.videoStoppedByHost = true
        XCTAssertTrue(first.holdsVideoOff(videoStopped: true, ruleWantsVideo: true))
    }

    func testNothingIsHeldWhenNobodyStoppedIt() {
        XCTAssertFalse(CallFacts().holdsVideoOff(videoStopped: true, ruleWantsVideo: true))
        var startedAgain = CallFacts()
        startedAgain.ownerStoppedVideoThisMeeting = true
        XCTAssertFalse(startedAgain.holdsVideoOff(videoStopped: false, ruleWantsVideo: true))
    }

    /// The DEBUG shadow is told of the hold, so it asks for what the app asks for.
    func testTheShadowKeepsAHeldVideoOff() {
        var output = MeetingOutput()
        _ = output.reduce(.meetingStarted)
        _ = output.reduce(.videoHeldOff(true))
        _ = output.reduce(.zoomJoined)
        XCTAssertFalse(output.videoWanted)
        XCTAssertTrue(output.reduce(.joinVideoRead(.on)).contains(.askZoomVideo(on: false)))
    }

    // MARK: Read from the source (the coordinator is not test-compiled)

    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("App")

    private func coordinatorFiles() throws -> [String: String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.app.path)
            .filter { $0.hasPrefix("CoordinatorController") && $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(names.count, 20)
        return try Dictionary(uniqueKeysWithValues: names.map {
            ($0, try String(contentsOf: Self.app.appendingPathComponent($0), encoding: .utf8))
        })
    }

    private func all() throws -> String { try coordinatorFiles().sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n") }

    private func body(_ opening: String) throws -> String {
        let text = try all()
        let start = try XCTUnwrap(text.range(of: opening), opening)
        var depth = 0
        var index = try XCTUnwrap(text[start.lowerBound...].firstIndex(of: "{"))
        let first = index
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" { depth -= 1; if depth == 0 { return String(text[first...index]) } }
            index = text.index(after: index)
        }
        XCTFail("no end to \(opening)")
        return ""
    }

    private func assertOrder(_ words: [String], in body: String, _ name: String) throws {
        var from = body.startIndex
        for word in words {
            let found = try XCTUnwrap(body.range(of: word, range: from..<body.endIndex), "\(name): \(word), in that order")
            from = found.upperBound
        }
    }

    private func count(_ pattern: String, _ text: String) throws -> Int {
        try NSRegularExpression(pattern: pattern).numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    func testOnlyTheStartAndTheEndReplaceTheFacts() throws {
        let text = try all()
        XCTAssertEqual(try count(#"(?<!var )\bcallFacts = "#, text), 2)
        XCTAssertTrue(try body("func callBegins(").contains("callFacts = CallFacts("))
        XCTAssertTrue(try body("func callEnded()").contains("callFacts = CallFacts()"))
        for function in ["func callBegins(", "func callEnded()"] {
            XCTAssertTrue(try body(function).contains("videoStopped = "), "\(function) brings videoStopped back")
        }
    }

    /// A fact goes back to nothing by hand only where that is not a call\u{2019}s end.
    func testNoFactIsClearedAnywhereElse() throws {
        let allowed: [String: [String]] = [
            "reconnectingMeeting": ["private func meetingCameBack()"],
            "meetingAudioWaiting": ["func startMeetingAudio(for", "func launchMeetingAudio(for", "func stopMeetingAudio()"],
            "meetingCreatedHere": ["func endMeetingForEveryone("],   // ended once, never twice
        ]
        let facts = ["ownerStoppedVideoThisMeeting", "autoStartedVideoThisMeeting", "videoStoppedByHost",
                     "lastZoomVideoWanted", "sessionStartMode", "meetingCreatedHere", "warnedMeetingVideoLow",
                     "reconnectingMeeting", "meetingAudioWaiting"]
        var text = try all()
        for name in facts {
            var rest = text
            for function in allowed[name] ?? [] where rest.contains(function) {
                rest = rest.replacingOccurrences(of: try body(function), with: "")
            }
            XCTAssertEqual(try count(#"\b"# + name + #" = (false|nil)\b"#, rest), 0, "\(name) is cleared outside callEnded")
        }
        text = try body("func meetingConnectionLost()")
        XCTAssertFalse(text.contains("callBegins") || text.contains("callEnded"), "a reconnect is the same call")
    }

    func testARoomCallStartsAndEndsInOrder() throws {
        try assertOrder(["callBegins()", "prepareRoomMeeting()"], in: body("func createCallMeeting()"), "createCallMeeting")
        try assertOrder(["leaveAndEndMeeting()", "callEnded()"], in: body("func leaveCallMeeting()"), "leaveCallMeeting")
        try assertOrder(["holdsVideoOff(", "callEnded()", "turnRoom(intoCall: false)"],
                        in: body("func roomCallDropped()"), "roomCallDropped")
        XCTAssertTrue(try body("func resetForNextStart(").contains("callEnded()"))
        for between in ["func joinCallMeeting()", "func becomeCall()", "private func turnRoom("] {
            let words = try body(between)
            XCTAssertFalse(words.contains("callBegins") || words.contains("callEnded"), "\(between) clears nothing")
        }
    }

    func testTheOldPathUsesTheSameTwo() throws {
        let moment = try body("private func noteSetupMoment(")
        XCTAssertTrue(moment.contains("callBegins(startMode: sessionStartMode)"), "the Start\u{2019}s mode is kept")
        XCTAssertTrue(moment.contains("callEnded()"))
        XCTAssertTrue(try body("func callBegins(").contains("shadowBegin(.meetingStarted)"))
        XCTAssertTrue(try body("func callEnded()").contains("shadowBegin(.meetingEnded)"))
    }

    func testOnlyThePersonLetsAHeldVideoGo() throws {
        XCTAssertTrue(try body("var zoomVideoWanted: Bool").contains("heldOff: roomVideoHeldOff"))
        XCTAssertTrue(try body("func toggleStopVideo()").contains("roomVideoHeldOff = false"))
        try assertOrder(["!syncingCameraFromVideo", "roomVideoHeldOff = false", "syncVideoToCameraState()"],
                        in: body("private func applySetupEffect("), "applySetupEffect")
        XCTAssertTrue(try body("func resetRoomOff()").contains("roomVideoHeldOff = false"))
    }
}

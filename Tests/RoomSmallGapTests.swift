import XCTest

/// Small places where a press or a line did nothing for the person (plans/rooms/reports/n4-gaps-mac.md).
@MainActor final class RoomSmallGapTests: XCTestCase {
    // MARK: A copy that failed

    func testAFailedCopyOffersItsRetryAndDoesNotSayItIsWaiting() {
        var record = ShareRecord(folderPath: "/tmp/Talk", title: "Talk", recipients: ["a@example.com"], role: .viewer,
                                 note: "", options: ShareOptions())
        record.jobOpen = true
        var facts = RoomSendFacts(name: "Talk")
        facts.signedIn = true
        facts.connection = .connected
        facts.record = record
        XCTAssertEqual(facts.card.progress, "Waiting to upload to your cloud. You can leave this page.")
        XCTAssertFalse(facts.card.offersRetry)
        facts.record?.lastProblem = "Your cloud storage is full."
        XCTAssertNil(facts.card.progress)
        XCTAssertEqual(facts.card.problem, "Your cloud storage is full.")
        XCTAssertTrue(facts.card.offersRetry)
        facts.copying = 0.4
        XCTAssertFalse(facts.card.offersRetry, "it is going again")
    }

    // MARK: Recordings on a drive that is not there

    private let away = URL(fileURLWithPath: "/Volumes/GreenroomNoSuchDrive/Recordings", isDirectory: true)

    func testTheListSaysWhichDriveIsNotConnected() async throws {
        let list = RoomRecordingList(roots: { [self.away] }, isRecording: { _ in false })
        list.refresh()
        for _ in 0..<2000 where list.isReading { try await Task.sleep(nanoseconds: 500_000) }
        XCTAssertEqual(list.disk.awayDrives, ["GreenroomNoSuchDrive"])
        XCTAssertEqual(RoomRecordingRules.awayLine(["T7"]), "T7 isn\u{2019}t connected. Plug it in to see the recordings on it.")
        XCTAssertEqual(RoomRecordingRules.awayLine(["T7", "Disk"]),
                       "T7 and Disk aren\u{2019}t connected. Plug them in to see the recordings on them.")
        // A folder that is only missing is no drive.
        XCTAssertEqual(RoomsFolderRules.awayDrives([URL(fileURLWithPath: "/tmp/nowhere/at/all")]), [])
    }

    func testARoomsSessionsThatAreAllHereNameNoDrive() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gaps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Monday"), withIntermediateDirectories: true)
        XCTAssertEqual(RoomsFolderRules.awayDrives(holding: ["Monday"], in: [away, home]), [])
        XCTAssertEqual(RoomsFolderRules.awayDrives(holding: ["Monday", "Friday"], in: [away, home]),
                       ["GreenroomNoSuchDrive"])
        XCTAssertEqual(RoomsFolderRules.awayDrives(holding: [], in: [away, home]), [])
    }

    // MARK: Back from the browser

    func testTheAccountIsLookedForWhileARoomWaitsForIt() {
        XCTAssertTrue(RoomPeopleRules.looksForAccount(addingParticipant: true, guests: .none, ready: false))
        XCTAssertTrue(RoomPeopleRules.looksForAccount(addingParticipant: false, guests: .wanted(thenRecord: false),
                                                      ready: false), "the line about the account is up")
        XCTAssertFalse(RoomPeopleRules.looksForAccount(addingParticipant: false, guests: .none, ready: false))
        XCTAssertFalse(RoomPeopleRules.looksForAccount(addingParticipant: true, guests: .wanted(thenRecord: false),
                                                       ready: true))
    }

    // MARK: Buttons to the setting

    func testTheMirroredDisplaysWordsComeWithTheirButton() throws {
        let people = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/People")
        for panel in ["AudiencePanel.swift", "DisplaysPanel.swift"] {
            let code = try String(contentsOf: people.appendingPathComponent(panel), encoding: .utf8)
            XCTAssertTrue(code.contains("RoomAudienceRules.mirroredButton"), panel)
            XCTAssertTrue(code.contains("openDisplaySettings"), panel)
        }
    }

    func testSpeechRecognitionTurnedOffComesWithItsButton() {
        XCTAssertTrue(RoomEditEngine.offersSpeechSettings(.none(RoomEditEngine.speechOff)))
        XCTAssertFalse(RoomEditEngine.offersSpeechSettings(.none("This Mac can't write down what was said.")))
        XCTAssertFalse(RoomEditEngine.offersSpeechSettings(.ready))
    }

    // MARK: Offline with no participants

    func testOfflineSaysNothingAboutParticipantsInARoomThatHasNone() {
        var trouble = RoomTrouble(), facts = RoomTrouble.Facts()
        facts.online = false
        facts.takesParticipants = false
        XCTAssertEqual(trouble.problem(facts)?.text, "No internet.")
        facts.recording = true
        XCTAssertEqual(trouble.problem(facts)?.text, "No internet. You\u{2019}re still recording.")
        facts.recording = false
        facts.takesParticipants = true
        XCTAssertEqual(trouble.problem(facts)?.text, "No internet. Participants can\u{2019}t join until you\u{2019}re back.")
    }
}

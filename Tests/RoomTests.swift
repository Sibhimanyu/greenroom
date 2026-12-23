import XCTest

/// Spec: studio-recording R123 (step 1): one Room for the director, the tiles, the program and its configuration.
final class RoomTests: XCTestCase {

    // A fake of what Zoom says: plain values only.
    private struct FakeZoom: RoomSource {
        var members: [RoomMember] = []
        var share: RoomRemoteShare?
        func reconcileShare() {}
        func roomMembers() -> [RoomMember] { members }
        func remoteShare() -> RoomRemoteShare? { share }
    }

    private let me = RoomMember(id: 1, name: "Ms Rao", videoOn: true, isMyself: true)
    private let ana = RoomMember(id: 10, name: "Ana", videoOn: true, isMyself: false)
    private let ben = RoomMember(id: 11, name: "Ben", videoOn: false, isMyself: false)

    private func facts(_ edit: (inout RoomFacts) -> Void = { _ in }) -> RoomFacts {
        var f = RoomFacts()
        edit(&f)
        return f
    }

    // MARK: Building it

    func testTheRoomHoldsOthersTheOwnerAndWhoShares() {
        let zoom = FakeZoom(members: [me, ana, ben], share: RoomRemoteShare(userID: 10, sourceID: 77))
        let room = RoomRules.make(zoom, facts { $0.sharePictureArrived = true })
        XCTAssertEqual(room.others.map(\.id), [10, 11])
        XCTAssertEqual(room.others.map(\.cameraOn), [true, false])
        XCTAssertEqual(room.owner.name, "Ms Rao")
        XCTAssertEqual(room.owner.id, SpeakerDwell.owner)
        XCTAssertEqual(room.share?.sharerID, 10)
        XCTAssertEqual(room.shareSourceID, 77)
        XCTAssertTrue(room.rosterKnown)
    }

    func testOwnScreenIsTheShareWhenNobodyElseSharesAndTheStatusSaysSo() {
        let zoom = FakeZoom(members: [me, ana])
        XCTAssertEqual(RoomRules.make(zoom, facts { $0.ownScreenChosen = true }).share?.sharerID, SpeakerDwell.owner)
        XCTAssertNil(RoomRules.make(zoom, facts()).share)
        let theirs = FakeZoom(members: [me, ana], share: RoomRemoteShare(userID: 10, sourceID: 5))
        XCTAssertEqual(RoomRules.make(theirs, facts { $0.ownScreenChosen = true }).share?.sharerID, 10, "theirs wins")
    }

    // Spec: studio-recording R115.4
    func testChatAndReactionsAreNotOnInRecordMode() {
        var saved = OverlaySettings()
        saved.savedChatOn = true
        saved.reactionsChosen = true
        let zoom = FakeZoom()
        let record = RoomRules.make(zoom, facts { $0.mode = .record; $0.overlaySettings = saved })
        XCTAssertFalse(record.chatOn)
        XCTAssertFalse(record.reactionsOn)
        let meeting = RoomRules.make(zoom, facts { $0.mode = .meeting; $0.overlaySettings = saved })
        XCTAssertTrue(meeting.chatOn)
    }

    // Spec: studio-recording R36.3, R123
    func testRecordModeRoomHasMeAsSharerWhenMyScreenIsChosenAndTheConfigurationAgrees() {
        let zoom = FakeZoom(members: [me, ana], share: RoomRemoteShare(userID: 10, sourceID: 5))
        let room = RoomRules.make(zoom, facts { $0.mode = .record; $0.ownScreenChosen = true })
        XCTAssertTrue(room.others.isEmpty)
        XCTAssertEqual(room.share?.sharerID, SpeakerDwell.owner)
        var inputs = ProgramConfigurationRules.Inputs()
        inputs.mode = .record
        inputs.room = room
        XCTAssertEqual(ProgramConfigurationRules.make(inputs).sharer, SpeakerDwell.owner)
        XCTAssertNil(RoomRules.make(zoom, facts { $0.mode = .record }).share)
    }

    func testTheConfigurationReadsTheRoom() {
        let zoom = FakeZoom(members: [me, ana, ben], share: RoomRemoteShare(userID: 10, sourceID: 5))
        var inputs = ProgramConfigurationRules.Inputs()
        inputs.room = RoomRules.make(zoom, facts { $0.sharePictureArrived = true })
        let config = ProgramConfigurationRules.make(inputs)
        XCTAssertEqual(config.ownerName, "Ms Rao")
        XCTAssertEqual(config.names, [10: "Ana", 11: "Ben"])
        XCTAssertEqual(config.onCamera, [10])
        XCTAssertEqual(config.sharer, 10)
    }

    // MARK: P1

    private func remoteRoom(arrived: Bool) -> Room {
        RoomRules.make(FakeZoom(members: [me, ana], share: RoomRemoteShare(userID: 10, sourceID: 5)),
                       facts { $0.sharePictureArrived = arrived })
    }

    private func live(_ edit: (inout ProgramFreshnessRules.Live) -> Void = { _ in }) -> ProgramFreshnessRules.Live {
        var l = ProgramFreshnessRules.Live()
        edit(&l)
        return l
    }

    private func tile(in room: Room, id: String) -> ShotTile {
        ShotTileRules.tiles(others: room.others, owner: room.owner, share: room.share, recentSpeakers: [],
                            live: .myStage, corner: room.corner, widthFraction: room.widthFraction).first { $0.id == id }!
    }

    private var shareShot: Shot { Shot(ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!, cast: ShotCast(sharer: 10)) }

    // Spec: studio-recording R123 (P1)
    func testAShareWithNoPictureYetIsWaitingAndDrawsNoShareBox() {
        let room = remoteRoom(arrived: false)
        XCTAssertEqual(room.share?.waiting, true)
        let sources = ProgramFreshnessRules.sources(room: room, live: live())
        XCTAssertFalse(sources.shareOn)
        XCTAssertTrue(tile(in: room, id: "share-10").isWaiting)
        XCTAssertFalse(ShotDesignRules.resolve(shareShot, sources).boxes.contains { $0.role == .share })
    }

    // Spec: studio-recording R111, R123: tile and drawing agree on every state of the share.
    func testTheTileAndTheDrawingAgreeWhileAShareHasNoPicture() {
        for arrived in [false, true] {
            let room = remoteRoom(arrived: arrived)
            let sources = ProgramFreshnessRules.sources(room: room, live: live { $0.sharePictureHeld = arrived })
            let drawsShare = ShotDesignRules.resolve(shareShot, sources).boxes.contains { $0.role == .share }
            XCTAssertEqual(tile(in: room, id: "share-10").isWaiting, !drawsShare, "arrived=\(arrived)")
        }
    }

    // Review: Bob's share replaces Ana's between ticks; Ana's held frame must not be drawn under Bob's name.
    func testAHeldFrameOfAnotherShareIsNotDrawnForTheNewSharer() {
        let bobRoom = RoomRules.make(FakeZoom(members: [me, ana, ben], share: RoomRemoteShare(userID: 11, sourceID: 6)),
                                     facts { $0.sharePictureArrived = true })
        XCTAssertFalse(ProgramFreshnessRules.drawsShareFrame(room: bobRoom, hasFrame: true, frameSource: 5), "source 5 was Ana's share")
        XCTAssertFalse(ProgramFreshnessRules.keepsShareFrame(room: bobRoom, frameSource: 5))
        XCTAssertTrue(ProgramFreshnessRules.drawsShareFrame(room: bobRoom, hasFrame: true, frameSource: 6))
        XCTAssertTrue(ProgramFreshnessRules.keepsShareFrame(room: bobRoom, frameSource: 6))
        XCTAssertFalse(ProgramFreshnessRules.frameIsOfTheShare(room: bobRoom, frameSource: 5))
    }

    // Spec: studio-recording R123 (P1)
    func testOncePictureArrivedTheLastFrameIsHeldUntilTheShareEnds() {
        let room = remoteRoom(arrived: true)
        XCTAssertTrue(ProgramFreshnessRules.sources(room: room, live: live { $0.sharePictureHeld = true }).shareOn)
        XCTAssertTrue(ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: true), "no age limit on a held frame")
        XCTAssertTrue(ProgramFreshnessRules.keepsShareFrame(room: room))
        let ended = RoomRules.make(FakeZoom(members: [me, ana]), facts())
        XCTAssertFalse(ProgramFreshnessRules.drawsShareFrame(room: ended, hasFrame: true))
        XCTAssertFalse(ProgramFreshnessRules.sources(room: ended, live: live { $0.sharePictureHeld = true }).shareOn)
        XCTAssertFalse(ProgramFreshnessRules.keepsShareFrame(room: ended))
    }

    // Spec: studio-recording R123 (P1)
    func testAutoWaitsForTheFirstSharePicture() {
        var d = ProgramDirector()
        _ = d.handle(.programStarted)
        _ = d.tick(remoteRoom(arrived: false), now: 1)
        XCTAssertNil(d.state.switcher.next, "nothing lined up while waiting")
        XCTAssertNil(d.state.sharerID)
        _ = d.tick(remoteRoom(arrived: true), now: 2)
        XCTAssertNotNil(d.state.switcher.next, "the picture came: now it lines up")
        XCTAssertEqual(d.state.sharerID, 10)
    }

    // MARK: P2

    // Spec: studio-recording R123 (P2)
    func testMyCameraOnWithNoPictureKeepsTheBoxAndCameraOffDropsIt() {
        let on = RoomRules.make(FakeZoom(members: [me]), facts { $0.ownerCameraOn = true })
        let off = RoomRules.make(FakeZoom(members: [me]), facts { $0.ownerCameraOn = false })
        let design = ShotDesign(name: "Cam", boxes: [ShotBox(id: "c", role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])
        let sourcesOn = ProgramFreshnessRules.sources(room: on, live: live())
        XCTAssertEqual(ShotDesignRules.resolve(design, sourcesOn).boxes.first { $0.role == .myCamera }?.sources, [.ownerCamera],
                       "the box stays; drawing falls to the owner's name card")
        let sourcesOff = ProgramFreshnessRules.sources(room: off, live: live())
        XCTAssertNil(ShotDesignRules.resolve(design, sourcesOff).boxes.first { $0.role == .myCamera })
    }
}

private extension ProgramFreshnessRules {
    /// These tests are about what exists, not the Everyone order: a fresh one each time.
    static func sources(room: Room, live: Live) -> DirectorSources {
        var seats = EveryoneSeats()
        return sources(room: room, live: live, seats: &seats)
    }
}

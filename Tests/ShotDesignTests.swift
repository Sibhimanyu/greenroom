import XCTest

// Spec: studio-recording R33, the shot editor's model (roles, fallbacks, the library, keys, dedupe).
final class ShotDesignTests: XCTestCase {
    private let owner = SpeakerDwell.owner
    private func design(_ roles: [ShotRole], name: String = "T") -> ShotDesign {
        ShotDesign(id: "custom-t", name: name, boxes: roles.enumerated().map { i, r in
            ShotBox(id: "b\(i)", role: r, rect: UnitRect(x: Double(i) * 0.1, y: 0, w: 0.5, h: 0.5)) })
    }
    private func sources(people: [UInt32] = [], me: Bool = true, share: Bool = false, myScreen: Bool = false, speaker: UInt32? = nil,
                         recent: [UInt32] = [], sharer: UInt32? = nil, chat: Bool = false, reactions: Bool = false) -> DirectorSources {
        DirectorSources(people: people, ownerCameraOn: me, ownerScreenOn: myScreen, shareOn: share, speaker: speaker,
                        recent: recent, sharer: sharer, chatOn: chat, reactionsOn: reactions)
    }
    private func roles(_ r: ResolvedShot) -> [ShotRole] { r.boxes.map(\.role) }

    // Spec: studio-recording R33.2
    func testAnEmptyRoleBoxIsHiddenAndTheOthersStay() {
        let r = ShotDesignRules.resolve(design([.share, .sharer, .me]), sources())
        XCTAssertEqual(roles(r), [.me], "nobody shares: the share and the sharer's camera are skipped")
        XCTAssertFalse(r.fellBackToStage)
    }

    // Spec: studio-recording R33.2
    func testWhenEveryBoxIsEmptyTheShotIsMyStage() {
        let r = ShotDesignRules.resolve(design([.share, .secondSpeaker, .activeSpeaker]), sources(me: false))
        XCTAssertTrue(r.fellBackToStage)
        XCTAssertEqual(r.boxes.map(\.sources), [[.stage]])
        XCTAssertEqual(r.boxes[0].rect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    // Spec: studio-recording R33.2
    func testOverlayBoxesNeverKeepAShotFromFallingBack() {
        let r = ShotDesignRules.resolve(design([.me, .chat]), sources(me: false, chat: true))
        XCTAssertTrue(r.fellBackToStage)
        XCTAssertEqual(roles(r), [.myScreen, .chat], "My stage, with the chat drawn on top")
    }

    // Spec: studio-recording R33.2
    func testChatAndReactionsShowOnlyWhenTheirOverlayIsOn() {
        XCTAssertEqual(roles(ShotDesignRules.resolve(design([.me, .chat, .reactions]), sources())), [.me])
        XCTAssertEqual(roles(ShotDesignRules.resolve(design([.me, .chat, .reactions]), sources(chat: true, reactions: true))), [.me, .chat, .reactions])
    }

    // Spec: studio-recording R33.1
    func testTheRolesFindTheirPeople() {
        let s = sources(people: [10, 11, 12], speaker: 11, recent: [11, 12, 10], sharer: 12)
        func src(_ role: ShotRole) -> [ProgramSource] { ShotDesignRules.sources(for: role, s) }
        XCTAssertEqual(src(.me), [.ownerCamera])
        XCTAssertEqual(src(.activeSpeaker), [.person(11)])
        XCTAssertEqual(src(.secondSpeaker), [.person(12)], "the most recent OTHER speaker")
        XCTAssertEqual(src(.sharer), [.person(12)])
        XCTAssertEqual(src(.everyoneGrid), [.ownerCamera, .person(10), .person(11), .person(12)])
        XCTAssertEqual(src(.myScreen), [.stage])
    }

    // Spec: studio-recording R33.1
    func testTheSecondSpeakerSkipsSomeoneWithoutACameraAndHasNoOneWhenAlone() {
        XCTAssertEqual(ShotDesignRules.sources(for: .secondSpeaker, sources(people: [10], speaker: 10, recent: [10, 99])), [],
                       "99 spoke but has no picture")
        XCTAssertEqual(ShotDesignRules.sources(for: .secondSpeaker, sources(people: [10], speaker: owner, recent: [owner, 10])), [.person(10)])
        XCTAssertEqual(ShotDesignRules.sources(for: .secondSpeaker, sources(recent: [])), [])
    }

    // Spec: studio-recording R33.1
    func testTheSharerIsMeWhenIShareAndNoPictureWhenTheirCameraIsOff() {
        XCTAssertEqual(ShotDesignRules.sources(for: .sharer, sources(sharer: owner)), [.ownerCamera])
        XCTAssertEqual(ShotDesignRules.sources(for: .sharer, sources(me: false, sharer: owner)), [])
        XCTAssertEqual(ShotDesignRules.sources(for: .sharer, sources(people: [], sharer: 10)), [], "their camera is off")
    }

    // Spec: studio-recording R33.1
    func testTheShareIsTheirsOrMine() {
        XCTAssertEqual(ShotDesignRules.sources(for: .share, sources(share: true, myScreen: true)), [.share])
        XCTAssertEqual(ShotDesignRules.sources(for: .share, sources(myScreen: true)), [.ownerScreen])
        XCTAssertEqual(ShotDesignRules.sources(for: .share, sources()), [])
    }

    // Spec: studio-recording R33.1
    func testTheActiveSpeakerWithNoCameraGivesWayToSomeoneWhoHasOne() {
        XCTAssertEqual(ShotDesignRules.activeSource(sources(people: [10], speaker: 99)), .person(10))
        XCTAssertEqual(ShotDesignRules.activeSource(sources(people: [], speaker: 99)), .ownerCamera)
        XCTAssertNil(ShotDesignRules.activeSource(sources(me: false)))
    }

    // Spec: studio-recording R33 (trivial states)
    func testBoxesOffTheCanvasAreClampedAndTinyOnesGrow() {
        let off = ShotBox(role: .me, rect: UnitRect(x: 0.9, y: -0.4, w: 0.5, h: 0.001)).clamped
        XCTAssertEqual(off.rect.w, 0.5, accuracy: 1e-9)
        XCTAssertEqual(off.rect.x, 0.5, accuracy: 1e-9, "pushed back inside")
        XCTAssertEqual(off.rect.y, 0)
        XCTAssertEqual(off.rect.h, ShotBox.minimum)
        let huge = ShotBox(role: .me, rect: UnitRect(x: 0.5, y: 0.5, w: 4, h: 4), radius: 7).clamped
        XCTAssertEqual(huge.rect, UnitRect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertEqual(huge.radius, 1)
        let nan = ShotBox(role: .me, rect: UnitRect(x: .nan, y: .infinity, w: .nan, h: 0.3)).clamped
        XCTAssertTrue(nan.rect.x.isFinite && nan.rect.y.isFinite && nan.rect.w.isFinite)
    }

    // Spec: studio-recording R33 (trivial states)
    func testOverlappingBoxesKeepTheirZOrder() {
        let r = ShotDesignRules.resolve(design([.share, .me, .activeSpeaker]), sources(people: [10], share: true, speaker: 10))
        XCTAssertEqual(roles(r), [.share, .me, .activeSpeaker], "the list is back to front")
    }

    // Spec: studio-recording R33 (trivial states)
    func testADesignWithNoBoxesCannotBeSaved() {
        XCTAssertFalse(ShotDesign(name: "New shot").canSave)
        XCTAssertFalse(ShotDesign(name: "  ", boxes: design([.me]).boxes).canSave)
        XCTAssertTrue(design([.me]).canSave)
        XCTAssertFalse(ShotDesign.emptyHint.isEmpty)
    }

    // Spec: studio-recording R33.2
    func testTheBuiltInsAreLockedAndTheThreePinnedOnesComeFirst() {
        XCTAssertTrue(ShotBuiltIns.all.allSatisfy(\.locked))
        XCTAssertEqual(Array(ShotLibrary().all.map(\.id).prefix(3)), ["activeSpeaker", "everyone", "myStage"])
        XCTAssertEqual(ShotLibrary().all.count, 7)
        XCTAssertTrue(ShotLibrary().panelDesigns.isEmpty, "an untouched library adds no tiles: the people tiles cover them")
    }

    // Spec: studio-recording R33.2
    func testEditingABuiltInSavesACopyThatReplacesItAndResetUndoesIt() {
        var lib = ShotLibrary()
        var edited = ShotBuiltIns.design("myStage")!
        edited.boxes[0].rect = UnitRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5)
        lib.save(edited)
        XCTAssertTrue(lib.isEdited("myStage"))
        XCTAssertEqual(lib.all.count, 7, "replaced, not added")
        XCTAssertEqual(lib.design("myStage")?.boxes[0].rect.w, 0.5)
        XCTAssertTrue(lib.design("myStage")!.locked)
        XCTAssertNotNil(lib.replacement(forPinned: "myStage"))
        XCTAssertTrue(lib.reset("myStage"))
        XCTAssertEqual(lib.design("myStage"), ShotBuiltIns.design("myStage"))
        XCTAssertFalse(lib.reset("myStage"), "nothing left to reset")
    }

    // Spec: studio-recording R33.2
    func testABuiltInCannotBeDeletedButACustomShotCan() {
        var lib = ShotLibrary()
        XCTAssertFalse(lib.canDelete("everyone"))
        XCTAssertFalse(lib.delete("everyone"))
        lib.save(design([.me]))
        XCTAssertTrue(lib.canDelete("custom-t"))
        XCTAssertTrue(lib.delete("custom-t"))
        XCTAssertEqual(lib.all.count, 7)
    }

    // Spec: studio-recording R33.3
    func testEditedOtherBuiltInsAndCustomShotsGetTilesInSavedOrder() {
        var lib = ShotLibrary()
        var e = ShotBuiltIns.design("sideBySide")!; e.name = "Two up"
        lib.save(e)
        lib.save(ShotDesign(id: "custom-b", name: "B", boxes: design([.me]).boxes))
        lib.save(ShotDesign(id: "custom-a", name: "A", boxes: design([.me]).boxes))
        XCTAssertEqual(lib.panelDesigns.map(\.id), ["sideBySide", "custom-b", "custom-a"])
        XCTAssertNil(lib.replacement(forPinned: "sideBySide"), "not one of the three pinned tiles")
    }

    // Spec: studio-recording R33.2
    func testDuplicateMakesAnUnlockedCopyWithANewNameAndIDs() {
        var lib = ShotLibrary()
        let copy = lib.duplicate("shareCamera")!
        XCTAssertEqual(copy.name, "Share + camera copy")
        XCTAssertFalse(copy.locked)
        XCTAssertTrue(copy.id.hasPrefix("custom-"))
        XCTAssertNotEqual(copy.boxes.map(\.id), ShotBuiltIns.design("shareCamera")!.boxes.map(\.id))
        XCTAssertEqual(lib.duplicate("shareCamera")?.name, "Share + camera copy 2")
        XCTAssertNil(lib.duplicate("nope"))
    }

    // Spec: studio-recording R33.2
    func testSavingClampsTheBoxes() {
        var lib = ShotLibrary()
        lib.save(ShotDesign(id: "custom-x", name: "X", boxes: [ShotBox(role: .me, rect: UnitRect(x: 2, y: 2, w: 0.5, h: 0.5))]))
        let r = lib.design("custom-x")!.boxes[0].rect
        XCTAssertEqual(r.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(r.y, 0.5, accuracy: 1e-9)
    }

    // Spec: studio-recording R33.4
    func testDeletingTheLiveShotFallsBackToMyStage() {
        let d = design([.me])
        XCTAssertEqual(ShotLibrary.shotAfterRemoving("custom-t", live: .design(d)), .myStage)
        XCTAssertEqual(ShotLibrary.shotAfterRemoving("other", live: .design(d)), .design(d))
        XCTAssertEqual(ShotLibrary.shotAfterRemoving("custom-t", live: .everyone), .everyone)
    }

    // Spec: studio-recording R33.5
    func testSavingAnEditOfTheLiveShotIsWhatTheProgramGets() {
        var d = design([.me])
        let live = Shot.design(d)
        d.boxes[0].radius = 0.5
        XCTAssertEqual(ShotLibrary.liveShot(afterSaving: d, live: live), .design(d))
        XCTAssertEqual(ShotLibrary.liveShot(afterSaving: d, live: .myStage), .myStage)
        XCTAssertTrue(ShotLibrary.isLive("custom-t", live: live))
        XCTAssertTrue(ShotLibrary.isLive("myStage", live: .myStage))
        XCTAssertFalse(ShotLibrary.isLive("everyone", live: .myStage))
    }

    // Spec: studio-recording R33.2
    func testTheLibraryRoundTripsThroughSettingsAndAnOlderFileGivesBuiltInsOnly() throws {
        let suite = UserDefaults(suiteName: "ShotDesignTests-\(UUID().uuidString)")!
        XCTAssertEqual(SavedSettings.shotDesigns.load(from: suite), [], "no file entry: built-ins only")
        var lib = ShotLibrary()
        lib.save(design([.me, .share]))
        SavedSettings.shotDesigns.save(lib.saved, to: suite)
        XCTAssertEqual(ShotLibrary(saved: SavedSettings.shotDesigns.load(from: suite)), lib)
        suite.set(Data("not json".utf8), forKey: "shotDesigns")
        XCTAssertEqual(ShotLibrary(saved: SavedSettings.shotDesigns.load(from: suite)).all.count, 7)
        let data = try JSONEncoder().encode(design([.chat]))
        XCTAssertEqual(try JSONDecoder().decode(ShotDesign.self, from: data), design([.chat]))
    }

    // Spec: studio-recording R32.2, R33
    func testTwoDesignsThatDrawTheSameDedupeAndAnEmptyOneIsMyStage() {
        let s = sources(people: [10], speaker: 10)
        let a = design([.activeSpeaker, .me])
        var b = a; b.id = "custom-u"; b.name = "U"
        XCTAssertEqual(ShotDesignRules.signature(a, s), ShotDesignRules.signature(b, s))
        var c = a; c.boxes[1].border = true
        XCTAssertNotEqual(ShotDesignRules.signature(a, s), ShotDesignRules.signature(c, s))
        XCTAssertEqual(ShotDesignRules.signature(design([.share]), sources(me: false)), "stage", "resolves to My stage")
    }

    // Spec: studio-recording R33.2
    func testTheDesignsCellsExpandTheEveryoneGridInsideItsBox() {
        var d = ShotDesign(id: "custom-g", name: "G", boxes: [ShotBox(id: "g", role: .everyoneGrid, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 1))])
        let cells = DirectorRules.layout(for: .design(d), sources: sources(people: [10, 11, 12]))
        XCTAssertEqual(cells.count, 4)
        XCTAssertTrue(cells.allSatisfy { CGRect(x: 0, y: 0, width: 960, height: 1080).contains($0.rect) })
        d.boxes = [ShotBox(role: .chat, rect: UnitRect(x: 0, y: 0, w: 0.3, h: 0.3))]
        XCTAssertEqual(DirectorRules.layout(for: .design(d), sources: sources(chat: true)).map(\.source), [.stage])
    }

    // Spec: studio-recording R33.2
    func testEveryoneStillLaysOutAsBeforeThroughTheSharedGridFunction() {
        let cells = DirectorRules.layout(for: .everyone, sources: sources(people: [10, 11, 12, 13, 14]))
        XCTAssertEqual(cells.count, 6)
        XCTAssertEqual(cells[0].rect.width, 640, accuracy: 0.001)
    }

    // Spec: studio-recording R33.2
    func testADesignFollowsTheSpeakerOnlyWithASpeakerBox() {
        XCTAssertTrue(Shot.design(design([.me, .secondSpeaker])).followsSpeaker)
        XCTAssertFalse(Shot.design(design([.me, .share])).followsSpeaker)
        XCTAssertTrue(Shot.activeSpeaker.followsSpeaker)
        XCTAssertFalse(Shot.everyone.followsSpeaker)
    }

    // MARK: In the Studio panel (R33.3)

    private func panel(_ lib: ShotLibrary, live: Shot = .myStage, sharer: UInt32?? = .none, recent: [UInt32] = [10]) -> [ShotTile] {
        ShotTileRules.tiles(others: [PanelPerson(id: 10, name: "Ana"), PanelPerson(id: 11, name: "Ben")],
                            owner: PanelPerson(id: owner, name: "Me"), share: sharer.map { .init(sharerID: $0) },
                            recentSpeakers: recent, live: live, corner: .bottomRight, widthFraction: 0.25, library: lib)
    }

    // Spec: studio-recording R33.3
    func testCustomShotsFollowThePinnedTilesAndTakeTheNextKeys() {
        var lib = ShotLibrary()
        lib.save(design([.activeSpeaker, .me]))
        let t = panel(lib)
        XCTAssertEqual(t.prefix(5).map(\.label), ["Active speaker", "Everyone", "My stage", "T", "Ana"])
        XCTAssertEqual(t.prefix(5).map(\.key), [1, 2, 3, 8, 9], "R41.4: the custom scene is the eighth in the strip")
    }

    // Spec: studio-recording R33.3
    func testAnEditedPinnedShotReplacesItsTileAndKeepsItsKey() {
        var lib = ShotLibrary()
        var e = ShotBuiltIns.design("everyone")!; e.boxes[0].rect = UnitRect(x: 0.1, y: 0.1, w: 0.8, h: 0.8)
        lib.save(e)
        e = lib.design("everyone")!
        let t = panel(lib)
        XCTAssertEqual(t.map(\.label).prefix(3), ["Active speaker", "Everyone", "My stage"])
        XCTAssertEqual(t[1].shot, .design(e))
        XCTAssertEqual(t[1].key, 2)
        XCTAssertEqual(t.filter { $0.label == "Everyone" }.count, 1)
    }

    // Spec: studio-recording R32.2, R33.3
    func testTwoCustomShotsThatLookTheSameAreOneTileAndAnEmptyOneIsDropped() {
        var lib = ShotLibrary()
        lib.save(design([.activeSpeaker, .me]))
        var twin = design([.activeSpeaker, .me]); twin.id = "custom-twin"; twin.name = "Twin"
        lib.save(twin)
        var onlyShare = design([.share]); onlyShare.id = "custom-share"; onlyShare.name = "Only share"
        lib.save(onlyShare)
        let labels = panel(lib).map(\.label)
        XCTAssertTrue(labels.contains("T"))
        XCTAssertFalse(labels.contains("Twin"))
        XCTAssertFalse(labels.contains("Only share"), "nobody shares: it is My stage, which has its own tile")
    }

    // Spec: studio-recording R33.5
    func testTheDesignOnAirIsTheLiveTileWhateverItsEdits() {
        var lib = ShotLibrary()
        let d = design([.activeSpeaker, .me])
        lib.save(d)
        let t = panel(lib, live: .design(d))
        XCTAssertEqual(t.first { $0.isLive }?.label, "T")
        var older = d; older.boxes[1].border = true
        XCTAssertEqual(panel(lib, live: .design(older)).first { $0.isLive }?.label, "T", "the older copy is still that shot")
    }

    // Spec: studio-recording R33.1
    func testChatAndReactionsBoxesGiveTheOverlaysTheirArea() {
        let d = ShotDesign(id: "custom-o", name: "O", boxes: [
            ShotBox(role: .me, rect: UnitRect(x: 0, y: 0, w: 0.7, h: 1)),
            ShotBox(role: .chat, rect: UnitRect(x: 0.7, y: 0, w: 0.3, h: 0.5)),
            ShotBox(role: .reactions, rect: UnitRect(x: 0.7, y: 0.5, w: 0.3, h: 0.5)),
        ])
        let on = ShotDesignRules.overlayRegions(.design(d), sources(chat: true, reactions: true))
        XCTAssertEqual(on.chat, CGRect(x: 1344, y: 0, width: 576, height: 540))
        XCTAssertEqual(on.reactions, CGRect(x: 1344, y: 540, width: 576, height: 540))
        let off = ShotDesignRules.overlayRegions(.design(d), sources())
        XCTAssertNil(off.chat)
        XCTAssertNil(off.reactions)
        XCTAssertNil(ShotDesignRules.overlayRegions(.everyone, sources(chat: true)).chat, "a built-in keeps the corner")
    }

    // Spec: studio-recording R33.6
    func testTheEditShotsLinkSelectsTheShotOnAir() {
        XCTAssertEqual(ShotLibrary.editorSelection(for: .design(design([.me]))), "custom-t")
        XCTAssertEqual(ShotLibrary.editorSelection(for: .myStage), "myStage")
        XCTAssertEqual(ShotLibrary.editorSelection(for: .onePerson(3)), "activeSpeaker")
        XCTAssertEqual(ShotLibrary.editorSelection(for: .shareAndCamera(personID: 3, corner: .topLeft, widthFraction: 0.3)), "shareCamera")
        XCTAssertEqual(ShotLibrary.editorSelection(for: .sideBySide(1, 2)), "sideBySide")
        XCTAssertNotNil(ShotLibrary().design(ShotLibrary.editorSelection(for: .everyone)))
    }

    // Spec: studio-recording R40.1
    func testFollowTheSpeakerIsAPerBoxOptionThatOldLooksDecodeWithout() throws {
        var box = ShotBox(role: .camera2, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 1))
        XCTAssertFalse(box.follows)
        let old = try JSONEncoder().encode(box)
        XCTAssertFalse(try JSONDecoder().decode(ShotBox.self, from: old).follows, "a look from before decodes without it")
        box.followSpeaker = true
        let round = try JSONDecoder().decode(ShotBox.self, from: try JSONEncoder().encode(box))
        XCTAssertTrue(round.follows)
        XCTAssertTrue(ShotLibrary(saved: [ShotDesign(name: "x", boxes: [box])]).hasFollowingSecondCamera)
        XCTAssertTrue(ShotLibrary(saved: []).hasFollowingSecondCamera, "R48: the built-in second-camera scenes follow too")
        let resolved = ShotDesignRules.resolve(ShotDesign(name: "x", boxes: [box]), DirectorSources(camera2On: true))
        XCTAssertTrue(resolved.boxes.first?.followsSpeaker == true)
    }

    // Spec: studio-recording R38.1
    func testSavedCopiesOfTheCameraBuiltInsLoseTheirOldDefaultNames() {
        var two = ShotBuiltIns.design(ShotBuiltIns.meAndCamera2ID)!; two.name = "Me + Camera 2"
        var second = ShotBuiltIns.design(ShotBuiltIns.camera2ID)!; second.name = "Camera 2"
        var custom = ShotDesign(name: "Camera 2"); custom.name = "Camera 2"
        let lib = ShotLibrary(saved: [two, second, custom])
        XCTAssertEqual(lib.design(ShotBuiltIns.meAndCamera2ID)?.name, "Two cameras")
        XCTAssertEqual(lib.design(ShotBuiltIns.camera2ID)?.name, "Second camera")
        XCTAssertEqual(lib.saved.last?.name, "Camera 2", "a custom look the owner named that is left alone")
        XCTAssertFalse(lib.all.map(\.name).contains("Me + Camera 2"))
    }
}

import XCTest

/// Where the Meeting setup's saved values live (layouts-builder R50): app-wide, in `MeetingSetupStore`, never in a
/// workspace. Picking, starting with or applying a workspace changes none of them.
final class MeetingSetupStoreTests: XCTestCase {

    private func piece(_ shape: WebcamShape, width: Double = 0.24) -> LayoutCamera {
        var c = LayoutCamera()
        c.shape = shape
        c.widthFraction = width
        return c
    }

    private func share(_ kind: ShareTarget.Kind) -> ShareTarget {
        var s = ShareTarget()
        s.kind = kind
        return s
    }

    private let fallback = MeetingSetup.Values(cameraState: .off, cameraPiece: LayoutCamera(), share: ShareTarget())

    private func defaults() -> UserDefaults {
        let name = "setup-store-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // Spec: layouts-builder R50.2
    func testNothingSavedReadsAsTheFallback() {
        XCTAssertEqual(MeetingSetupStore.load(from: defaults(), fallback: fallback), fallback)
    }

    // Spec: layouts-builder R50.2
    func testWhatIsSavedComesBackAndOnlyTheNamedSettingsAreWritten() {
        let d = defaults()
        let values = MeetingSetup.Values(cameraState: .off, cameraPiece: piece(.square, width: 0.3), share: share(.window))
        MeetingSetupStore.save(values, settings: [.share], to: d)
        let first = MeetingSetupStore.load(from: d, fallback: fallback)
        XCTAssertEqual(first.share, share(.window))
        XCTAssertEqual(first.cameraState, fallback.cameraState, "not written")
        XCTAssertEqual(first.cameraPiece, fallback.cameraPiece, "not written")
        MeetingSetupStore.save(values, settings: Set(MeetingSetup.Setting.allCases), to: d)
        XCTAssertEqual(MeetingSetupStore.load(from: d, fallback: fallback), values.simplifiedState)
    }

    // Spec: layouts-builder R50.2 (one app is no longer offered: it reads as the whole screen)
    func testASavedAppShareReadsAsTheWholeScreen() {
        let d = defaults()
        MeetingSetupStore.save(MeetingSetup.Values(cameraState: .everyoneAndMe, cameraPiece: LayoutCamera(), share: share(.app)),
                               settings: [.share], to: d)
        XCTAssertEqual(MeetingSetupStore.load(from: d, fallback: fallback).share.kind, .display)
    }

    // Spec: layouts-builder R50.2: picking another workspace is not a setup event. The library carries no share, so
    // selecting, starting with or applying a workspace cannot reach the saved share.
    func testPickingAWorkspaceLeavesTheSavedSetupAlone() throws {
        let d = defaults()
        let saved = MeetingSetup.Values(cameraState: .onlyEveryone, cameraPiece: piece(.cutout), share: share(.whiteboard))
        MeetingSetupStore.save(saved, settings: Set(MeetingSetup.Setting.allCases), to: d)
        var lib = LayoutLibrary(templates: LayoutLibrary.builtIns())
        for t in lib.templates { lib.select(t.id) }
        lib.select(nil)
        XCTAssertEqual(MeetingSetupStore.load(from: d, fallback: fallback), saved.simplifiedState)
        var setup = MeetingSetup(saved: saved)
        XCTAssertTrue(setup.apply(.start).inUse.isEmpty, "Start with a workspace changes nothing in use")
        XCTAssertEqual(setup.share, share(.whiteboard))
        XCTAssertEqual(setup.saved.share, share(.whiteboard))
    }

    // Spec: layouts-builder R50.2: Start drops a for-this-meeting share (that is Start's own rule, R5.1) and nothing else.
    func testStartDropsAMeetingChangeButNeverTouchesTheSavedShare() {
        var setup = MeetingSetup(saved: MeetingSetup.Values(cameraState: .everyoneAndMe, cameraPiece: LayoutCamera(), share: share(.display)))
        setup.change(.share(share(.nothing)), meetingLive: true)
        XCTAssertEqual(setup.share, share(.nothing))
        setup.apply(.start)
        XCTAssertEqual(setup.share, share(.display))
        XCTAssertEqual(setup.saved.share, share(.display))
    }

    // MARK: The move out of the workspaces

    private func oldLibraryJSON(active: String?) -> Data {
        let leave = LayoutLibrary.shipped(LayoutLibrary.leaveAlone)!, raj = LayoutLibrary.shipped(LayoutLibrary.rajMode)!
        func withOldKeys(_ t: LayoutTemplate, camera: [String: Any], share: [String: Any], state: String) -> [String: Any] {
            var obj = (try! JSONSerialization.jsonObject(with: JSONEncoder().encode(t))) as! [String: Any]
            obj["camera"] = camera
            obj["share"] = share
            obj["cameraState"] = state
            return obj
        }
        let templates = [
            withOldKeys(leave, camera: ["shape": "square", "widthFraction": 0.31], share: ["kind": "window", "appBundleID": "com.apple.Keynote"], state: "off"),
            withOldKeys(raj, camera: ["shape": "cutout"], share: ["kind": "whiteboard"], state: "onlyEveryone"),
        ]
        var root: [String: Any] = ["version": 1, "templates": templates]
        root["activeID"] = active == "raj" ? raj.id.uuidString : leave.id.uuidString
        return try! JSONSerialization.data(withJSONObject: root)
    }

    // Spec: layouts-builder R50.5: an older library that saved a camera, share and camera state in each workspace
    // hands the active workspace's to the app once; the workspaces then decode and save without them.
    func testTheActiveWorkspacesOldValuesBecomeTheAppWideOnes() throws {
        let d = defaults()
        d.set(oldLibraryJSON(active: "leave"), forKey: LayoutLibrary.defaultsKey)
        XCTAssertTrue(MeetingSetupStore.migrateFromWorkspaces(defaults: d))
        let values = MeetingSetupStore.load(from: d, fallback: fallback)
        XCTAssertEqual(values.cameraPiece.shape, .square)
        XCTAssertEqual(values.cameraPiece.widthFraction, 0.31)
        XCTAssertEqual(values.share.kind, .window)
        XCTAssertEqual(values.share.appBundleID, "com.apple.Keynote")
        XCTAssertEqual(values.cameraState, .off)

        let lib = try XCTUnwrap(LayoutLibrary.load(from: d))
        XCTAssertEqual(lib.templates.count, 2, "no workspace is lost")
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(lib), encoding: .utf8))
        for key in ["\"camera\"", "\"share\"", "\"cameraState\""] { XCTAssertFalse(json.contains(key), key) }
    }

    // Spec: layouts-builder R50.5
    func testTheMigrationTakesTheActiveWorkspaceNotTheFirst() {
        let d = defaults()
        d.set(oldLibraryJSON(active: "raj"), forKey: LayoutLibrary.defaultsKey)
        MeetingSetupStore.migrateFromWorkspaces(defaults: d)
        let values = MeetingSetupStore.load(from: d, fallback: fallback)
        XCTAssertEqual(values.cameraPiece.shape, .cutout)
        XCTAssertEqual(values.share.kind, .whiteboard)
        XCTAssertEqual(values.cameraState, .everyoneAndMe, "the camera is on or off now: Only the meeting reads as on")
    }

    // Spec: layouts-builder R50.5: once only, and a later save of the app-wide values is never overwritten by it.
    func testTheMigrationRunsOnce() {
        let d = defaults()
        d.set(oldLibraryJSON(active: "leave"), forKey: LayoutLibrary.defaultsKey)
        XCTAssertTrue(MeetingSetupStore.migrateFromWorkspaces(defaults: d))
        let mine = MeetingSetup.Values(cameraState: .everyoneAndMe, cameraPiece: piece(.circle), share: share(.display))
        MeetingSetupStore.save(mine, settings: Set(MeetingSetup.Setting.allCases), to: d)
        XCTAssertFalse(MeetingSetupStore.migrateFromWorkspaces(defaults: d))
        XCTAssertEqual(MeetingSetupStore.load(from: d, fallback: fallback), mine.simplifiedState)
    }

    // Spec: layouts-builder R50.5: no library, a library with nothing old in it, or damage: the flag is set, nothing breaks.
    func testTheMigrationShrugsAtNothingToMove() throws {
        let none = defaults()
        XCTAssertFalse(MeetingSetupStore.migrateFromWorkspaces(defaults: none))
        XCTAssertTrue(none.bool(forKey: MeetingSetupStore.migratedKey))
        let clean = defaults()
        LayoutLibrary(templates: LayoutLibrary.builtIns()).save(to: clean)
        XCTAssertFalse(MeetingSetupStore.migrateFromWorkspaces(defaults: clean))
        let broken = defaults()
        broken.set(Data("not json".utf8), forKey: LayoutLibrary.defaultsKey)
        XCTAssertFalse(MeetingSetupStore.migrateFromWorkspaces(defaults: broken))
        XCTAssertEqual(MeetingSetupStore.load(from: broken, fallback: fallback), fallback)
    }

    // Spec: layouts-builder R50.1: an old workspace's camera and share keys (and a hidden-from-everyone piece) decode
    // without them, keeping the pieces.
    func testAnOldWorkspaceFileLoadsItsWindowsAndDropsTheRest() throws {
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old","oneDisplay":[{"kind":{"type":"chat"},"rect":{"x":0,"y":0,"w":0.25,"h":1},"showsToEveryone":false}],
         "twoDisplays":{"second":[],"secondUUID":"","sharedDisplay":"second"},
         "camera":{"shape":"cutout"},"share":{"kind":"nothing"},"cameraState":"off"}
        """
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: Data(json.utf8))
        XCTAssertEqual(t.name, "Old")
        XCTAssertEqual(t.oneDisplay.map(\.kind), [.chat])
        XCTAssertNotNil(t.twoDisplays)
        let again = try XCTUnwrap(String(data: JSONEncoder().encode(t), encoding: .utf8))
        for key in ["\"camera\"", "\"share\"", "\"cameraState\"", "sharedDisplay", "showsToEveryone"] { XCTAssertFalse(again.contains(key), key) }
    }

    // Spec: layouts-builder R50.2: every launch starts with share off and the camera on, keeping what was shared before.
    func testLaunchTurnsShareOffAndTheCameraOn() {
        var whole = ShareTarget()
        whole.kind = .window
        whole.appBundleID = "com.apple.Keynote"
        let saved = MeetingSetup.Values(cameraState: .off, cameraPiece: piece(.cutout), share: whole)
        let launched = LaunchDefaults.applying(to: saved, cameraAvailable: true)
        XCTAssertEqual(launched.cameraState, .everyoneAndMe)
        XCTAssertTrue(launched.share.sharesNothing)
        XCTAssertEqual(launched.share.kindBeforeOff, .window)
        XCTAssertEqual(launched.cameraPiece, saved.cameraPiece, "the camera piece is kept")
        XCTAssertFalse(LaunchDefaults.applying(to: saved, cameraAvailable: false).share.sharesNothing, "no camera: the screen stays")
    }

    // Spec: meeting-setup R6.2
    func testADragSavesOnlyTheDraggedPiece() {
        var saved = piece(.roundedRectangle, width: 0.2)
        saved.cutoutHeightFraction = 0.7
        saved.cutoutRightInset = 0.1
        let box = PresenceBox(widthFraction: 0.3, rightInset: 0.2, bottomInset: 0.1,
                              cutoutHeightFraction: 0.4, cutoutRightInset: 0.5, isCutout: false)
        let dragged = saved.placing(box)
        XCTAssertEqual(dragged.shape, .roundedRectangle)
        XCTAssertEqual(dragged.widthFraction, 0.3)
        XCTAssertEqual(dragged.rightInset, 0.2)
        XCTAssertEqual(dragged.bottomInset, 0.1)
        XCTAssertEqual(dragged.cutoutHeightFraction, 0.7, "the cutout numbers came from the box's working copy: not taken")
        XCTAssertEqual(dragged.cutoutRightInset, 0.1)
    }

    // Spec: meeting-setup R6.2
    func testACutoutDragSavesOnlyTheCutoutNumbers() {
        let saved = piece(.cutout, width: 0.2)
        let box = PresenceBox(widthFraction: 0.5, rightInset: 0.5, bottomInset: 0.5,
                              cutoutHeightFraction: 0.4, cutoutRightInset: 0.3, isCutout: true)
        let dragged = saved.placing(box)
        XCTAssertEqual(dragged.cutoutHeightFraction, 0.4)
        XCTAssertEqual(dragged.cutoutRightInset, 0.3)
        XCTAssertEqual(dragged.widthFraction, 0.2)
        XCTAssertEqual(dragged.rightInset, saved.rightInset)
        XCTAssertEqual(dragged.bottomInset, saved.bottomInset)
    }

    // Spec: meeting-setup R6.2
    func testADragIsClampedToTheRangesTheBubbleAllows() {
        let box = PresenceBox(widthFraction: 2, rightInset: -1, bottomInset: 5,
                              cutoutHeightFraction: 0, cutoutRightInset: 3, isCutout: false)
        let dragged = LayoutCamera().placing(box)
        XCTAssertEqual(dragged.widthFraction, 0.6)
        XCTAssertEqual(dragged.rightInset, 0)
        XCTAssertEqual(dragged.bottomInset, 0.9)
        let cut = piece(.cutout).placing(PresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                     cutoutHeightFraction: 0, cutoutRightInset: 3, isCutout: true))
        XCTAssertEqual(cut.cutoutHeightFraction, 0.3)
        XCTAssertEqual(cut.cutoutRightInset, 0.95)
    }
}

private extension MeetingSetup.Values {
    /// The store reads a camera state through `simplified`, so a comparison does too.
    var simplifiedState: MeetingSetup.Values {
        MeetingSetup.Values(cameraState: cameraState.simplified, cameraPiece: cameraPiece, share: share)
    }
}

import XCTest

final class LayoutMigrationTests: XCTestCase {
    private let site = "https://example.test/index.html"

    private func defaults(_ values: [String: Any] = [:]) -> UserDefaults {
        let name = "layout-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        for (k, v) in values { d.set(v, forKey: k) }
        return d
    }

    private func workspaceJSON(_ json: String) -> Data { Data(json.utf8) }

    // MARK: Fresh-install defaults (studio-recording R23)

    // Spec: studio-recording R23.2: "no layout" is Leave my windows alone, active, and it moves no window.
    func testFreshInstallStartsOnLeaveMyWindowsAlone() {
        let lib = LayoutLibrary.loadOrMigrate(from: defaults(), defaultSiteURL: site)
        XCTAssertEqual(lib.active?.starter, LayoutLibrary.leaveAlone)
        XCTAssertEqual(lib.active?.movesWindows, false)
        XCTAssertTrue(lib.active?.oneDisplay.isEmpty ?? false)
    }

    // Spec: studio-recording R23.4: share starts off ("Just me") when a camera exists.
    func testFreshInstallStartsWithShareOffWhenACameraExists() {
        let lib = LayoutLibrary.loadOrMigrate(from: defaults(), defaultSiteURL: site, cameraAvailable: true)
        XCTAssertEqual(lib.active?.share?.kind, .nothing)
        XCTAssertEqual(lib.active?.share?.kindBeforeOff, .display, "turning share on restores the whole screen")
    }

    // Spec: studio-recording R23.5: no camera, so share off would be an empty picture: share stays on.
    func testFreshInstallWithNoCameraKeepsTheWholeScreen() {
        let lib = LayoutLibrary.loadOrMigrate(from: defaults(), defaultSiteURL: site, cameraAvailable: false)
        XCTAssertEqual(lib.active?.share?.kind, .display)
        XCTAssertEqual(FreshInstallDefaults.share(cameraAvailable: false).kind, .display)
        XCTAssertEqual(FreshInstallDefaults.share(cameraAvailable: true).kind, .nothing)
    }

    // MARK: Every launch (studio-recording R23.7 to R23.9)

    private func ownedLibrary() -> (LayoutLibrary, UUID) {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        var mine = LayoutTemplate(name: "Raj San Mode copy")
        var share = ShareTarget(); share.kind = .window; share.appBundleID = "com.apple.Safari"
        mine.share = share
        lib.templates.append(mine)
        lib.activeID = mine.id
        return (lib, mine.id)
    }

    // Spec: studio-recording R23.7: at launch the active layout is Leave my windows alone, whatever was saved.
    func testLaunchMakesLeaveMyWindowsAloneActive() {
        let (lib, _) = ownedLibrary()
        let out = LaunchDefaults.applying(to: lib, cameraAvailable: true)
        XCTAssertEqual(out.active?.starter, LayoutLibrary.leaveAlone)
    }

    // Spec: studio-recording R23.7: the library is kept: every layout stays, and the person's own layout keeps its share.
    func testLaunchKeepsEveryLayoutAndItsOwnShare() {
        let (lib, id) = ownedLibrary()
        let out = LaunchDefaults.applying(to: lib, cameraAvailable: true)
        XCTAssertEqual(out.templates.count, lib.templates.count)
        XCTAssertEqual(out.template(id: id), lib.template(id: id))
    }

    // Spec: studio-recording R23.8: share is off at launch, remembering the last real kind; no camera keeps it on.
    func testLaunchTurnsShareOffAndRemembersTheLastKind() {
        var (lib, _) = ownedLibrary()
        var wb = ShareTarget(); wb.kind = .whiteboard
        let i = lib.templates.firstIndex { $0.starter == LayoutLibrary.leaveAlone }!
        lib.templates[i].share = wb
        let out = LaunchDefaults.applying(to: lib, cameraAvailable: true)
        let share = out.template(id: lib.templates[i].id)?.share
        XCTAssertEqual(share?.kind, .nothing)
        XCTAssertEqual(share?.kindBeforeOff, .whiteboard)
        let noCam = LaunchDefaults.applying(to: lib, cameraAvailable: false)
        XCTAssertEqual(noCam.active?.share?.kind, .whiteboard)
    }

    // Spec: studio-recording R23.9: auto-record is off at launch.
    func testLaunchTurnsAutoRecordOff() {
        XCTAssertFalse(LaunchDefaults.autoRecord)
    }

    // Spec: studio-recording R23.6: a saved share target is a saved value; it is never replaced by the default.
    func testASavedShareTargetIsNotOverwrittenByTheDefault() throws {
        var saved = ShareTarget(); saved.kind = .window; saved.appBundleID = "com.apple.Safari"
        let d = defaults([LayoutCamera.shareDefaultsKey: try JSONEncoder().encode(saved)])
        let lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site, cameraAvailable: true)
        XCTAssertNotEqual(lib.active?.share?.kind, .nothing)
    }

    // Spec: studio-recording R23.6: an existing library keeps its share and its active layout.
    func testAnExistingLibraryIsLeftAlone() {
        let d = defaults()
        var first = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site, cameraAvailable: true)
        var raj = first.templates.first { $0.starter == LayoutLibrary.rajMode }!
        raj.share = ShareTarget()
        first.templates = first.templates.map { $0.id == raj.id ? raj : $0 }
        first.activeID = raj.id
        XCTAssertTrue(first.save(to: d))
        let again = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site, cameraAvailable: true)
        XCTAssertEqual(again.active?.starter, LayoutLibrary.rajMode)
        XCTAssertEqual(again.active?.share?.kind, .display)
    }

    // MARK: Migration

    // MARK: Shown-to-everyone flip

    private func hiddenLibrary() -> LayoutLibrary {
        let hidden = { (k: LayoutPiece.Kind) in LayoutPiece(kind: k, rect: .full, showsToEveryone: false) }
        let t = LayoutTemplate(name: "Mine",
                               oneDisplay: [hidden(.meeting(fillsDisplay: false, startsHidden: false)), hidden(.chat),
                                            hidden(.view(.activeSpeaker, startsHidden: false)),
                                            hidden(.app(AppPiece(bundleID: "com.apple.Safari")))],
                               twoDisplays: TwoDisplay(second: [hidden(.meeting(fillsDisplay: true, startsHidden: false))]))
        return LayoutLibrary(templates: [t])
    }

    // The Greenroom-window flip leaves other apps to their own migration (below); it no longer pins Safari to false.
    func testFlipShowsEveryPieceThatOffersTheSwitch() {
        var lib = hiddenLibrary()
        lib.showEverythingToEveryone()
        let t = lib.templates[0]
        for p in t.oneDisplay + t.twoDisplays!.second where p.kind.app == nil {
            XCTAssertTrue(p.showsToEveryone)
        }
    }

    // R7.1, R16: pieces saved before 02169d9 carry 📡 false for apps; once, every app piece goes on so day one looks the same.
    func testExistingAppPiecesGoOnceAndALaterOffSurvives() {
        let d = defaults()
        hiddenLibrary().save(to: d)
        d.set(true, forKey: LayoutLibrary.shownToEveryoneMigratedKey)   // the old flip already ran
        var lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        var mine = lib.templates.first { $0.name == "Mine" }!
        XCTAssertTrue(mine.oneDisplay[3].showsToEveryone, "Safari 📡 on after the migration")
        XCTAssertTrue(d.bool(forKey: LayoutLibrary.appsShownMigratedKey))
        mine.oneDisplay[3].showsToEveryone = false
        lib.update(mine)
        lib.save(to: d)
        let again = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertFalse(again.templates.first { $0.name == "Mine" }!.oneDisplay[3].showsToEveryone)
    }

    func testFlipRunsOnceAndALaterHideSurvives() {
        let d = defaults()
        hiddenLibrary().save(to: d)
        var lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertTrue(d.bool(forKey: LayoutLibrary.shownToEveryoneMigratedKey))
        XCTAssertTrue(lib.templates.first { $0.name == "Mine" }!.oneDisplay[1].showsToEveryone)
        var mine = lib.templates.first { $0.name == "Mine" }!
        mine.oneDisplay[1].showsToEveryone = false
        lib.update(mine)
        lib.save(to: d)
        let again = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertFalse(again.templates.first { $0.name == "Mine" }!.oneDisplay[1].showsToEveryone)
    }

    // Owner request: Raj Mode is now "Raj San Mode"; a saved layout still named "Raj Mode" follows, once.
    func testSavedRajModeIsRenamedOnceAndAnEditedNameIsLeftAlone() {
        let d = defaults()
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let ri = lib.templates.firstIndex { $0.starter == LayoutLibrary.rajMode }!
        lib.templates[ri].name = "Raj Mode"
        var mine = LayoutLibrary.starters()[1]; mine.name = "Raj Mode"; mine.starter = nil   // yours, not a starter
        lib.templates.append(mine)
        lib.save(to: d)
        let after = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(after.templates.first { $0.starter == LayoutLibrary.rajMode }?.name, "Raj San Mode")
        XCTAssertEqual(after.templates.last?.name, "Raj Mode", "only the starter is renamed")
        XCTAssertTrue(d.bool(forKey: LayoutLibrary.rajRenamedKey))

        var edited = LayoutLibrary(templates: LayoutLibrary.starters())
        let ei = edited.templates.firstIndex { $0.starter == LayoutLibrary.rajMode }!
        edited.templates[ei].name = "My Raj"
        let d2 = defaults()
        edited.save(to: d2)
        XCTAssertEqual(LayoutLibrary.loadOrMigrate(from: d2, defaultSiteURL: site)
            .templates.first { $0.starter == LayoutLibrary.rajMode }?.name, "My Raj")
    }

    func testTheRenameRunsOnlyOnce() {
        let d = defaults()
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        lib.save(to: d)
        _ = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        var saved = LayoutLibrary.load(from: d)!
        let i = saved.templates.firstIndex { $0.starter == LayoutLibrary.rajMode }!
        saved.templates[i].name = "Raj Mode"   // the owner typed the old name back
        saved.save(to: d)
        XCTAssertEqual(LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
            .templates.first { $0.starter == LayoutLibrary.rajMode }?.name, "Raj Mode")
    }

    func testFreshInstallRecordsTheFlipAsDone() {
        let d = defaults()
        _ = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertTrue(d.bool(forKey: LayoutLibrary.shownToEveryoneMigratedKey))
    }

    func testDefaultSettingsMakeOnlyStartersAndNoneIsActive() {
        let d = defaults()
        let lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(lib.templates.map(\.name), LayoutLibrary.starters().map(\.name))
        XCTAssertEqual(lib.active?.starter, LayoutLibrary.leaveAlone)
        XCTAssertNotNil(d.data(forKey: "layoutLibrary"), "written back so it runs once")
    }

    func testUntouchedSettingsKeysStillMeanDefault() {
        let d = defaults(["mainAppBundleID": "com.google.Chrome", "mainAppURL": site, "mainAppOnStart": true,
                          "peopleViewOnStart": false, "browserClosesOnStop": false])
        d.set(workspaceJSON(#"{"mainFraction":0.5,"mainOnLeft":true,"sideShowsZoomTile":true,"sideShowsChat":true,"zoomSlotRatio":0.4,"arrangeWindowsOnStart":false}"#),
              forKey: "workspaceLayout")
        XCTAssertNil(LegacyLayoutSettings.read(from: d, defaultSiteURL: site).asTemplate())
    }

    func testThisMacsSettings() throws {
        // What `defaults read` showed on the owner's Mac: a Primeum browser at
        // 75%, closes on stop, a participant view on start, arrange NOT on.
        let d = defaults(["mainAppBundleID": "com.primeum.Browser", "mainAppURL": "https://www.bookfusion.com",
                          "browserClosesOnStop": true, "peopleViewOnStart": true,
                          "peopleViewDisplayUUID": "", "speakerTileShortcutEnabled": true])
        d.set(workspaceJSON(#"{"zoomSlotRatio":0.29933763586956524,"sideShowsZoomTile":true,"mainOnLeft":true,"mainFraction":0.75,"sideShowsChat":true}"#),
              forKey: "workspaceLayout")
        let lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(lib.templates.map(\.name), LayoutLibrary.starters().map(\.name) + ["Your previous workspace"])
        XCTAssertEqual(lib.active?.starter, LayoutLibrary.leaveAlone, "arrange was off, so Leave my windows alone")
        let t = try XCTUnwrap(lib.templates.last)

        // ADR 0002: with the participant view on a second display, the main arrangement is the one that
        // was shown on the main display there: the app and the full-column Chat.
        XCTAssertEqual(t.oneDisplay.count, 2)
        let app = try XCTUnwrap(t.oneDisplay.first { $0.kind.app != nil })
        XCTAssertEqual(app.kind.app?.bundleID, "com.primeum.Browser")
        XCTAssertEqual(app.kind.app?.url, "https://www.bookfusion.com")
        XCTAssertEqual(app.kind.app?.closesOnStop, true)
        XCTAssertEqual(app.kind.app?.opensAtStart, true)
        XCTAssertEqual(app.rect, UnitRect(x: 0, y: 0, w: 0.75, h: 1))
        XCTAssertEqual(t.oneDisplay.first { $0.kind.isChat }?.rect, UnitRect(x: 0.75, y: 0, w: 0.25, h: 1))

        let two = try XCTUnwrap(t.twoDisplays)
        XCTAssertEqual(two.second.count, 1)
        XCTAssertEqual(two.second.first?.kind, .meeting(fillsDisplay: true, startsHidden: false))
    }

    func testArrangeOnMakesThePreviousLayoutActive() {
        let d = defaults(["mainAppBundleID": "com.apple.Safari"])
        d.set(workspaceJSON(#"{"arrangeWindowsOnStart":true,"mainOnLeft":false,"mainFraction":0.6}"#), forKey: "workspaceLayout")
        let lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(lib.active?.name, "Your previous workspace")
        let app = lib.active?.oneDisplay.first { $0.kind.app != nil }
        XCTAssertEqual(app?.rect.x ?? -1, 0.4, accuracy: 1e-9)   // app on the right
    }

    func testSideColumnToggles() throws {
        var s = LegacyLayoutSettings()
        s.sideShowsZoomTile = false
        let t = try XCTUnwrap(s.asTemplate())
        XCTAssertFalse(t.oneDisplay.contains { $0.kind.isMeeting })
        XCTAssertEqual(t.oneDisplay.first { $0.kind.isChat }?.rect.h ?? 0, 1, accuracy: 1e-9)
    }

    func testOldKeysAreLeftInPlace() {
        let d = defaults(["mainAppBundleID": "com.apple.Safari", "peopleViewOnStart": true])
        _ = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(d.string(forKey: "mainAppBundleID"), "com.apple.Safari")
        XCTAssertEqual(d.bool(forKey: "peopleViewOnStart"), true)
    }

    func testMigrationRunsOnce() {
        let d = defaults(["mainAppBundleID": "com.apple.Safari"])
        var lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        lib.delete(lib.templates.last!.id)
        lib.save(to: d)
        d.set("com.apple.Notes", forKey: "mainAppBundleID")
        XCTAssertEqual(LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site), lib)
    }

    // MARK: Storage

    func testRoundTrip() throws {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        lib.templates[0].addSecondDisplay()
        lib.select(lib.templates[0].id)
        let data = try JSONEncoder().encode(lib)
        XCTAssertEqual(try JSONDecoder().decode(LayoutLibrary.self, from: data), lib)
    }

    func testPartialJSONDecodesWhatItCan() throws {
        let json = #"{"templates":[{"name":"Only a name"},{"id":"not-a-uuid","oneDisplay":[{"kind":{"type":"chat"}},{"kind":{"type":"mystery"}},{"rect":{"x":0.1}}]}],"activeID":"00000000-0000-0000-0000-000000000000"}"#
        let lib = try JSONDecoder().decode(LayoutLibrary.self, from: Data(json.utf8))
        XCTAssertEqual(lib.templates.count, 2)
        XCTAssertEqual(lib.templates[0].name, "Only a name")
        XCTAssertEqual(lib.templates[1].name, "Untitled workspace")
        XCTAssertEqual(lib.templates[1].oneDisplay.count, 1, "unknown and kind-less pieces are dropped")
        XCTAssertNil(lib.activeID, "an active id that matches nothing means None")
        XCTAssertEqual(try JSONDecoder().decode(LayoutLibrary.self, from: Data("{}".utf8)).templates.count, 0)
    }

    // MARK: Editing

    private func starter(_ key: String) -> LayoutTemplate {
        LayoutLibrary.starters().first { $0.starter == key }!
    }

    func testStartersAreTheDocumentedShapes() {
        let s = LayoutLibrary.starters()
        XCTAssertEqual(s.compactMap(\.starter), [LayoutLibrary.leaveAlone, LayoutLibrary.rajMode, LayoutLibrary.roomLaptop])
        // The one-display speaker is the Active speaker view, never a Meeting window.
        for t in s {
            XCTAssertFalse(t.oneDisplay.contains { $0.kind.isMeeting }, t.name)
            let speakers = t.oneDisplay.filter { $0.kind.view == .activeSpeaker }.count
            XCTAssertEqual(speakers, 0, t.name)
        }
    }

    // The owner's own saved layout, shipped as Raj San Mode's default (owner, 2026-11-27).
    func testRajSanModeIsTheOwnersSavedLayout() throws {
        let raj = starter(LayoutLibrary.rajMode)
        XCTAssertEqual(raj.oneDisplay.count, 2)
        XCTAssertFalse(raj.oneDisplay.contains { $0.kind.isView }, "no speaker piece")
        XCTAssertEqual(raj.oneDisplay[0].rect, UnitRect(x: 0, y: 0, w: 0.75, h: 1))
        XCTAssertEqual(raj.oneDisplay[1].rect, UnitRect(x: 0.75, y: 0, w: 0.25, h: 7.0 / 12))
        XCTAssertTrue(raj.oneDisplay.allSatisfy(\.showsToEveryone))
        XCTAssertEqual(raj.twoDisplays?.sharedSlot, .main)
        XCTAssertEqual(raj.camera?.shape, .cutout)
        XCTAssertEqual(raj.camera?.cutoutHeightFraction ?? 0, 0.45, accuracy: 1e-9)
        XCTAssertEqual(raj.camera?.cutoutRightInset ?? 0, 0.067, accuracy: 1e-9)
        XCTAssertEqual(raj.camera?.widthFraction, 0.24)
        XCTAssertEqual(raj.camera?.rightInset, 0.045)
        XCTAssertEqual(raj.camera?.bottomInset, 0.06)
        XCTAssertEqual(raj.share?.kind, .display)
        XCTAssertEqual(raj.share?.followsSlideShow, true)
        XCTAssertEqual(raj.cameraState, .onlyEveryone, "Only the meeting")
    }

    func testRajModeGeometryIsValid() throws {
        let raj = starter(LayoutLibrary.rajMode)
        func cells(_ r: UnitRect) -> [Int] { [r.x, r.y, r.w, r.h].map { Int(($0 * 12).rounded()) } }
        XCTAssertEqual(raj.oneDisplay.map { cells($0.rect) }, [[0, 0, 9, 12], [9, 0, 3, 7]])
        XCTAssertEqual(raj.oneDisplay.first?.kind.app?.bundleID, LayoutLibrary.builtInBrowserBundleID)
        XCTAssertEqual(raj.oneDisplay.first?.kind.app?.opensAtStart, true)
        XCTAssertTrue(raj.oneDisplay[1].kind.isChat)
        let two = try XCTUnwrap(raj.twoDisplays)
        XCTAssertEqual(two.second.first?.kind, .meeting(fillsDisplay: true, startsHidden: false))
        XCTAssertEqual(two.second.first?.rect, .full)

        // No overlap and the minimums hold, on a laptop and a large display.
        let versions = [raj.oneDisplay, two.second]
        for display in [CGSize(width: 1280, height: 720), CGSize(width: 1440, height: 900), CGSize(width: 2560, height: 1440)] {
            for pieces in versions {
                for (i, p) in pieces.enumerated() {
                    let min = LayoutGeometry.minimumUnitSize(for: p.kind, display: display)
                    XCTAssertGreaterThanOrEqual(p.rect.w + 1e-9, min.w, "\(p.kind) too narrow on \(display)")
                    XCTAssertGreaterThanOrEqual(p.rect.h + 1e-9, min.h, "\(p.kind) too short on \(display)")
                    XCTAssertLessThanOrEqual(p.rect.maxX, 1 + 1e-9)
                    XCTAssertLessThanOrEqual(p.rect.maxY, 1 + 1e-9)
                    for q in pieces[(i + 1)...] {
                        XCTAssertFalse(LayoutGeometry.overlaps(p.rect, q.rect))
                    }
                }
            }
        }
    }

    func testResetToDefaultsReplacesEverythingAndMeansNone() {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let mine = lib.addBlank()
        var previous = LayoutTemplate(name: "Your previous workspace")
        previous.starter = nil
        lib.templates.append(previous)
        lib.templates[0].oneDisplay = []
        lib.delete(lib.templates[1].id)
        lib.select(mine)
        XCTAssertEqual(lib.userLayoutCount, 2)
        lib.resetToDefaults()
        XCTAssertEqual(lib.userLayoutCount, 0)
        XCTAssertEqual(lib.active?.starter, LayoutLibrary.leaveAlone)
        XCTAssertNil(lib.template(id: mine))
        XCTAssertEqual(lib.templates.map(\.starter), LayoutLibrary.starters().map(\.starter))
        XCTAssertEqual(lib.templates.map(\.oneDisplay.count), LayoutLibrary.starters().map(\.oneDisplay.count))
        XCTAssertNotNil(lib.templates.first { $0.starter == LayoutLibrary.rajMode }, "Raj San Mode is back")
    }

    func testRajModeIsAppendedOnceToAnExistingLibrary() throws {
        // A library saved before Raj San Mode: the two original starters, one deleted, one of yours.
        var old = LayoutLibrary(templates: [LayoutTemplate(name: "Teach from a browser", starter: LayoutLibrary.teachFromBrowser),
                                            LayoutTemplate(name: "Meeting and chat", starter: LayoutLibrary.meetingAndChat)])
        old.delete(old.templates.first { $0.starter == LayoutLibrary.meetingAndChat }!.id)
        let mine = old.addBlank()
        old.select(mine)
        let d = defaults()
        old.save(to: d)

        let first = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(first.templates.filter { $0.starter == LayoutLibrary.rajMode }.count, 1, "added once")
        XCTAssertEqual(first.activeID, mine, "the Start layout is not changed")
        XCTAssertNil(first.templates.first { $0.starter == LayoutLibrary.meetingAndChat }, "a deleted starter stays deleted")

        // Deleting Raj San Mode sticks across launches.
        var again = first
        again.delete(again.templates.first { $0.starter == LayoutLibrary.rajMode }!.id)
        again.save(to: d)
        let second = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertNil(second.templates.first { $0.starter == LayoutLibrary.rajMode })
        XCTAssertEqual(second, again)
    }

    func testFreshInstallRecordsKnownStartersSoDeletedOnesStayGone() {
        let d = defaults()
        var lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        XCTAssertEqual(lib.templates.compactMap(\.starter).count, 3)
        lib.delete(lib.templates.first { $0.starter == LayoutLibrary.rajMode }!.id)
        lib.save(to: d)
        XCTAssertNil(LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site).templates.first { $0.starter == LayoutLibrary.rajMode })
    }

    func testDeletingTheActiveTemplateMeansLeaveMyWindowsAlone() {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        lib.select(lib.templates[1].id)
        lib.delete(lib.templates[1].id)
        XCTAssertEqual(lib.active?.starter, LayoutLibrary.leaveAlone)
    }

    func testDuplicateGivesFreshIDs() throws {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let raj = lib.templates.first { $0.starter == LayoutLibrary.rajMode }!
        let copyID = try XCTUnwrap(lib.duplicate(raj.id))
        let copy = try XCTUnwrap(lib.template(id: copyID))
        XCTAssertEqual(copy.name, "Raj San Mode copy")
        XCTAssertNil(copy.starter)
        XCTAssertTrue(Set(copy.oneDisplay.map(\.id)).isDisjoint(with: raj.oneDisplay.map(\.id)))
    }

    func testRenameIgnoresEmptyNames() {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let id = lib.templates[1].id   // rename an ordinary one
        lib.rename(id, to: "   ")
        XCTAssertEqual(lib.templates[1].name, "Raj San Mode")
        lib.rename(id, to: "  Mine ")
        XCTAssertEqual(lib.templates[1].name, "Mine")
    }

    func testPieceLimits() {
        var t = LayoutTemplate(name: "t")
        XCTAssertTrue(t.canAdd(.meeting(fillsDisplay: false, startsHidden: false), to: .main))
        t.oneDisplay.append(LayoutPiece(kind: .meeting(fillsDisplay: false, startsHidden: false), rect: .full))
        XCTAssertFalse(t.canAdd(.meeting(fillsDisplay: false, startsHidden: false), to: .main))
        t.oneDisplay.append(LayoutPiece(kind: .app(AppPiece(bundleID: "a")), rect: .full))
        XCTAssertFalse(t.canAdd(.app(AppPiece(bundleID: "a")), to: .main), "one piece per app")
        for id in ["b", "c", "d"] { t.oneDisplay.append(LayoutPiece(kind: .app(AppPiece(bundleID: id)), rect: .full)) }
        XCTAssertFalse(t.canAdd(.app(AppPiece(bundleID: "e")), to: .main), "four apps at most")
    }

    func testReplaceAppSwapsOnlyThatAppInEveryVersion() {
        var t = LayoutLibrary.starters().first { $0.starter == LayoutLibrary.rajMode }!
        if t.twoDisplays == nil { t.addSecondDisplay() }
        t.setPieces([LayoutPiece(kind: .app(AppPiece(bundleID: LayoutLibrary.builtInBrowserBundleID)), rect: .full)], for: .second)
        XCTAssertEqual(t.firstAppBundleID, LayoutLibrary.builtInBrowserBundleID)
        t.replaceApp(LayoutLibrary.builtInBrowserBundleID, with: "com.apple.Safari")
        let all = t.oneDisplay + (t.twoDisplays?.second ?? [])
        XCTAssertEqual(all.compactMap { $0.kind.app?.bundleID }, ["com.apple.Safari", "com.apple.Safari"])
        XCTAssertEqual(all.filter { $0.kind.isChat }.count, 1, "other pieces untouched")
    }

    func testChromeOnlyEraLayoutKeyStillMigrates() {
        let d = defaults(["chromeLayout": "rightHalf", "mainAppBundleID": "com.apple.Safari"])
        let lib = LayoutLibrary.loadOrMigrate(from: d, defaultSiteURL: site)
        let previous = lib.templates.first { $0.name == "Your previous workspace" }
        let app = previous?.oneDisplay.first { $0.kind.app != nil }
        XCTAssertEqual(app?.rect.x ?? 0, 0.5, accuracy: 1e-9, "main pane on the right half")
    }

    // MARK: Raj San Mode is editable

    func testRajModeCanBeRenamedAndRearranged() {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let id = lib.templates.first { $0.starter == LayoutLibrary.rajMode }!.id
        lib.rename(id, to: "Mine")
        XCTAssertEqual(lib.template(id: id)?.name, "Mine")

        var t = lib.template(id: id)!
        var moved = t.oneDisplay
        moved[0].rect = UnitRect(x: 0.1, y: 0.1, w: 0.2, h: 0.2)
        t.setPieces(moved, for: .main)
        XCTAssertEqual(t.oneDisplay[0].rect, moved[0].rect)
        t.setPieces(Array(t.oneDisplay.dropFirst()), for: .main)
        XCTAssertEqual(t.oneDisplay.count, moved.count - 1)
        t.removeSecondDisplay()
        XCTAssertNil(t.twoDisplays)
        t.addSecondDisplay()
        XCTAssertNotNil(t.twoDisplays)
        lib.update(t)
        XCTAssertEqual(lib.template(id: id), t)
        XCTAssertEqual(t.starter, LayoutLibrary.rajMode, "edits keep the tag, so a reset can restore it")
    }

    func testDuplicateOfRajModeIsAnEditableCopy() throws {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let raj = lib.templates.first { $0.starter == LayoutLibrary.rajMode }!
        let copyID = try XCTUnwrap(lib.duplicate(raj.id))
        var copy = try XCTUnwrap(lib.template(id: copyID))
        XCTAssertEqual(copy.name, "Raj San Mode copy")
        lib.rename(copyID, to: "Mine")
        XCTAssertEqual(lib.template(id: copyID)?.name, "Mine")
        copy.setPieces(Array(copy.oneDisplay.dropFirst()), for: .main)
        XCTAssertEqual(copy.oneDisplay.count, raj.oneDisplay.count - 1)
        XCTAssertEqual(lib.template(id: raj.id), raj, "the original is untouched")
    }

    func testResetRestoresAnEditedRajMode() throws {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let id = lib.templates.first { $0.starter == LayoutLibrary.rajMode }!.id
        lib.rename(id, to: "Mine")
        lib.resetToDefaults()
        XCTAssertEqual(lib.templates.first { $0.starter == LayoutLibrary.rajMode }?.name, "Raj San Mode")
    }
}

final class LayoutShareSwitchDecodeTests: XCTestCase {
    func testNewPiecesShowByDefault() {
        XCTAssertTrue(LayoutPiece.defaultShowsToEveryone)
        for kind: LayoutPiece.Kind in [.meeting(fillsDisplay: false, startsHidden: false), .chat, .view(.activeSpeaker, startsHidden: false), .view(.selfView, startsHidden: false), .view(.people, startsHidden: false)] {
            XCTAssertTrue(LayoutPiece(kind: kind, rect: .full).showsToEveryone)
        }
    }

    func testSavedChoiceIsKeptOverTheDefault() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":{"type":"chat"},"rect":{"x":0,"y":0,"w":0.5,"h":0.5},"showsToEveryone":false}"#
        XCTAssertFalse(try JSONDecoder().decode(LayoutPiece.self, from: Data(json.utf8)).showsToEveryone)
    }

    func testPieceWithNoSavedChoiceDecodesAsShown() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":{"type":"chat"},"rect":{"x":0,"y":0,"w":0.5,"h":0.5}}"#
        let piece = try JSONDecoder().decode(LayoutPiece.self, from: Data(json.utf8))
        XCTAssertTrue(piece.showsToEveryone)   // no saved choice: the new default
        XCTAssertTrue(piece.offersShareSwitch)
    }

    func testSwitchRoundTripsAndAppsNeverOfferIt() throws {
        var piece = LayoutPiece(kind: .chat, rect: .full)
        piece.showsToEveryone = true
        let back = try JSONDecoder().decode(LayoutPiece.self, from: try JSONEncoder().encode(piece))
        XCTAssertTrue(back.showsToEveryone)
        XCTAssertFalse(LayoutPiece(kind: .app(AppPiece(bundleID: "com.apple.Safari")), rect: .full).offersShareSwitch)
    }
}


final class LayoutShareRuleTests: XCTestCase {
    func testOnlyAPlacedWindowFollowsItsPiece() {
        XCTAssertFalse(LayoutShareRule.startsShown(placedBy: nil))   // no layout, or not placed
        XCTAssertTrue(LayoutShareRule.startsShown(placedBy: LayoutPiece(kind: .chat, rect: .full)))
        XCTAssertFalse(LayoutShareRule.startsShown(placedBy: LayoutPiece(kind: .chat, rect: .full, showsToEveryone: false)))
    }
}

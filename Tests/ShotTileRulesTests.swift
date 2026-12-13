import XCTest

// Spec: studio-recording R20, the Studio panel as a control room (tile order, keys, columns, hover, visibility).
final class ShotTileRulesTests: XCTestCase {
    private typealias R = ShotTileRules
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let cy = PanelPerson(id: 12, name: "Cy")
    private let me = PanelPerson(id: SpeakerDwell.owner, name: "Me")

    private func tiles(others: [PanelPerson]? = nil, sharer: UInt32?? = .none, recent: [UInt32] = [], live: Shot = .myStage,
                       corner: Corner = .bottomRight) -> [ShotTile] {
        let share: R.Share? = sharer.map { R.Share(sharerID: $0) }
        return R.tiles(others: others ?? [ana, ben], owner: me, share: share, recentSpeakers: recent,
                       live: live, corner: corner, widthFraction: 0.25)
    }

    // Spec: studio-recording R20.2
    func testNoShareAndNoSpeakersGivesTheFixedThenThePeople() {
        let t = tiles()
        XCTAssertEqual(t.map(\.label), ["Active speaker", "Everyone", "My stage", "Ana", "Ben"], "R32.2: your own tile is My stage while you do not share")
        XCTAssertEqual(t.map(\.shot), [.activeSpeaker, .everyone, .myStage, .onePerson(10), .onePerson(11)])
    }

    // Spec: studio-recording R20.2
    func testAShareAddsOneShareTilePerPersonSharerFirst() {
        let t = tiles(sharer: .some(11))
        let labels = t.map(\.label)
        XCTAssertEqual(Array(labels.suffix(2)), ["Share + Ana", "Share + Me"])
        XCTAssertEqual(labels.first, "Share + Ben", "R20.8: the sharer's tile leads the grid")
        XCTAssertEqual(t.last?.shot, .shareAndCamera(personID: SpeakerDwell.owner, corner: .bottomRight, widthFraction: 0.25))
    }

    // Spec: studio-recording R20.2
    func testTheOwnerSharingPutsTheOwnersCameraFirst() {
        let t = tiles(sharer: .some(SpeakerDwell.owner))
        XCTAssertEqual(Array(t.map(\.label).suffix(3)), ["Share + Me", "Share + Ana", "Share + Ben"])
    }

    // Spec: studio-recording R20.2
    func testNoShareNoShareTiles() {
        XCTAssertFalse(tiles().contains { if case .shareAndCamera = $0.shot { return true } else { return false } })
    }

    // Spec: studio-recording R20.8
    func testBannerNamesTheSharerAndCutsToTheirShare() {
        let b = R.banner(others: [ana, ben], share: .init(sharerID: 11), live: .myStage, corner: .topLeft, widthFraction: 0.25)
        XCTAssertEqual(b?.text, "Ben is sharing \u{00B7} Cut to it")
        XCTAssertEqual(b?.shot, .shareAndCamera(personID: 11, corner: .topLeft, widthFraction: 0.25))
    }

    // Spec: studio-recording R20.8
    func testBannerStaysUntilTheShareEndsOrTheProgramIsOnIt() {
        let live = Shot.shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.25)
        XCTAssertNil(R.banner(others: [ana], share: .init(sharerID: 10), live: live, corner: .bottomRight, widthFraction: 0.25))
        XCTAssertNil(R.banner(others: [ana], share: nil, live: .everyone, corner: .bottomRight, widthFraction: 0.25))
        XCTAssertNotNil(R.banner(others: [ana], share: .init(sharerID: 10), live: .onePerson(10), corner: .bottomRight, widthFraction: 0.25))
    }

    // Spec: studio-recording R20.8
    func testNoBannerForTheOwnersShareOrAnUnknownSharer() {
        XCTAssertNil(R.banner(others: [ana], share: .init(sharerID: SpeakerDwell.owner), live: .myStage, corner: .bottomRight, widthFraction: 0.25))
        XCTAssertNil(R.banner(others: [ana], share: .init(sharerID: nil), live: .myStage, corner: .bottomRight, widthFraction: 0.25))
        XCTAssertNil(R.banner(others: [ana], share: .init(sharerID: 99), live: .myStage, corner: .bottomRight, widthFraction: 0.25))
    }

    // Spec: studio-recording R20.8
    func testTheBannerKeyIsAPlainS() {
        XCTAssertTrue(R.isCutToShareKey(characters: "s", holdsChordModifier: false))
        XCTAssertTrue(R.isCutToShareKey(characters: "S", holdsChordModifier: false))
        XCTAssertFalse(R.isCutToShareKey(characters: "s", holdsChordModifier: true))
        XCTAssertFalse(R.isCutToShareKey(characters: "a", holdsChordModifier: false))
    }

    // Spec: studio-recording R20.2
    func testSideBySideIsTheTwoMostRecentSpeakersInTheRoom() {
        let t = tiles(others: [ana, ben, cy], recent: [12, 99, 10, 11])
        XCTAssertEqual(t.last?.label, "Cy + Ana", "99 left the meeting")
        XCTAssertEqual(t.last?.shot, .sideBySide(12, 10))
    }

    // Spec: studio-recording R20.2
    func testSideBySideNeedsTwoSpeakersAndCountsTheOwner() {
        XCTAssertFalse(tiles(recent: [10]).contains { $0.label.contains(" + ") })
        XCTAssertEqual(tiles(recent: [SpeakerDwell.owner, 11]).last?.label, "Me + Ben")
        XCTAssertEqual(tiles(recent: [10, 10, 11]).last?.label, "Ana + Ben", "the same speaker twice is one speaker")
    }

    // Spec: studio-recording R20.2
    func testTheOrderIsFixedThenOneThenShareThenSide() {
        let t = tiles(others: [ana, ben, cy], sharer: .some(10), recent: [11, 12])
        XCTAssertEqual(t.map(\.label), ["Share + Ana", "Active speaker", "Everyone", "My stage", "Ana", "Ben", "Cy", "Me",
                                        "Share + Ben", "Share + Cy", "Share + Me", "Ben + Cy"])
    }

    // Spec: studio-recording R20.2, R30.5
    func testKeysAreOneToNineThenNone() {
        let t = tiles(others: [ana, ben, cy], sharer: .some(10), recent: [11, 12])
        // The three standing shots hold keys 1 to 3 wherever the grid puts them (the sharer's tile leads it, R20.8).
        XCTAssertEqual(t.first?.label, "Share + Ana")
        XCTAssertEqual(t.first?.key, 4)
        XCTAssertEqual(t.filter { $0.key != nil }.compactMap(\.key).sorted(), Array(1...9))
        XCTAssertTrue(t.filter { $0.key == nil }.count == t.count - 9)
        XCTAssertEqual(R.tile(forKey: 1, in: t)?.label, "Active speaker")
        XCTAssertEqual(R.tile(forKey: 2, in: t)?.label, "Everyone")
        XCTAssertEqual(R.tile(forKey: 3, in: t)?.label, "My stage")
        XCTAssertEqual(R.tile(forKey: 5, in: t)?.label, "Ana")
        XCTAssertNil(R.tile(forKey: 10, in: t))
        XCTAssertNil(R.tile(forKey: 0, in: t))
    }

    // Spec: studio-recording R30.5: someone sharing or joining mid-take never renumbers the three standing shots.
    func testTheStandingShotsKeepTheirKeysWhoeverJoinsOrShares() {
        for others in [[ana], [ana, ben], [ana, ben, cy]] {
            for sharer in [UInt32??.none, .some(10), .some(SpeakerDwell.owner)] {
                let t = tiles(others: others, sharer: sharer)
                XCTAssertEqual(R.tile(forKey: 1, in: t)?.shot, .activeSpeaker)
                XCTAssertEqual(R.tile(forKey: 2, in: t)?.shot, .everyone)
                XCTAssertEqual(R.tile(forKey: 3, in: t)?.shot, .myStage)
            }
        }
    }

    // Spec: studio-recording R30.5
    func testSideBySideIsTheSameShotInEitherOrder() {
        XCTAssertTrue(R.sameShot(.sideBySide(10, 11), .sideBySide(11, 10)))
        XCTAssertTrue(R.sameShot(.sideBySide(10, 11), .sideBySide(10, 11)))
        XCTAssertFalse(R.sameShot(.sideBySide(10, 11), .sideBySide(10, 12)))
        // The tile for A + B is live when the program is on B + A.
        XCTAssertTrue(tiles(recent: [10, 11], live: .sideBySide(11, 10)).last!.isLive)
    }

    // Spec: studio-recording R30 (lower list): alone there are no four identical tiles.
    func testAloneShowsOnlyShotsThatDiffer() {
        let noShare = tiles(others: [])
        XCTAssertEqual(noShare.map(\.label), ["My stage"], "alone and not sharing, My stage is already your camera")
        let sharing = tiles(others: [], sharer: .some(SpeakerDwell.owner))
        XCTAssertEqual(sharing.map(\.label), ["My stage", "Me", "Share + Me"])
        XCTAssertEqual(sharing.first?.key, 3, "My stage keeps its key when others join later")
        XCTAssertEqual(Set(sharing.map(\.id)).count, sharing.count)
    }

    // Spec: studio-recording R20.2
    func testTileIdsAreUnique() {
        let t = tiles(others: [ana, ben, cy], sharer: .some(10), recent: [11, 12])
        XCTAssertEqual(Set(t.map(\.id)).count, t.count)
    }

    // Spec: studio-recording R20.3
    func testExactlyTheLiveShotIsMarkedLive() {
        for live in [Shot.activeSpeaker, .everyone, .myStage, .onePerson(11)] {
            let t = tiles(live: live)
            XCTAssertEqual(t.filter(\.isLive).map(\.shot), [live])
        }
        XCTAssertTrue(tiles(recent: [10, 11], live: .sideBySide(10, 11)).last!.isLive)
    }

    // Spec: studio-recording R20.3
    func testAShareTileStaysLiveWhateverItsCorner() {
        let live = Shot.shareAndCamera(personID: 11, corner: .topLeft, widthFraction: 0.4)
        let t = tiles(sharer: .some(10), live: live, corner: .bottomRight)
        XCTAssertEqual(t.filter(\.isLive).map(\.label), ["Share + Ben"])
    }

    // Spec: studio-recording R20.3
    func testTheCornerOfAShareTileIsTheLastCorner() {
        let t = tiles(sharer: .some(10), corner: .topRight)
        guard case .shareAndCamera(_, let corner, _) = t.last!.shot else { return XCTFail() }
        XCTAssertEqual(corner, .topRight)
        XCTAssertTrue(t.last!.hasCorner)
        XCTAssertFalse(t[1].hasCorner)
    }

    // Spec: studio-recording R20.7
    func testColumnsFollowTheWidth() {
        XCTAssertEqual(R.columns(width: 288), 2, "the side panel")
        XCTAssertEqual(R.columns(width: 408), 3, "the floating panel")
        XCTAssertEqual(R.columns(width: 600), 4)
        XCTAssertEqual(R.columns(width: 0), 2)
        var last = 0
        for w in stride(from: 100.0, through: 900.0, by: 10.0) {
            let c = R.columns(width: CGFloat(w))
            XCTAssertTrue((2...4).contains(c)); XCTAssertGreaterThanOrEqual(c, last); last = c
        }
    }

    // Spec: studio-recording R20.4
    func testHoverWaitsHalfASecond() {
        XCTAssertEqual(R.hoverDelay, 0.5)
        XCTAssertFalse(R.hoverShows(after: 0.49))
        XCTAssertTrue(R.hoverShows(after: 0.5))
    }

    // Spec: studio-recording R20.5
    func testVisibleRowsAtTheTop() {
        // Rows start at 0, 88, 176; the viewport ends at 170: rows 0 and 1.
        XCTAssertEqual(R.visible(count: 10, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: 0, viewportHeight: 170), 0..<4)
    }

    // Spec: studio-recording R20.5
    func testVisibleRowsAfterScrolling() {
        // Offset 100: row 0 ends at 80 (gone), row 1 [88,168], row 2 [176,256], viewport to 270 reaches row 3 at 264.
        XCTAssertEqual(R.visible(count: 10, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: 100, viewportHeight: 170), 2..<8)
    }

    // Spec: studio-recording R20.5
    func testVisibleStopsAtTheLastTileAndHandlesNothing() {
        XCTAssertEqual(R.visible(count: 5, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: 0, viewportHeight: 1000), 0..<5)
        XCTAssertTrue(R.visible(count: 0, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: 0, viewportHeight: 100).isEmpty)
        XCTAssertTrue(R.visible(count: 5, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: 0, viewportHeight: 0).isEmpty)
        XCTAssertTrue(R.visible(count: 4, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: 5000, viewportHeight: 100).isEmpty)
    }

    // Spec: studio-recording R20.5
    func testNegativeScrollOffsetCountsAsTop() {
        XCTAssertEqual(R.visible(count: 10, columns: 2, rowHeight: 80, spacing: 8, scrollOffset: -30, viewportHeight: 170), 0..<4)
    }

    // Spec: studio-recording R20.5
    func testPreviewSizeAndRateAreCapped() {
        XCTAssertLessThanOrEqual(R.previewSize.width, 320)
        XCTAssertLessThanOrEqual(R.previewSize.height, 180)
        XCTAssertLessThanOrEqual(R.previewFramesPerSecond, 5)
        XCTAssertEqual(R.previewSize.width / R.previewSize.height, 16.0 / 9.0, accuracy: 0.001)
    }

    // MARK: R32.2 only shots that look different right now

    private func labels(_ t: [ShotTile]) -> [String] { t.map(\.label) }

    // Spec: studio-recording R32.2
    func testNotSharingHidesYourOwnPersonTileBecauseMyStageIsThatPicture() {
        let t = tiles()
        XCTAssertEqual(labels(t), ["Active speaker", "Everyone", "My stage", "Ana", "Ben"])
        XCTAssertFalse(t.contains { $0.shot == .onePerson(SpeakerDwell.owner) })
    }

    // Spec: studio-recording R32.2
    func testAloneNotSharingIsJustMyStage() {
        XCTAssertEqual(labels(tiles(others: [])), ["My stage"])
    }

    // Spec: studio-recording R32.2
    func testYourPersonTileComesBackWhileYouShare() {
        // My stage stays one tile; with a share going, your camera alone is a different picture.
        let t = tiles(sharer: .some(SpeakerDwell.owner))
        XCTAssertTrue(t.contains { $0.shot == .onePerson(SpeakerDwell.owner) })
    }

    // Spec: studio-recording R32.2
    func testSideBySideOfTheOnlyTwoPeopleIsEveryoneSoItIsHidden() {
        // Ana and you are the whole meeting: Everyone is that grid.
        let both = tiles(others: [ana], recent: [10, SpeakerDwell.owner])
        XCTAssertFalse(both.contains { if case .sideBySide = $0.shot { return true } else { return false } })
        XCTAssertTrue(both.contains { $0.shot == .everyone })
        // With a third person the pair is a different picture.
        let three = tiles(others: [ana, ben], recent: [10, 11])
        XCTAssertTrue(three.contains { if case .sideBySide = $0.shot { return true } else { return false } })
    }

    // Spec: studio-recording R32.2
    func testShareWithACameraOffPersonIsTheShareAloneNamedByTheShare() {
        let off = PanelPerson(id: 10, name: "Ana", cameraOn: false)
        let off2 = PanelPerson(id: 11, name: "Ben", cameraOn: false)
        let t = tiles(others: [off, off2], sharer: .some(10))
        let shares = t.filter { if case .shareAndCamera = $0.shot { return true } else { return false } }
        XCTAssertEqual(shares.map(\.label), ["Ana's screen", "Share + Me"], "one share-alone tile, then the one with a camera")
        XCTAssertEqual(t.first?.label, "Ana's screen", "R20.8: the sharer's tile still leads")
    }

    // Spec: studio-recording R32.2
    func testOwnShareAloneIsLabelledYourScreen() {
        let off = PanelPerson(id: SpeakerDwell.owner, name: "Me", cameraOn: false)
        let t = R.tiles(others: [ana], owner: off, share: R.Share(sharerID: SpeakerDwell.owner), recentSpeakers: [],
                        live: .myStage, corner: .bottomRight, widthFraction: 0.25)
        XCTAssertTrue(labels(t).contains("Your screen"))
        XCTAssertFalse(labels(t).contains("Share + Me"))
    }

    // Spec: studio-recording R32.2
    func testTheKeptTwinIsLiveWhenTheProgramIsOnAHiddenShot() {
        // The program is on your person tile (hidden) with no share: My stage is the same picture.
        let t = tiles(live: .onePerson(SpeakerDwell.owner))
        XCTAssertEqual(t.filter(\.isLive).map(\.label), ["My stage"])
        // The program is on Side by side of two people who are the whole meeting: Everyone is live.
        let u = tiles(others: [ana], recent: [10, SpeakerDwell.owner], live: .sideBySide(10, SpeakerDwell.owner))
        XCTAssertEqual(u.filter(\.isLive).map(\.label), ["Everyone"])
        // Share + Ben (camera off) live: the share-alone tile is live.
        let off = PanelPerson(id: 11, name: "Ben", cameraOn: false)
        let v = tiles(others: [ana, off], sharer: .some(11),
                      live: .shareAndCamera(personID: 11, corner: .topLeft, widthFraction: 0.25))
        XCTAssertEqual(v.filter(\.isLive).count, 1)
    }

    // Spec: studio-recording R32.2
    func testPinnedKeysHoldWhenTilesAreHiddenAndComeAndGo() {
        let off = PanelPerson(id: 10, name: "Ana", cameraOn: false)
        for others in [[], [off], [off, ben]] {
            for sharer in [UInt32??.none, .some(10), .some(SpeakerDwell.owner)] {
                let t = tiles(others: others, sharer: sharer)
                if others.isEmpty {
                    XCTAssertEqual(R.tile(forKey: 3, in: t)?.shot, .myStage)
                    continue
                }
                XCTAssertEqual(R.tile(forKey: 1, in: t)?.shot, .activeSpeaker)
                XCTAssertEqual(R.tile(forKey: 2, in: t)?.shot, .everyone)
                XCTAssertEqual(R.tile(forKey: 3, in: t)?.shot, .myStage)
                XCTAssertEqual(Set(t.map(\.id)).count, t.count)
            }
        }
    }

    // MARK: R32.3 the corner camera is visible in a Share + X tile

    // Spec: studio-recording R32.3
    func testTheCornerCameraSitsFullyInsideTheTileWithRoomForTheRoundedCorner() {
        let tile = CGSize(width: 140, height: 79)
        for corner in Corner.allCases {
            let r = R.cornerCamera(in: tile, corner: corner, widthFraction: 0.25)
            XCTAssertGreaterThanOrEqual(r.minX, 3, "clear of the tile's 8 pt rounded corner")
            XCTAssertGreaterThanOrEqual(r.minY, 3)
            XCTAssertLessThanOrEqual(r.maxX, tile.width - 3)
            XCTAssertLessThanOrEqual(r.maxY, tile.height - 3)
            XCTAssertEqual(r.width / r.height, 16.0 / 9.0, accuracy: 0.01)
        }
    }

    // Spec: studio-recording R32.3: the tile draws the program's rectangle, scaled.
    func testTheCornerCameraIsTheProgramsRectangleScaled() {
        let program = DirectorRules.cornerCameraRect(corner: .topRight, widthFraction: 0.3)
        let r = R.cornerCamera(in: CGSize(width: 192, height: 108), corner: .topRight, widthFraction: 0.3)
        XCTAssertEqual(r.minX, program.minX * 0.1, accuracy: 0.001)
        XCTAssertEqual(r.minY, program.minY * 0.1, accuracy: 0.001)
        XCTAssertEqual(r.width, program.width * 0.1, accuracy: 0.001)
    }

    // Spec: studio-recording R32.3
    func testTheNameLabelSitsOnTheSideAwayFromTheCornerCamera() {
        XCTAssertEqual(R.labelOnLeading(corner: .bottomRight), true)
        XCTAssertEqual(R.labelOnLeading(corner: .topRight), true)
        XCTAssertEqual(R.labelOnLeading(corner: .bottomLeft), false)
        XCTAssertEqual(R.labelOnLeading(corner: .topLeft), false)
        XCTAssertEqual(R.labelOnLeading(corner: nil), true, "no corner camera: the usual place")
    }

    // Spec: studio-recording R32.3
    func testTheLabelNeverReachesUnderTheCornerCamera() {
        let w = R.labelMaxWidth(tileWidth: 140, widthFraction: 0.25)
        let camera = R.cornerCamera(in: CGSize(width: 140, height: 79), corner: .bottomRight, widthFraction: 0.25)
        XCTAssertLessThanOrEqual(4 + w, camera.minX)
        XCTAssertEqual(R.labelMaxWidth(tileWidth: 140, widthFraction: nil), 132)
    }

    // Spec: studio-recording R32.4
    func testTheCameraNameChipHasRoomBeyondTheSmallCameraAndStaysInTheTile() {
        let tile = CGSize(width: 140, height: 79)
        for corner in [Corner.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let camera = R.cornerCamera(in: tile, corner: corner, widthFraction: 0.25)
            let chip = R.cameraChip(camera: camera, tile: tile)
            XCTAssertGreaterThan(chip.maxWidth, camera.width - 4, "a short name must fit whole: \(corner)")
            let left = chip.trailing ? camera.maxX - 2 - chip.maxWidth : camera.minX + 2
            XCTAssertGreaterThanOrEqual(left, 0)
            XCTAssertLessThanOrEqual(left + chip.maxWidth, tile.width)
            XCTAssertEqual(chip.trailing, corner == .topRight || corner == .bottomRight)
        }
    }

    // Spec: studio-recording R32.3
    func testAShareTileKnowsWhoseFaceIsInTheCorner() {
        let t = tiles(sharer: .some(10))
        XCTAssertEqual(t.first { $0.id == "share-10" }?.cameraName, "Ana")
        XCTAssertEqual(t.first { $0.id == "share-11" }?.cameraName, "Ben")
        XCTAssertNil(t.first { $0.id == "everyone" }?.cameraName)
        let off = PanelPerson(id: 10, name: "Ana", cameraOn: false)
        XCTAssertNil(tiles(others: [off, ben], sharer: .some(10)).first { $0.id == "share-10" }?.cameraName,
                     "camera off: it is the share alone")
    }
}

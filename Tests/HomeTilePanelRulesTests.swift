import XCTest

final class HomeTilePanelRulesTests: XCTestCase {
    func testKeyMovementClampsAtEnds() {
        XCTAssertEqual(HomeTileKeyRules.moved(from: 0, by: -1, count: 5), 0)
        XCTAssertEqual(HomeTileKeyRules.moved(from: 4, by: 1, count: 5), 4)
        XCTAssertEqual(HomeTileKeyRules.moved(from: 2, by: 1, count: 5), 3)
        XCTAssertEqual(HomeTileKeyRules.moved(from: 0, by: 1, count: 0), 0)
        XCTAssertEqual(HomeTileKeyRules.startIndex(selected: 3, count: 5), 3)
        XCTAssertEqual(HomeTileKeyRules.startIndex(selected: nil, count: 5), 0)
        XCTAssertEqual(HomeTileKeyRules.startIndex(selected: 9, count: 5), 4)
    }

    func testSwitchingSectionNeedsTwoChosenAndSwitchOn() {
        XCTAssertEqual(CameraPanelRules.sections(switchOn: true, chosenCount: 2), [.cameras, .switching])
        XCTAssertEqual(CameraPanelRules.sections(switchOn: true, chosenCount: 1), [.cameras])
        XCTAssertEqual(CameraPanelRules.sections(switchOn: false, chosenCount: 3), [.cameras])
        XCTAssertTrue(CameraPanelRules.showsPickAnotherHint(switchOn: true, chosenCount: 1))
        XCTAssertFalse(CameraPanelRules.showsPickAnotherHint(switchOn: true, chosenCount: 2))
        XCTAssertFalse(CameraPanelRules.showsPickAnotherHint(switchOn: false, chosenCount: 0))
    }

    func testSwitchToggleNeedsTwoCameras() {
        XCTAssertFalse(CameraPanelRules.showsSwitchToggle(availableCount: 1))
        XCTAssertTrue(CameraPanelRules.showsSwitchToggle(availableCount: 2))
    }

    func testTapPicksOneWhenSwitchOff() {
        XCTAssertEqual(CameraPanelRules.tapped(uid: "b", switchOn: false, order: ["a", "b"]), ["b", "a"])
        XCTAssertEqual(CameraPanelRules.tapped(uid: "c", switchOn: false, order: []), ["c"])
    }

    func testTapTogglesWhenSwitchOn() {
        XCTAssertEqual(CameraPanelRules.tapped(uid: "b", switchOn: true, order: ["a"]), ["a", "b"])
        XCTAssertEqual(CameraPanelRules.tapped(uid: "a", switchOn: true, order: ["a", "b"]), ["b"])
    }

    func testSelectionAndPosition() {
        XCTAssertTrue(CameraPanelRules.isSelected(uid: "a", switchOn: false, order: ["a", "b"], single: "a", noCamera: false))
        XCTAssertFalse(CameraPanelRules.isSelected(uid: "a", switchOn: false, order: ["a"], single: "a", noCamera: true))
        XCTAssertTrue(CameraPanelRules.isSelected(uid: "b", switchOn: true, order: ["a", "b"], single: "a", noCamera: false))
        XCTAssertEqual(CameraPanelRules.position(of: "b", switchOn: true, order: ["a", "b"]), 2)
        XCTAssertNil(CameraPanelRules.position(of: "b", switchOn: false, order: ["a", "b"]))
    }

    func testSwitchingOnKeepsCurrentCamera() {
        XCTAssertEqual(CameraPanelRules.orderWhenSwitchingOn(order: ["b"], single: "a"), ["a", "b"])
        XCTAssertEqual(CameraPanelRules.orderWhenSwitchingOn(order: ["a", "b"], single: "a"), ["a", "b"])
        XCTAssertEqual(CameraPanelRules.orderWhenSwitchingOn(order: [], single: nil), [])
    }

    func testChosenIgnoresUnplugged() {
        XCTAssertEqual(CameraPanelRules.chosen(order: ["a", "x", "b"], available: ["b", "a"]), ["a", "b"])
    }

    func testHeaderValue() {
        XCTAssertEqual(CameraPanelRules.headerValue(noCamera: true, switchOn: false, chosenCount: 0, singleName: "Cam"), "Off")
        XCTAssertEqual(CameraPanelRules.headerValue(noCamera: false, switchOn: true, chosenCount: 2, singleName: "Cam"), "2 cameras, switching")
        XCTAssertEqual(CameraPanelRules.headerValue(noCamera: false, switchOn: false, chosenCount: 1, singleName: "Cam"), "Cam")
        XCTAssertEqual(CameraPanelRules.headerValue(noCamera: false, switchOn: false, chosenCount: 0, singleName: nil), "No camera found")
    }

    func testSymbols() {
        XCTAssertEqual(CameraPanelRules.symbol(name: "X", isBuiltIn: true), "laptopcomputer")
        XCTAssertEqual(CameraPanelRules.symbol(name: "Sibhi's iPhone Camera", isBuiltIn: false), "iphone")
        XCTAssertEqual(CameraPanelRules.symbol(name: "Logitech", isBuiltIn: false), "web.camera")
    }

    func testMicSavedMissingStaysListed() {
        XCTAssertTrue(MicPanelRules.showsSavedMissing(selection: "x", available: ["a"]))
        XCTAssertFalse(MicPanelRules.showsSavedMissing(selection: "a", available: ["a"]))
        XCTAssertFalse(MicPanelRules.showsSavedMissing(selection: "", available: []))
        XCTAssertEqual(MicPanelRules.headerValue(name: "Yeti", savedMissing: false), "Yeti")
        XCTAssertEqual(MicPanelRules.headerValue(name: "Yeti", savedMissing: true), "Saved microphone (not connected)")
    }

    func testMicSystemAudioHintNeedsShare() {
        XCTAssertTrue(MicPanelRules.showsNeedsShareHint(recordSystemAudio: true, shareIsNothing: true))
        XCTAssertFalse(MicPanelRules.showsNeedsShareHint(recordSystemAudio: true, shareIsNothing: false))
        XCTAssertFalse(MicPanelRules.showsNeedsShareHint(recordSystemAudio: false, shareIsNothing: true))
    }

    // R11: the Webcam tab is gone from the toolbar, the shortcuts and the More panel.
    func testMoreTabsAreTheSettingsTabsAndOnlyCuesIsBeta() {
        XCTAssertEqual(MorePanelRules.tabs.map(\.id),
                       ["account", "layout", "devices", "studio", "shortcuts", "connections", "cues", "transfer"])
        XCTAssertEqual(MorePanelRules.tabs.map(\.id), SettingsTabs.order(includingAccount: true))
        XCTAssertEqual(MorePanelRules.tabs.filter(\.beta).map(\.id), ["cues"])
        XCTAssertEqual(Set(MorePanelRules.tabs.map(\.id)).count, MorePanelRules.tabs.count)
    }

    func testMoreTabsLeaveOutAccountWhenTheBuildHasNone() {
        let release = MorePanelRules.tabs(includingAccount: false).map(\.id)
        XCTAssertEqual(release, ["layout", "devices", "studio", "shortcuts", "connections", "cues", "transfer"])
        XCTAssertEqual(release, SettingsTabs.order(includingAccount: false))
        XCTAssertEqual(MorePanelRules.tabs(includingAccount: true).map(\.id).first, "account")
    }
}

final class SettingsTabsTests: XCTestCase {
    func testDevicesIsATabAndTheOldHomesAreNotDuplicated() {
        let tabs = SettingsTabs.order(includingAccount: true)
        XCTAssertTrue(tabs.contains("devices"))
        XCTAssertFalse(tabs.contains("general"))
        XCTAssertEqual(Set(tabs).count, tabs.count)
    }

    // R11, layouts-builder R50: every old deep link to Webcam, and the share's More link, land on Devices (the camera lives
    // there); Workspaces have no camera and no share.
    func testEveryDeepLinkToWebcamAndShareGoesToDevices() {
        for id in ["webcam", SettingsTabs.cameraLookID, SettingsTabs.shareID] {
            XCTAssertEqual(SettingsTabs.destination(for: id), "devices", id)
        }
    }

    // Every literal tab id at a deep-link call site (`openSettingsTab("x")`, `openSettings(tab: "x")`,
    // `.showSettingsTab, object: "x"`) opens a tab that exists. Reads the App sources, so a removed tab breaks here.
    func testEveryLiteralDeepLinkIdOpensAnExistingTab() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        let re = try NSRegularExpression(pattern: #"(?:openSettingsTab\(|openSettings\(tab: |showSettingsTab, object: )"([a-zA-Z]+)""#)
        let tabs = SettingsTabs.order(includingAccount: true)
        var found = Set<String>()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let id = String(text[Range(m.range(at: 1), in: text)!])
                found.insert(id)
                XCTAssertTrue(tabs.contains(SettingsTabs.destination(for: id)), "\(url.lastPathComponent): \"\(id)\" is not a Settings tab")
            }
        }
        XCTAssertTrue(found.isSuperset(of: ["devices", "studio", "layout", "zoom"]), "the scan found \(found)")
    }

    // Zoom, YouTube and WorkDrive are connectors: their old tab ids open the Connections tab (docs/specs/connections-ux.md).
    func testTheOldZoomAndYouTubeIdsOpenConnections() {
        for id in ["zoom", "youtube", "workdrive", "connections"] {
            XCTAssertEqual(SettingsTabs.destination(for: id), "connections", id)
        }
        let tabs = SettingsTabs.order(includingAccount: true)
        XCTAssertFalse(tabs.contains("zoom"))
        XCTAssertFalse(tabs.contains("youtube"))
    }

    // R11: other ids go where they said.
    func testOtherDeepLinksAreUntouched() {
        XCTAssertEqual(SettingsTabs.destination(for: "devices"), "devices")
        XCTAssertEqual(SettingsTabs.destination(for: "layout"), "layout")
    }

    func testEveryTabUpToTenHasAShortcutAndNoneTraps() {
        let n = SettingsTabs.order(includingAccount: true).count
        XCTAssertLessThanOrEqual(n, 10)
        for i in 0..<n { XCTAssertNotNil(SettingsTabs.shortcutKey(at: i), "tab \(i)") }
        XCTAssertEqual(SettingsTabs.shortcutKey(at: 0), "1")
        XCTAssertEqual(SettingsTabs.shortcutKey(at: 9), "0")
        XCTAssertNil(SettingsTabs.shortcutKey(at: 10))
    }
}

final class ScreenLayoutPanelRulesTests: XCTestCase {
    func testScreenTilesMapKinds() {
        XCTAssertEqual(ScreenPanelRules.tile(for: .app), .screen)
        XCTAssertEqual(ScreenPanelRules.tile(for: .display), .screen)
        // Spec: studio-recording R18.1: no Just me tile; share off is a switch (ShareOffTests).
        XCTAssertNil(ScreenPanelRules.tile(for: .nothing))
    }

    func testScreenSections() {
        func s(_ k: SetupSummary.ShareKind, d: Int = 1, b: Bool = false, g: Bool = false, p: Bool = false) -> [ScreenPanelRules.Section] {
            ScreenPanelRules.sections(kind: k, displayCount: d, browsingWindows: b, gone: g, permissionMissing: p)
        }
        XCTAssertEqual(s(.display), [.share])
        XCTAssertEqual(s(.display, d: 2), [.share, .displays])
        XCTAssertEqual(s(.window), [.share, .windows, .follow])
        XCTAssertEqual(s(.window, d: 3, g: true), [.share, .gone, .windows, .follow])
        XCTAssertEqual(s(.display, b: true), [.share, .windows])
        XCTAssertEqual(s(.whiteboard, d: 2, p: true), [.share])
        XCTAssertEqual(s(.display, p: true), [.share, .permission])
    }

    func testWindowGrouping() {
        let g = ScreenPanelRules.grouped(bundleIDs: ["a", "b", "a", "c", "b"])
        XCTAssertEqual(g.order, [0, 2, 1, 4, 3])
        XCTAssertEqual(g.firstOfApp, [true, false, true, false, true])
    }

    func testLayoutSections() {
        XCTAssertNil(LayoutPanelRules.twoDisplayNote(hasTwoDisplays: false, secondConnected: true))
        XCTAssertEqual(LayoutPanelRules.twoDisplayNote(hasTwoDisplays: true, secondConnected: false), "Uses your second display when connected")
        XCTAssertEqual(LayoutPanelRules.twoDisplayNote(hasTwoDisplays: true, secondConnected: true), "Using two displays")
    }

    // The Home Layout tile's badge says what the layout does, not that a version exists.
    func testTheSecondDisplayBadgeNeedsPiecesOnTheSecond() {
        var t = LayoutTemplate(name: "x", oneDisplay: [])
        XCTAssertFalse(t.usesSecondDisplay)
        t.addSecondDisplay()
        XCTAssertFalse(t.usesSecondDisplay, "an empty second arrangement does nothing")
        t.setPieces([LayoutPiece(kind: .roomScreen, rect: .full)], for: .second)
        XCTAssertTrue(t.usesSecondDisplay)
        XCTAssertEqual(LayoutPanelRules.twoDisplayBadgeHelp, "Uses your second display when connected")
    }

    func testCameraTileStates() {
        XCTAssertEqual(CameraTileRules.state(cameraIsOff: false, deviceCount: 1), .on)
        XCTAssertEqual(CameraTileRules.state(cameraIsOff: true, deviceCount: 2), .offBySetting)
        XCTAssertEqual(CameraTileRules.state(cameraIsOff: true, deviceCount: 0), .noDevice)
        XCTAssertEqual(CameraTileRules.state(cameraIsOff: false, deviceCount: 0), .noDevice)
        XCTAssertTrue(CameraTileRules.isEnabled(.on))
        XCTAssertTrue(CameraTileRules.isEnabled(.offBySetting))
        XCTAssertFalse(CameraTileRules.isEnabled(.noDevice))
        XCTAssertEqual(CameraTileRules.value(.offBySetting, onValue: "Circle"), "Camera off")
        XCTAssertEqual(CameraTileRules.value(.noDevice, onValue: "Circle"), "No camera")
        XCTAssertEqual(CameraTileRules.value(.on, onValue: "Circle"), "Circle")
        XCTAssertEqual(CameraTileRules.symbol(.offBySetting, onSymbol: "circle"), "video.slash")
        XCTAssertEqual(CameraTileRules.symbol(.on, onSymbol: "circle"), "circle")
        XCTAssertTrue(CameraTileRules.tapTurnsCameraOn(.offBySetting))
        XCTAssertFalse(CameraTileRules.tapTurnsCameraOn(.on))
        XCTAssertFalse(CameraTileRules.tapTurnsCameraOn(.noDevice))
        XCTAssertEqual(CameraTileRules.offRowTitle(cameraIsOff: false), "Turn camera off")
        XCTAssertEqual(CameraTileRules.offRowTitle(cameraIsOff: true), "Camera off")
    }
}

// Owner UI bug 2026-11-25: the Camera pop-out's four 76pt tiles ran past the panel's inner width, so its
// content sat about 8pt from the glass edge. A row of choice tiles must fit inside the shared padding.
final class HomeTileMetricsTests: XCTestCase {
    func testAFourTileRowFitsInsideThePanelPadding() {
        XCTAssertFalse(HomeTileMetrics.rowFits(tileWidth: 76, count: 4), "the old Camera row was too wide")
        let fitted = HomeTileMetrics.tileWidth(count: 4)
        XCTAssertGreaterThanOrEqual(fitted, 70)
        XCTAssertTrue(HomeTileMetrics.rowFits(tileWidth: fitted, count: 4))
    }

    func testTwoTilesFillTheRecordRow() {
        XCTAssertTrue(HomeTileMetrics.rowFits(tileWidth: HomeTileMetrics.tileWidth(count: 2), count: 2))
        XCTAssertTrue(HomeTileMetrics.rowFits(tileWidth: 147, count: 2))
    }

}

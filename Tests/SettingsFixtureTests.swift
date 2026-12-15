import XCTest

/// R7 of docs/specs/saved-settings.md: what today's builds wrote still loads, and the settings file keeps its shape.
/// The fixtures are in Tests/Fixtures/settings/: a UserDefaults plist as an installed Mac holds it, a settings file as
/// the export writes it, an older file with retired and unknown fields, and the catalog before it was derived.
final class SettingsFixtureTests: XCTestCase {

    private var dir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/settings")
    }

    private func store() -> UserDefaults {
        let name = "SettingsFixtureTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func fixtureDefaults() throws -> (UserDefaults, [String: Any]) {
        let data = try Data(contentsOf: dir.appendingPathComponent("user-defaults-v1.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let d = store()
        for (k, v) in plist { d.set(v, forKey: k) }
        return (d, plist)
    }

    private func jsonObject(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    // R7.1
    func testEveryKeyInTheFixtureIsADeclaredSetting() throws {
        let (_, plist) = try fixtureDefaults()
        let declared = Set(SavedSettings.all.map(\.key))
        XCTAssertEqual(Set(plist.keys).subtracting(declared), [], "The fixture holds keys no saved setting declares")
    }

    // R7.1
    func testTodaysStoreLoadsToTheStoredValues() throws {
        let (d, plist) = try fixtureDefaults()
        XCTAssertEqual(SavedSettings.meetingMode.load(from: d), .record)
        XCTAssertEqual(SavedSettings.meetingPresets.load(from: d).first?.number, "1234567890")
        XCTAssertEqual(SavedSettings.sdkClientID.load(from: d), "sdk-id")
        XCTAssertEqual(SavedSettings.recordingCountdownSeconds.load(from: d), 10)
        XCTAssertEqual(SavedSettings.startingShot.load(from: d), .everyone)
        XCTAssertEqual(SavedSettings.recordingCameraShape.load(from: d), .circle)
        XCTAssertEqual(SavedSettings.shareDelivery.load(from: d), .inMyVideo)
        XCTAssertEqual(SavedSettings.youtubeChannel.load(from: d), YouTubeChannel(name: "Maths", avatarURL: "https://example.com/a.png"))
        XCTAssertEqual(SavedSettings.shotDesigns.load(from: d).first?.id, "custom-a")
        XCTAssertEqual(SavedSettings.meetingViewsEnabled.load(from: d), false)
        XCTAssertEqual(SavedSettings.youtubeMadeForKids.load(from: d), false)
        // Reading never writes.
        for (k, v) in plist { XCTAssertTrue((d.object(forKey: k) as AnyObject).isEqual(v), "\(k) changed by loading") }
    }

    // R7.1: saving what was loaded writes the same stored value (same type) back.
    func testSavingWhatWasLoadedChangesNothing() throws {
        let (d, plist) = try fixtureDefaults()
        for info in SavedSettings.all where plist[info.key] != nil { info.resave(d) }
        for (k, v) in plist {
            let now = try XCTUnwrap(d.object(forKey: k))
            if let was = v as? Data, let nowData = now as? Data {   // JSON: the same document, whatever the key order
                let a = try JSONSerialization.jsonObject(with: was), b = try JSONSerialization.jsonObject(with: nowData)
                XCTAssertTrue((a as AnyObject).isEqual(b), "\(k) is stored as a different document after a save")
            } else {
                XCTAssertTrue((now as AnyObject).isEqual(v), "\(k) is stored differently after a save")
            }
        }
    }

    // R7.2: what the export writes decodes and encodes to the same file.
    func testTheCurrentSettingsFileKeepsItsShape() throws {
        let data = try Data(contentsOf: dir.appendingPathComponent("settings-file-current.json"))
        let file = try JSONDecoder().decode(SettingsTransfer.self, from: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        XCTAssertEqual(try jsonObject(encoder.encode(file)), try jsonObject(data))
    }

    // R7.3: an older file with retired and unknown fields still imports what it can.
    func testAnOldFileStillDecodes() throws {
        let data = try Data(contentsOf: dir.appendingPathComponent("settings-file-old.json"))
        let file = try JSONDecoder().decode(SettingsTransfer.self, from: data)
        XCTAssertEqual(file.className, "Period 3")
        XCTAssertEqual(file.speakerTileShortcutEnabled, false)
        XCTAssertEqual(file.cameraShownOnMyScreen, false)
        XCTAssertEqual(file.visibleToRecorders, true)
        XCTAssertEqual(file.browserClosesOnStop, true)
    }

    // Spec: studio-recording R22 (removed 2026-12-15): chat moderation is gone; its three saved keys are ignored, in an old
    // store and in an old settings file (which still decodes).
    func testTheRetiredModerationKeysAreIgnored() throws {
        let (d, _) = try fixtureDefaults()
        let keys = ["overlayApproveFirst", "overlayFilterOn", "overlayFilterWords"]
        for key in keys {
            d.set(false, forKey: key)
            XCTAssertFalse(SavedSettings.all.contains { $0.key == key }, key)
            XCTAssertFalse(SettingsCatalog.entries.contains { $0.key == key }, key)
        }
        let old = try Data(contentsOf: dir.appendingPathComponent("settings-file-old.json"))
        XCTAssertTrue(String(decoding: old, as: UTF8.self).contains("overlayApproveFirst"), "the old file really carries them")
        XCTAssertNoThrow(try JSONDecoder().decode(SettingsTransfer.self, from: old))
        XCTAssertEqual(OverlayRules.admit(content: "any words", isPrivate: false), "any words", "no word filter")
    }

    // Spec: studio-recording R118: Follow me is gone; its old saved key (still in an old store or file) is ignored.
    func testTheRetiredFollowMeKeyIsIgnored() throws {
        let (d, _) = try fixtureDefaults()
        d.set("cam-2", forKey: "followMeCameras")
        XCTAssertFalse(SavedSettings.all.contains { $0.key == "followMeCameras" })
        XCTAssertEqual(SavedSettings.meetingMode.load(from: d), .record)
        XCTAssertFalse(SettingsCatalog.entries.contains { $0.key == "followMeCameras" })
    }

    // R7.2: the file's fields that the bridge owns apply into a store and read back the same.
    func testTheBridgeAppliesAndReadsTheFile() throws {
        let data = try Data(contentsOf: dir.appendingPathComponent("settings-file-current.json"))
        let file = try JSONDecoder().decode(SettingsTransfer.self, from: data)
        let d = store()
        let bridge = SettingsDefaultsBridge(defaults: d)
        bridge.apply(file)
        var back = SettingsTransfer()
        bridge.read(into: &back)
        XCTAssertEqual(back.copyInviteOnStart, false)
        XCTAssertEqual(back.sessionNotesEnabled, true)
        XCTAssertEqual(back.meetingViewsEnabled, false)
        XCTAssertEqual(back.meetingWindowView, file.meetingWindowView)
        XCTAssertEqual(back.meetingWindowShareSplit, file.meetingWindowShareSplit)
    }

    // R7.4: the catalog, as it was written by hand, is what is derived now.
    func testTheCatalogEqualsTheGolden() throws {
        let golden = try String(contentsOf: dir.appendingPathComponent("catalog-before.txt"), encoding: .utf8)
        let lines = SettingsCatalog.entries
            .map { "\($0.key)\t\($0.defaultValue)\t\($0.disposition)\t\($0.note)" }.sorted()
        XCTAssertEqual(lines.joined(separator: "\n") + "\n", golden)
    }
}

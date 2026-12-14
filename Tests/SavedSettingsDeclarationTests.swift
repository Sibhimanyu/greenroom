import XCTest

/// R8 of docs/specs/saved-settings.md: one declaration is enough. Nothing here counts the settings; each test walks
/// the declarations, so adding one never breaks it.
final class SavedSettingsDeclarationTests: XCTestCase {

    private func store() -> UserDefaults {
        let name = "SavedSettingsDeclarationTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func fields(of transfer: SettingsTransfer) throws -> Set<String> {
        let data = try JSONEncoder().encode(transfer)
        return Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
    }

    // R8.1, R8.2
    func testEveryDeclaredKeyIsInTheCatalogExactlyOnce() {
        for info in SavedSettings.all {
            let n = SettingsCatalog.entries.filter { $0.key == info.key }.count
            XCTAssertEqual(n, 1, "\(info.key) is in the catalog \(n) times")
        }
    }

    // R8.1
    func testTheOtherEntriesHoldNoDeclaredKey() {
        let declared = Set(SavedSettings.all.map(\.key))
        let dup = SettingsCatalog.otherEntries.map(\.key).filter { declared.contains($0) }
        XCTAssertEqual(dup, [], "Keys declared in SavedSettings and typed again in SettingsCatalog.otherEntries")
    }

    // R8.3: a declaration with a wire exports into the one field it names, and imports it back.
    func testEveryWiredDeclarationExportsAndImportsItsOwnField() throws {
        for info in SavedSettings.all {
            guard let exportOther = info.exportOther, let importsOther = info.importsOther else { continue }
            var file = SettingsTransfer()
            exportOther(&file)
            XCTAssertEqual(try fields(of: file), [try XCTUnwrap(info.field, "\(info.key) has a wire but no field")],
                           "\(info.key) did not export into exactly the field it names")
            let decoded = try JSONDecoder().decode(SettingsTransfer.self, from: JSONEncoder().encode(file))
            XCTAssertTrue(importsOther(decoded), "\(info.key) did not import its own value back")
        }
    }

    // R8.3: store -> file -> another store gives the same value.
    func testEveryWiredDeclarationTravelsThroughTheFile() throws {
        for info in SavedSettings.all where info.exportStored != nil {
            let a = store(), b = store()
            XCTAssertTrue(info.roundTrips(a))
            var file = SettingsTransfer()
            info.exportStored?(a, &file)
            info.importStored?(file, b)
            XCTAssertTrue((a.object(forKey: info.key) as AnyObject).isEqual(b.object(forKey: info.key)),
                          "\(info.key) arrived in the other store as a different value")
        }
    }

    // R8.3: a settings file that does not carry a field leaves the setting alone.
    func testAnEmptyFileChangesNothing() {
        for info in SavedSettings.all where info.importStored != nil {
            let d = store()
            info.importStored?(SettingsTransfer(), d)
            XCTAssertNil(d.object(forKey: info.key), "\(info.key) was written by a file that does not carry it")
        }
    }

    // R8.4: the bridge carries every setting declared as living in UserDefaults, and it can.
    func testTheBridgeCarriesEverySettingDeclaredAsDefaultsOnly() {
        let kept = SavedSettings.all.filter { $0.home == .defaults }
        XCTAssertFalse(kept.isEmpty)
        for info in kept {
            XCTAssertNotNil(info.exportStored, "\(info.key) lives in UserDefaults but has no wire, so no file would carry it")
            let d = store()
            var file = SettingsTransfer()
            info.exportOther?(&file)
            SettingsDefaultsBridge(defaults: d).apply(file)
            var back = SettingsTransfer()
            SettingsDefaultsBridge(defaults: d).read(into: &back)
            XCTAssertTrue(info.importsOther?(back) ?? false, "\(info.key) did not pass through the bridge")
        }
    }

    // R8.1: the file role says travels, import-only or excluded with a reason, and the catalog says the same.
    func testTheCatalogEntryIsBuiltFromTheFileRole() {
        for info in SavedSettings.all {
            switch info.catalogEntry.disposition {
            case .travels(let k), .importOnly(let k): XCTAssertEqual(k, info.field)
            case .excluded(let reason): XCTAssertFalse(reason.isEmpty, "\(info.key) is excluded without a reason")
            }
        }
    }
}

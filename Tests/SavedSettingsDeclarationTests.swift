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

/// R9: a property bound to its declaration saves, exports and imports from that one line.
final class BoundSettingTests: XCTestCase {

    private final class Owner: ObservableObject {
        @Published var className = ""
        @Published var micDeviceUID = "" { didSet { didSetSaw.append(SavedSettings.micDeviceUID.load(from: defaults)) } }
        @Published var mode = MeetingMode.create
        @Published var kids: Bool?
        var defaults: UserDefaults
        var didSetSaw: [String] = []
        init(_ d: UserDefaults) { defaults = d }
        static let bound: [BoundSetting<Owner>] = [
            .bind(SavedSettings.className, \.className, \.$className),
            .bind(SavedSettings.micDeviceUID, \.micDeviceUID, \.$micDeviceUID),
            .bind(SavedSettings.meetingMode, \.mode, \.$mode),
            .bind(SavedSettings.youtubeMadeForKids, \.kids, \.$kids),
        ]
    }

    private func store() -> UserDefaults {
        let name = "BoundSettingTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // R9.1
    func testAChangeIsSavedUnderTheDeclaredKeyBeforeTheDidSetBody() {
        let d = store()
        let owner = Owner(d)
        let subs = Owner.bound.map { $0.observe(owner, d) }
        owner.className = "Period 1"
        owner.micDeviceUID = "mic-9"
        owner.mode = .join
        owner.kids = true
        XCTAssertEqual(d.string(forKey: "className"), "Period 1")
        XCTAssertEqual(d.string(forKey: "meetingMode"), "join")
        XCTAssertEqual(d.object(forKey: "youtubeMadeForKids") as? Bool, true)
        XCTAssertEqual(owner.didSetSaw, ["mic-9"], "the save must already be there when the didSet body runs")
        owner.kids = nil
        XCTAssertNil(d.object(forKey: "youtubeMadeForKids"))
        XCTAssertEqual(subs.count, 4)
    }

    // R9.1: loading at the start is not a change.
    func testNothingIsWrittenUntilSomethingChanges() {
        let d = store()
        let owner = Owner(d)
        let subs = Owner.bound.map { $0.observe(owner, d) }
        defer { withExtendedLifetime(subs) {} }
        XCTAssertTrue(d.dictionaryRepresentation().keys.filter { ["className", "micDeviceUID", "meetingMode"].contains($0) }.isEmpty)
    }

    // R9.2
    func testExportAndImportGoThroughTheProperty() throws {
        let d = store()
        let owner = Owner(d)
        owner.className = "Period 2"
        owner.mode = .record
        var file = SettingsTransfer()
        Owner.bound.forEach { $0.export(owner, &file) }
        XCTAssertEqual(file.className, "Period 2")
        XCTAssertEqual(file.meetingMode, "record")
        let other = Owner(d)
        Owner.bound.forEach { $0.importFile(file, other) }
        XCTAssertEqual(other.className, "Period 2")
        XCTAssertEqual(other.mode, .record)
        // A file that lacks the fields leaves the property alone; a bad choice imports as nothing.
        var partial = SettingsTransfer()
        partial.meetingMode = "nonsense"
        Owner.bound.forEach { $0.importFile(partial, other) }
        XCTAssertEqual(other.className, "Period 2")
        XCTAssertEqual(other.mode, .record)
    }

    // R9.2: the import runs the didSet body (that is how an import still has its side effects).
    func testImportRunsTheDidSet() {
        let d = store()
        let owner = Owner(d)
        let subs = Owner.bound.map { $0.observe(owner, d) }
        defer { withExtendedLifetime(subs) {} }
        var file = SettingsTransfer()
        file.micDeviceUID = "mic-7"
        Owner.bound.forEach { $0.importFile(file, owner) }
        XCTAssertEqual(owner.didSetSaw, ["mic-7"])
    }

    // R9.2: an import with an adjustment (a shelved feature) applies it.
    func testImportCanAdjustTheValue() {
        let owner = Owner(store())
        let bound = BoundSetting<Owner>.bind(SavedSettings.className, \.className, \.$className, importing: { $0.uppercased() })
        var file = SettingsTransfer()
        file.className = "abc"
        bound.importFile(file, owner)
        XCTAssertEqual(owner.className, "ABC")
    }
}

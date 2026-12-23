//
//  LabPresetsTests.swift
//
//  Prepare for test presets: the default, what is refused, what is kept on disk and how a test is turned back.
//
import XCTest

@MainActor
final class LabPresetsTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-presets-\(UUID().uuidString)") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    func testBluetoothIsLeftAloneUnlessThePresetSaysOtherwise() throws {
        XCTAssertNil(LabNamedPreset.standard.preset.bluetooth)
        let line = { (p: LabPreset) in LabPresetRules.checklist(p).first { $0.id == "bluetooth" }! }
        XCTAssertEqual(line(LabPreset()).on, false)
        XCTAssertEqual(line(LabPreset()).offWord, "leave")
        XCTAssertEqual(line(LabPreset(bluetooth: false)).detail, "off")
        XCTAssertEqual(LabPresetRules.summary(LabPreset(bluetooth: true)), "Bluetooth on")
        let data = try JSONEncoder().encode(LabPreset(bluetooth: false))
        XCTAssertEqual(try JSONDecoder().decode(LabPreset.self, from: data).bluetooth, false)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(LabPreset()), as: UTF8.self).contains("bluetooth"))
    }

    func testTheStandardTest() {
        let p = LabNamedPreset.standard.preset
        XCTAssertTrue(p.quitApps && p.skipUnsaved && p.dnd && p.hideDesktopIcons && p.keepAwake)
        XCTAssertEqual(p.volume, 0.5)
        XCTAssertEqual(p.brightness, 0.8)
        XCTAssertFalse(p.emptyDownloads)
        XCTAssertEqual(LabPresetRules.checklist(p).filter(\.on).map(\.id), ["quit_apps", "volume", "brightness", "dnd", "hide_desktop_icons", "keep_awake"])
        XCTAssertEqual(LabPresetRules.summary(p), "quit apps \u{00B7} volume 50% \u{00B7} brightness 80% \u{00B7} Do Not Disturb \u{00B7} hide icons \u{00B7} keep awake")
    }

    func testWhatCannotBeSaved() {
        var p = LabNamedPreset(name: " ", preset: LabPreset(dnd: true))
        XCTAssertEqual(LabPresetRules.problem(p, others: []), "Give the preset a name.")
        p.name = "Quiet"
        XCTAssertEqual(LabPresetRules.problem(p, others: ["quiet"]), "Another preset has this name.")
        XCTAssertNil(LabPresetRules.problem(p, others: []))
        p.preset.openURL = "not a url"
        XCTAssertNotNil(LabPresetRules.problem(p, others: []))
        p = LabNamedPreset(name: "Nothing", preset: LabPreset())
        XCTAssertEqual(LabPresetRules.problem(p, others: []), "Choose at least one step.")
        XCTAssertEqual(LabSendRules.url("example.com/a"), "https://example.com/a")
        XCTAssertNil(LabSendRules.url("file:///etc/hosts"))
        XCTAssertNil(LabSendRules.url(""))
    }

    func testPresetsAreKept() {
        let store = LabPresetStore(directory: dir)
        XCTAssertEqual(store.presets, [.standard])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("presets.json").path), "reading writes nothing")
        XCTAssertNotNil(store.deleteBlockReason)
        let web = LabNamedPreset(name: " Web ", preset: LabPreset(volume: 2, openApp: "com.apple.Safari", openURL: "example.com"))
        XCTAssertNil(store.save(web))
        XCTAssertEqual(store.save(LabNamedPreset(name: "web", preset: LabPreset(dnd: true))), "Another preset has this name.")
        let again = LabPresetStore(directory: dir)
        XCTAssertEqual(again.presets.map(\.name), ["Standard test", "Web"])
        XCTAssertEqual(again.preset(web.id)?.preset.openURL, "https://example.com")
        XCTAssertEqual(again.preset(web.id)?.preset.volume, 1)
        again.delete(LabNamedPreset.standard.id)
        XCTAssertEqual(LabPresetStore(directory: dir).presets.map(\.name), ["Web"])
    }

    func testAfterTestTurnsBackOnlyWhatWasDone() {
        XCTAssertEqual(LabPresetRules.after(LabPreset(dnd: true, openApp: "com.apple.Safari")),
                       LabAfterTest(quitApps: ["com.apple.Safari"], dndOff: true))
        XCTAssertEqual(LabPresetRules.after(nil), LabAfterTest(dndOff: true, releaseKeepAwake: true, showDesktopIcons: true))
    }
}

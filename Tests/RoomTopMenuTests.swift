import XCTest

@MainActor final class RoomTopMenuTests: XCTestCase {
    private let command: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048, control: UInt32 = 4096
    private var usual: RoomMenuKeys {
        RoomMenuKeys(map: Dictionary(uniqueKeysWithValues: RoomKey.allCases.map { ($0, RoomShortcutRules.usual($0)) }))
    }

    private func room() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        return m
    }

    private func busy() -> RoomModel {
        var m = room()
        m.recording = RoomTake(seconds: 4)
        m.iAmSharing = true
        m.canDraw = true
        m.micOn = false
        m.cameraOn = false
        return m
    }

    private func knocking() -> RoomModel {
        var m = room()
        m.knocks = [RoomKnock(id: "1", name: "Priya", detail: "")]
        return m
    }

    private func all(_ rows: [RoomMenuRow]) -> [RoomMenuRow] { rows.flatMap { [$0] + all($0.rows) } }
    private func row(_ key: RoomKey, _ rows: [RoomMenuRow]) -> RoomMenuRow? { all(rows).first { $0.key == key } }
    private func titles(_ rows: [RoomMenuRow]) -> [String] { rows.map { $0.isLine ? "-" : $0.title } }

    // MARK: Rows

    func testWithNoRoomEveryRowIsGreyedAndSaysWhatItDoes() {
        let rows = RoomTopMenuRules.rows(nil, keys: usual)
        XCTAssertEqual(titles(rows), ["Start Recording", "Save a Clip", "Mark This Moment", "-", "Mute", "Turn Camera Off", "-",
                                      "Share Screen\u{2026}", "Draw on Screen", "-", "Show Faces", "Show Participants",
                                      "Show Gallery", "Show Chat", "Show Reactions", "-", "Let the Next Person In",
                                      "-", "End Room\u{2026}"])
        XCTAssertEqual(titles(rows[1].rows),
                       ["Last Minute", "Last 2 Minutes", "Last 3 Minutes", "Last 4 Minutes", "Last 5 Minutes"])
        XCTAssertFalse(all(rows).contains(where: \.enabled))
    }

    func testAnIdleRoom() {
        let rows = RoomTopMenuRules.rows(room(), keys: usual)
        XCTAssertEqual(all(rows).filter(\.enabled).compactMap(\.key), [.record, .mute, .camera, .share, .reactions, .end])
    }

    func testRecordingAndSharing() {
        let rows = RoomTopMenuRules.rows(busy(), keys: usual)
        XCTAssertEqual(row(.record, rows)?.title, "Stop Recording\u{2026}")
        XCTAssertEqual(row(.mute, rows)?.title, "Unmute")
        XCTAssertEqual(row(.camera, rows)?.title, "Turn Camera On")
        XCTAssertEqual(row(.share, rows)?.title, "Stop Sharing")
        XCTAssertEqual(all(rows).filter(\.enabled).compactMap(\.key),
                       [.record, .clip1, .clip2, .clip3, .clip4, .clip5, .mark, .mute, .camera, .share, .draw, .reactions, .end])
    }

    func testSomeoneAtTheDoorAndQuestions() {
        var m = knocking()
        XCTAssertEqual(row(.letIn, RoomTopMenuRules.rows(m, keys: usual))?.title, "Let In Priya")
        XCTAssertEqual(row(.letIn, RoomTopMenuRules.rows(m, keys: usual))?.enabled, true)
        XCTAssertNil(row(.nextQuestion, RoomTopMenuRules.rows(m, keys: usual)))
        m.room.questionsOn = true
        XCTAssertEqual(row(.nextQuestion, RoomTopMenuRules.rows(m, keys: usual))?.title, "Show Next Question")
    }

    func testAQuestionWaitingGreysEverything() {
        XCTAssertFalse(all(RoomTopMenuRules.rows(busy(), keys: usual, blocked: true)).contains(where: \.enabled))
    }

    // MARK: The key shown always works

    private func key(_ character: String, _ modifiers: UInt32) -> RoomMenuKey { RoomMenuKey(character: character, modifiers: modifiers) }

    func testTheControlOptionKeyIsShownWithTheCommandOneBehindIt() {
        let rows = RoomTopMenuRules.rows(room(), keys: usual)
        XCTAssertEqual(row(.mute, rows)?.shown, key("d", control | option))
        XCTAssertEqual(row(.mute, rows)?.twin, key("d", command))
        XCTAssertEqual(row(.faces, rows)?.shown, key("f", control | option))
        XCTAssertNil(row(.faces, rows)?.twin)
    }

    func testAChangedKeyIsShownAndAnOffOrClearedOneGivesWayToCommand() {
        var keys = usual
        keys.map[.mute] = RoomShortcut(keyCode: 46, modifiers: control | option)
        keys.map[.camera] = nil
        keys.off = [.share: "Used by another app", .faces: "Used by Rectangle"]
        let rows = RoomTopMenuRules.rows(room(), keys: keys)
        XCTAssertEqual(row(.mute, rows)?.shown, key("m", control | option))
        XCTAssertEqual(row(.camera, rows)?.shown, key("e", command))
        XCTAssertNil(row(.camera, rows)?.twin)
        XCTAssertEqual(row(.share, rows)?.shown, key("s", command | shift))
        XCTAssertNil(row(.faces, rows)?.shown)
    }

    func testWithIntelliJInFrontOrTheSwitchOffOnlyCommandKeysShow() {
        var keys = usual
        keys.off = RoomShortcutNeighbours.off(keys.map, front: RoomNeighbourApp(bundleID: "com.jetbrains.intellij", name: "IntelliJ"),
                                              running: [])
        var switchedOff = usual
        switchedOff.anywhere = false
        for given in [keys, switchedOff] {
            let shown = all(RoomTopMenuRules.rows(room(), keys: given)).compactMap(\.shown)
            XCTAssertEqual(shown.map(\.modifiers), [command, command, command, command, command | shift, command])
        }
    }

    /// The next row added cannot be left without a key.
    func testEveryRowThatCanBePressedHasAKey() {
        var full = busy()
        full.room.questionsOn = true
        full.knocks = knocking().knocks
        for model in [nil, room(), full] {
            let rows = all(RoomTopMenuRules.rows(model, keys: usual)).filter { !$0.isLine && $0.rows.isEmpty }
            XCTAssertEqual(rows.filter { $0.key == nil || $0.shown == nil }.map(\.title), [])
        }
    }

    // MARK: The bar keeps the Room menu

    func testTheBarCannotDropTheRoomItem() {
        let bar = NSMenu(title: "")
        let window = NSMenu(title: "Window")
        for (title, inner) in [("File", NSMenu()), ("Window", window), ("Help", NSMenu())] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = inner
            bar.addItem(item)
        }
        let mine = NSMenu(title: "Room")
        RoomKeepingBar.put(mine, in: bar, before: window)
        XCTAssertEqual(bar.items.map(\.title), ["File", "Room", "Window", "Help"])
        bar.removeItem(at: 1)
        bar.removeItem(bar.items[1])
        XCTAssertTrue(bar.items[1].submenu === mine)
        bar.removeItem(at: 0)
        bar.removeItem(bar.items[1])
        XCTAssertEqual(bar.items.map(\.title), ["Room", "Help"], "everything else goes as before")
        bar.removeAllItems()
        XCTAssertEqual(bar.items.map(\.title), ["Room"])
        bar.items = [NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")]
        XCTAssertEqual(bar.items.map(\.title), ["Edit", "Room"])
    }

    // MARK: House rules: one owner of the menu bar

    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func code(_ path: String) throws -> String {
        try String(contentsOf: Self.repo.appendingPathComponent(path), encoding: .utf8)
            .replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression)
    }

    func testOneFileNamesTheMenuBar() throws {
        let app = Self.repo.appendingPathComponent("App").path
        let files = try FileManager.default.subpathsOfDirectory(atPath: app).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(files.count, 100)
        let naming = try files.filter { try code("App/\($0)").range(of: #"(NSApp|NSApplication\.shared)[?!]?\.mainMenu\b"#, options: .regularExpression) != nil }
        XCTAssertEqual(naming, ["UI/Rooms/Live/RoomKeyCommands.swift"])
    }

    /// A change the app or a scene sees makes SwiftUI lay the bar out again, under an open menu too.
    func testTheAppWatchesNothingThatPublishes() throws {
        let app = try code("App/GreenroomApp.swift")
        XCTAssertFalse(app.contains("@ObservedObject"))
        XCTAssertFalse(app.contains("@EnvironmentObject"))
        XCTAssertEqual(app.components(separatedBy: "@StateObject").count, 2)
        XCTAssertTrue(app.contains("@StateObject private var kept = Kept()"))
        let kept = app.components(separatedBy: "class Kept: ObservableObject {")[1].components(separatedBy: "}")[0]
        XCTAssertFalse(kept.contains("@Published") || kept.contains("objectWillChange"))
        XCTAssertFalse(app.contains("RoomKeyCommands"), "SwiftUI declares no Room menu")
    }

    // MARK: The built menu

    private var pressed: [RoomKey] = []
    private var shown: [RoomMenuRow] = []

    private func built(_ rows: [RoomMenuRow]) -> RoomMenuBar {
        shown = rows
        return RoomMenuBar(rows: { [unowned self] in shown }, press: { [unowned self] in pressed.append($0) })
    }

    private func keystroke(_ character: String, _ flags: NSEvent.ModifierFlags, code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    }

    func testBothKeysPressTheRowAndAGreyedOneDoesNot() {
        _ = NSApplication.shared   // menus send their actions through it
        let bar = built(RoomTopMenuRules.rows(nil, keys: usual))
        _ = bar.menu.performKeyEquivalent(with: keystroke("d", .command, code: 2))
        XCTAssertEqual(pressed, [])
        // The room opened since: the same menu, asked again by the key alone.
        shown = RoomTopMenuRules.rows(room(), keys: usual)
        let press = keystroke("d", .command, code: 2)
        XCTAssertNotNil(bar.keyDown(press, typingIn: nil))
        XCTAssertTrue(bar.menu.performKeyEquivalent(with: press))
        XCTAssertEqual(pressed, [.mute])
    }

    func testOnePressNeverActsTwice() {
        var once = RoomKeyOnce()
        XCTAssertTrue(once.take(.mute, from: .anywhere, at: 10))
        XCTAssertFalse(once.take(.mute, from: .menu, at: 10.05), "the same keystroke, heard by the menu")
        XCTAssertTrue(once.take(.mute, from: .anywhere, at: 10.2), "pressed again")
        XCTAssertTrue(once.take(.camera, from: .menu, at: 10.25))
        XCTAssertTrue(once.take(.camera, from: .anywhere, at: 11))
    }

    func testAnOpenMenuIsLeftAsItIs() {
        shown = RoomTopMenuRules.rows(room(), keys: usual)
        let bar = built(shown)
        bar.menuWillOpen(bar.menu)
        let held = bar.menu.items
        _ = bar.keyDown(keystroke("d", .command, code: 2), typingIn: nil)
        XCTAssertEqual(bar.menu.items, held, "nothing under the pointer is swapped")
        XCTAssertTrue(bar.isOpen)
        bar.menuDidClose(bar.menu)
        XCTAssertFalse(bar.isOpen)
    }

    func testAClipKeyWithNothingRecordedSaysSo() {
        var m = room()
        for key in [RoomKey.clip1, .clip2, .clip3, .clip4, .clip5] {
            XCTAssertNil(RoomKeyRules.press(key, in: m, actions: RoomActions()))
            XCTAssertEqual(RoomKeyRules.whyNothing(key, in: m), "Nothing saved: you\u{2019}re not recording")
        }
        XCTAssertNil(RoomKeyRules.whyNothing(.faces, in: m))
        m.recording = RoomTake(seconds: 4)
        XCTAssertNil(RoomKeyRules.whyNothing(.clip1, in: m))
    }

    func testAGreyedFacesRowSaysWhatItWaitsFor() {
        var m = room()
        XCTAssertEqual(RoomTopMenuRules.title(.faces, in: m), "Show Faces (while you share)")
        m.iAmSharing = true
        XCTAssertEqual(RoomTopMenuRules.title(.faces, in: m), "Show Faces (when someone joins)")
    }

    /// The proof asked for: the built menu as macOS holds it.
    func testPrintTheMenu() {
        var changed = usual
        changed.map[.mute] = RoomShortcut(keyCode: 46, modifiers: control | option)
        var intelliJ = usual
        intelliJ.off = RoomShortcutNeighbours.off(usual.map, front: RoomNeighbourApp(bundleID: "com.jetbrains.intellij", name: "IntelliJ"),
                                                  running: [])
        for (name, model, keys) in [("no room", nil, usual), ("idle room", room(), usual), ("recording and sharing", busy(), usual),
                                    ("someone at the door", knocking(), usual), ("mute changed", room(), changed),
                                    ("IntelliJ in front", room(), intelliJ)] {
            print("MENU \(name)")
            printItems(built(RoomTopMenuRules.rows(model, keys: keys)).menu, "  ")
        }
    }

    private func printItems(_ menu: NSMenu, _ indent: String) {
        for item in menu.items where !item.isHidden {
            if item.isSeparatorItem { print("MENU\(indent)---"); continue }
            let flags = item.keyEquivalentModifierMask
            let glyphs = [(NSEvent.ModifierFlags.control, "\u{2303}"), (.option, "\u{2325}"), (.shift, "\u{21E7}"), (.command, "\u{2318}")]
                .filter { flags.contains($0.0) }.map(\.1).joined()
            let key = item.keyEquivalent.isEmpty ? ""
                : glyphs + (item.keyEquivalent == "\u{F703}" ? "\u{2192}" : item.keyEquivalent.uppercased())
            print("MENU\(indent)\(item.title)  \(key)  \(item.isEnabled ? "on" : "greyed")")
            if let inner = item.submenu { printItems(inner, indent + "    ") }
        }
    }
}

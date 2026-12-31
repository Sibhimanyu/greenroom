import XCTest

@MainActor final class RoomShortcutTests: XCTestCase {
    private let command: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048, control: UInt32 = 4096
    private var usual: [RoomKey: RoomShortcut] {
        Dictionary(uniqueKeysWithValues: RoomKey.allCases.map { ($0, RoomShortcutRules.usual($0)) })
    }

    private func judge(_ code: UInt32, _ modifiers: UInt32, _ key: RoomKey = .mute) -> RoomShortcutRules.Answer {
        RoomShortcutRules.judge(keyCode: code, modifiers: modifiers, for: key, in: usual)
    }

    // MARK: The usual keys

    func testEveryActionHasControlOptionAndOneLetterOfItsOwn() {
        XCTAssertEqual(RoomKey.allCases.map { RoomShortcutRules.usual($0).glyphs },
                       ["R", "1", "2", "3", "4", "5", "B", "D", "E", "S", "W", "F", "A", "V", "C", "X", "G", "Q", "H", "Z"].map { "\u{2303}\u{2325}" + $0 })
        XCTAssertEqual(RoomShortcutRules.usual(.mute).spoken, "Control Option D")
        XCTAssertEqual(Set(usual.values).count, RoomKey.allCases.count)
    }

    func testEachUsualKeyIsOneItWouldAccept() {
        for key in RoomKey.allCases {
            let shortcut = RoomShortcutRules.usual(key)
            XCTAssertEqual(judge(shortcut.keyCode, shortcut.modifiers, key), .accept(shortcut), key.title)
        }
    }

    /// A file saved before Gallery and Reactions had keys.
    func testAKeptKeyThatIsNowAUsualOneStaysAndTheNewActionSaysWhy() throws {
        let defaults = UserDefaults(suiteName: #function)!
        defer { defaults.removePersistentDomain(forName: #function) }
        let v = RoomShortcutRules.usual(.gallery)
        defaults.set(try JSONEncoder().encode(["mute": [v]]), forKey: RoomShortcuts.defaultsKey)
        let shortcuts = RoomShortcuts(defaults: defaults, register: { _, _ in [] }, release: {}, voiceOver: false)
        shortcuts.roomOpened { _ in }
        XCTAssertEqual(shortcuts.map[.mute], v)
        XCTAssertNil(shortcuts.map[.gallery])
        XCTAssertEqual(shortcuts.off[.gallery], "\(v.glyphs) is already \u{201C}Mute\u{201D}")
        XCTAssertEqual(shortcuts.map[.reactions], RoomShortcutRules.usual(.reactions))
        shortcuts.clear(.chat)
        XCTAssertNil(shortcuts.off[.chat], "cleared by hand: nothing to explain")
    }

    // MARK: Recording a key

    func testEscCancelsAndDeleteClears() {
        XCTAssertEqual(judge(53, 0), .cancel)
        XCTAssertEqual(judge(51, 0), .clear)
        XCTAssertEqual(judge(117, 0), .clear)
    }

    func testAPlainOrShiftedKeyIsRefused() {
        let line = RoomShortcutRules.Answer.reject("Hold \u{2303}, \u{2325} or \u{2318} with the key.")
        XCTAssertEqual(judge(0, 0), line)
        XCTAssertEqual(judge(0, shift), line)
    }

    func testAKeyAnotherActionHasIsRefusedByName() {
        XCTAssertEqual(judge(15, control | option), .reject("\u{2303}\u{2325}R is already \u{201C}Start Recording\u{201D}."))
        XCTAssertEqual(judge(15, control | option, .record), .accept(RoomShortcutRules.usual(.record)))
    }

    func testTheInFrontKeysAndTheSystemsAreRefused() {
        XCTAssertEqual(judge(14, command),
                       .reject("\u{2318}E is \u{201C}Turn Camera Off\u{201D} while Rooms is in front. Try another."))
        for (code, modifiers) in [(8, command), (12, command), (49, control | option), (123, control), (21, command | shift)] {
            guard case .reject = judge(UInt32(code), modifiers) else { return XCTFail("\(code) \(modifiers) was taken") }
        }
    }

    // MARK: Kept, and registered only while a room is open

    private final class Mac {
        var asked: [[RoomKey]] = []
        var released = 0
        var taken: Set<RoomKey> = []
        var press: ((RoomKey) -> Void)?
    }

    private let suite = "RoomShortcutTests"

    private func store(_ mac: Mac, voiceOver: Bool = false) -> RoomShortcuts {
        let defaults = UserDefaults(suiteName: suite)!
        return RoomShortcuts(defaults: defaults, register: { wanted, press in
            mac.asked.append(wanted.map(\.0))
            mac.press = press
            return mac.taken
        }, release: { mac.released += 1; mac.press = nil }, voiceOver: voiceOver)
    }

    override func setUp() { UserDefaults().removePersistentDomain(forName: suite) }
    override func tearDown() { UserDefaults().removePersistentDomain(forName: suite) }

    func testKeysAreTakenOnlyWhileARoomIsOpen() {
        let mac = Mac()
        mac.taken = [.chat]
        let shortcuts = store(mac)
        XCTAssertEqual(mac.asked, [])
        var pressed: [RoomKey] = []
        shortcuts.roomOpened { pressed.append($0) }
        XCTAssertEqual(mac.asked, [RoomKey.allCases])
        XCTAssertEqual(shortcuts.off, [.chat: "Used by another app"])
        mac.press?(.mute)
        XCTAssertEqual(pressed, [.mute])
        shortcuts.roomClosed()
        XCTAssertNil(mac.press)
        XCTAssertEqual(shortcuts.off, [:])
    }

    func testNoneWhileAKeyIsRecordedOrVoiceOverRuns() {
        let mac = Mac()
        let shortcuts = store(mac)
        shortcuts.roomOpened { _ in }
        shortcuts.recording = .mute
        XCTAssertNil(mac.press)
        shortcuts.recording = nil
        XCTAssertNotNil(mac.press)
        shortcuts.voiceOverIs(true)
        XCTAssertNil(mac.press)
        shortcuts.set(RoomShortcutRules.usual(.record), for: .record)
        XCTAssertNil(mac.press)
        shortcuts.voiceOverIs(false)
        XCTAssertNotNil(mac.press)

        let other = Mac()
        store(other, voiceOver: true).roomOpened { _ in }
        XCTAssertEqual(other.asked, [])
    }

    func testChangesAreKeptAndTheUsualKeysComeBack() {
        let mac = Mac()
        let shortcuts = store(mac)
        let new = RoomShortcut(keyCode: 46, modifiers: control | option)
        shortcuts.set(new, for: .mute)
        shortcuts.clear(.chat)
        var again = store(Mac())
        XCTAssertEqual(again.map[.mute], new)
        XCTAssertNil(again.map[.chat])
        XCTAssertEqual(again.map[.record], RoomShortcutRules.usual(.record))
        again.reset()
        again = store(Mac())
        XCTAssertEqual(again.map, usual)
    }

    /// A later version may give an action a usual key that somebody has already chosen for another.
    func testAChosenKeyWinsOverAUsualOne() {
        let shortcuts = store(Mac())
        shortcuts.set(RoomShortcutRules.usual(.record), for: .mute)
        XCTAssertNil(shortcuts.map[.record])
        XCTAssertEqual(shortcuts.map[.mute], RoomShortcutRules.usual(.record))
    }

    /// Keys saved before the 3 and 4 minute clips take the two new usual ones, unless one already does something else.
    func testKeysSavedBeforeTakeTheNewClipKeys() {
        let shortcuts = store(Mac())
        shortcuts.set(RoomShortcutRules.usual(.clip3), for: .mute)
        let again = store(Mac())
        XCTAssertNil(again.map[.clip3])
        XCTAssertEqual(again.map[.mute], RoomShortcutRules.usual(.clip3))
        XCTAssertEqual(again.map[.clip4], RoomShortcutRules.usual(.clip4))
    }

    // MARK: A key that can do nothing now does nothing

    func testTheNewKeysActOnlyWhenTheirButtonWould() {
        var pressed: [String] = []
        var actions = RoomActions()
        actions.saveClip = { pressed.append("clip \($0)") }
        actions.toggleDrawing = { pressed.append("draw") }
        actions.chooseTab = { pressed.append($0 == .chat ? "chat" : "people") }
        actions.closeCard = { pressed.append("close") }
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        func press(_ key: RoomKey) { RoomKeyRules.press(key, in: m, actions: actions)?() }
        for key in [RoomKey.faces, .participants, .chat, .clip1, .clip2, .clip5, .draw] { press(key) }
        XCTAssertEqual(pressed, [], "alone, not recording, not sharing")

        m.recording = RoomTake(seconds: 4)
        m.iAmSharing = true
        m.canDraw = true
        for key in [RoomKey.clip1, .clip2, .clip5, .draw] { press(key) }
        XCTAssertEqual(pressed, ["clip 1", "clip 2", "clip 5", "draw"])
    }

    func testParticipantsAndChatOpenAndCloseAsTheirButtons() {
        var pressed: [String] = []
        var actions = RoomActions()
        actions.chooseTab = { _ in pressed.append("beside") }
        actions.closeCard = { pressed.append("close") }
        actions.chatPopOut = { pressed.append("window") }
        actions.chatBringBack = { pressed.append("back") }
        var m = RoomModel(room: SavedRoom(name: "Monday"))
        m.phase = .live
        m.chatPanel.isOut = true
        RoomKeyRules.press(.chat, in: m, actions: actions)?()
        XCTAssertEqual(pressed, ["back"])
    }

    // MARK: Other apps

    private func app(_ id: String, _ name: String = "App") -> RoomNeighbourApp { RoomNeighbourApp(bundleID: id, name: name) }

    func testAJetBrainsAppInFrontHasAllItsKeys() {
        for id in ["com.jetbrains.intellij", "com.google.android.studio"] {
            let off = RoomShortcutNeighbours.off(usual, front: app(id, "IntelliJ"), running: [])
            XCTAssertEqual(Set(off.keys), Set(RoomKey.allCases))
            XCTAssertEqual(off[.mute], "Off while IntelliJ is in front")
        }
        XCTAssertEqual(RoomShortcutNeighbours.off(usual, front: app("com.apple.iWork.Keynote"),
                                                  running: [app("com.jetbrains.intellij")]), [:])
    }

    func testRectangleAndMagnetKeepTheirKeysWhileRunning() {
        for (id, name) in [("com.knollsoft.Rectangle", "Rectangle"), ("com.knollsoft.Hookshot", "Rectangle"),
                           ("com.crowdcafe.windowmagnet", "Magnet")] {
            let off = RoomShortcutNeighbours.off(usual, front: nil, running: [app(id)])
            XCTAssertEqual(Set(off.keys), [.mute, .camera, .faces, .chat, .letIn], id)
            XCTAssertEqual(off[.mute], "Used by \(name)")
        }
        var changed = usual
        changed[.mute] = RoomShortcut(keyCode: 46, modifiers: control | option)
        XCTAssertNil(RoomShortcutNeighbours.off(changed, front: nil, running: [app("com.knollsoft.Rectangle")])[.mute])
    }

    func testTheKeysStepAsideAndComeBack() {
        let mac = Mac()
        let shortcuts = store(mac)
        shortcuts.roomOpened { _ in }
        shortcuts.appsAre(front: app("com.jetbrains.intellij", "IntelliJ"), running: [])
        XCTAssertEqual(mac.asked.last, [])
        shortcuts.appsAre(front: app("com.apple.finder"), running: [app("com.electron.wispr-flow")])
        XCTAssertEqual(mac.asked.last, RoomKey.allCases)
        XCTAssertTrue(shortcuts.wisprRunning)
        let times = mac.asked.count
        shortcuts.appsAre(front: app("com.apple.Safari"), running: [])
        XCTAssertEqual(mac.asked.count, times, "another app in front changes nothing")
    }

    func testTheSwitchOffTakesNothingAndIsKept() {
        let mac = Mac()
        let shortcuts = store(mac)
        XCTAssertTrue(shortcuts.anywhere)
        shortcuts.roomOpened { _ in }
        shortcuts.setAnywhere(false)
        XCTAssertNil(mac.press)
        XCTAssertFalse(store(Mac()).anywhere)
    }
}

import AppKit
import XCTest

final class LabShortcutsTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func chords(_ places: LabPlace) -> Set<String> {
        Set(LabShortcuts.all.filter { $0.places.contains(places) }.flatMap { $0.chords }.filter { $0.modifiers.isEmpty }.map(\.key))
    }

    // MARK: The rules of the table

    func testNoKeyMeansTwoThingsInOnePlace() {
        XCTAssertEqual(LabShortcuts.conflicts(), [])
    }

    func testTheConflictRuleFindsAClash() {
        let clash = LabShortcut(id: "clash", group: .machine, title: "Something else", chords: [LabChord(key: "m")], places: [.machine])
        XCTAssertEqual(LabShortcuts.conflicts(in: LabShortcuts.all + [clash]), ["M: listen and clash"])
    }

    func testNoRowTakesASystemKey() {
        for row in LabShortcuts.all { XCTAssertTrue(Set(row.chords).isDisjoint(with: LabShortcuts.system), row.id) }
    }

    func testEveryRowIsListedOnceAndUsable() {
        XCTAssertEqual(Set(LabShortcuts.all.map(\.id)).count, LabShortcuts.all.count)
        for row in LabShortcuts.all {
            XCTAssertFalse(row.chords.isEmpty, row.id)
            XCTAssertFalse(row.places.isEmpty, row.id)
        }
        for group in LabShortcutGroup.allCases { XCTAssertFalse(LabShortcuts.rows(group).isEmpty, group.rawValue) }
    }

    func testDocumentedDecisionsHold() {
        XCTAssertEqual(LabShortcuts.listen.chords, [LabChord(key: "m")])
        XCTAssertEqual(LabShortcuts.mark.chords, [LabChord(key: "0")])
        XCTAssertEqual(LabShortcuts.tags.chords.map(\.key), ["1", "2", "3", "4"])
        XCTAssertNil(LabTagRules.key(characters: "0", command: true, otherModifiers: false, recording: true, typing: false))
    }

    func testCapsAndSpokenWords() {
        XCTAssertEqual(LabShortcuts.fullScreen.keys, "\u{2303}\u{2318}F")
        XCTAssertEqual(LabShortcuts.playPause.keys, "Space or K")
        XCTAssertEqual(LabShortcuts.talk.keys, "Hold right \u{2325}")
        XCTAssertEqual(LabShortcuts.fullScreen.spokenKeys, "Control Command F")
    }

    // MARK: Every key a handler takes is in the table

    func testPlayerKeysAreListed() {
        var handled: Set<String> = []
        let codes: [UInt16: String] = [123: "left", 124: "right", 49: "space", 53: "escape"]
        for code in UInt16(0)...127 {
            guard LabSeekRules.key(code: code, characters: "", shift: false, commandOrControlOrOption: false) != nil else { continue }
            handled.insert(codes[code] ?? "code \(code)")
        }
        for c in "abcdefghijklmnopqrstuvwxyz0123456789,./[]" where LabSeekRules.key(code: 0, characters: String(c), shift: false, commandOrControlOrOption: false) != nil {
            handled.insert(String(c))
        }
        XCTAssertTrue(handled.isSubset(of: chords(.player)), "\(handled.subtracting(chords(.player)))")
    }

    /// The arrows step through moments, so testers have their own keys.
    func testCommandNumbersSwitchTester() {
        for n in 1...9 {
            XCTAssertEqual(LabSeekRules.key(code: 0, characters: "\(n)", shift: false, commandOrControlOrOption: true, commandOnly: true), .tester(n - 1))
            XCTAssertTrue(LabShortcuts.tester.chords.contains(LabChord(key: "\(n)", modifiers: [.command])))
        }
        XCTAssertNil(LabSeekRules.key(code: 0, characters: "1", shift: false, commandOrControlOrOption: false), "a bare digit tags")
        XCTAssertNil(LabSeekRules.key(code: 0, characters: "0", shift: false, commandOrControlOrOption: true, commandOnly: true))
        XCTAssertEqual(LabShortcuts.tester.keys, "\u{2318}1 to \u{2318}9")
    }

    func testMachineAndFullScreenKeysAreListed() {
        for c in "abcdefghijklmnopqrstuvwxyz " {
            let typed = c == " " ? "space" : String(c)
            if LabShortcuts.machineKey(String(c)) != nil { XCTAssertTrue(chords(.machine).contains(typed), typed) }
            switch LabFullScreenRules.viewKey(escape: false, fullScreenChord: false, commandOrControl: false, letter: String(c), drawing: false) {
            case .pointer, .draw, .talk, .listen: XCTAssertTrue(chords(.fullScreen).contains(typed), typed)
            default: break
            }
        }
        XCTAssertEqual(LabShortcuts.machineKey("M"), .listen)
        XCTAssertEqual(LabShortcuts.machineKey(" "), .talk)
        XCTAssertNil(LabShortcuts.machineKey("x"))
    }

    func testDrawingTagAndSystemHandlerKeysAreListed() {
        for tool in LabDrawRules.tools { XCTAssertTrue(chords(.drawing).contains(tool.shortcut.lowercased()), tool.shortcut) }
        for tag in LabTag.allCases { XCTAssertTrue(chords(.machine).union(Set(LabShortcuts.all.flatMap(\.chords).map(\.key))).contains(tag.keyLabel)) }
        let chord = LabShortcuts.fullScreen.chords[0]
        XCTAssertEqual(chord, LabChord(key: "f", modifiers: [.control, .command]))
        XCTAssertTrue(LabControlInputRules.isFullScreenChord(keyCode: 3, modifiers: ["control", "command"]))
        XCTAssertEqual(LabTalkKeyRules.rightOptionKeyCode, 61)
    }

    /// A key written straight into a view would be missing from the window and the docs.
    func testNoViewNamesItsOwnKey() throws {
        let app = repo.appendingPathComponent("Lab/App")
        let files = try FileManager.default.contentsOfDirectory(atPath: app.path).filter { $0.hasSuffix(".swift") && $0 != "LabShortcuts.swift" }
        XCTAssertGreaterThan(files.count, 50)
        var keyPressFiles: Set<String> = []
        for file in files {
            let text = try String(contentsOf: app.appendingPathComponent(file), encoding: .utf8)
            for line in text.components(separatedBy: "\n") {
                if line.contains(".onKeyPress(") { keyPressFiles.insert(file) }
                guard line.contains(".keyboardShortcut(") else { continue }
                XCTAssertTrue(line.contains("LabShortcuts.") || line.contains(".defaultAction") || line.contains(".cancelAction"), "\(file): \(line)")
            }
        }
        // The grid's arrows, Return and Space, and the machine window's keys. A new one needs its rows in the table.
        XCTAssertEqual(keyPressFiles, ["LabMachinesView.swift", "LabMachineWindow.swift"])
    }

    func testTheDocsTableIsTheCodesTable() throws {
        let doc = try String(contentsOf: repo.appendingPathComponent("docs/specs/lab-ux.md"), encoding: .utf8)
        XCTAssertTrue(doc.contains(LabShortcuts.markdown()), "Paste LabShortcuts.markdown() into docs/specs/lab-ux.md:\n\(LabShortcuts.markdown())")
    }

    // MARK: Who the keys belong to

    @MainActor func testRightOptionIsOnlyAKeyWhileTypingOrControlling() {
        XCTAssertTrue(LabTalkKeyRules.typingElsewhere(NSTextView()))
        let capture = LabControlCaptureView()
        XCTAssertFalse(LabTalkKeyRules.typingElsewhere(capture))
        capture.startCapture()
        XCTAssertTrue(LabTalkKeyRules.typingElsewhere(capture))
        XCTAssertFalse(LabTalkKeyRules.typingElsewhere(NSView()))
        XCTAssertFalse(LabTalkKeyRules.typingElsewhere(nil))
    }

    @MainActor func testRightOptionInATextFieldNeverOpensTheMicrophone() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = NSTextView(frame: .zero)
        window.contentView?.addSubview(field)
        let talk = LabTalkKey.shared
        talk.register(window) { ["a"] }
        let down = NSEvent.ModifierFlags.option.rawValue | LabTalkKeyRules.rightOptionBit
        XCTAssertTrue(window.makeFirstResponder(field))
        talk.event(.flagsChanged, code: LabTalkKeyRules.rightOptionKeyCode, flags: down, window: window)
        XCTAssertEqual(talk.hold.state, .idle)
        XCTAssertTrue(window.makeFirstResponder(nil))
        talk.event(.flagsChanged, code: LabTalkKeyRules.rightOptionKeyCode, flags: down, window: window)
        XCTAssertEqual(talk.hold.state, .waiting)
        talk.cancel()
    }

    /// While the tester has the keyboard the digits are theirs, but a tag chosen from the menu bar is still about this machine.
    @MainActor func testTheMenuMarksTheCapturedWindowsOwnMachine() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hub = LabDeviceHub(store: LabDeviceStore(directory: FileManager.default.temporaryDirectory), network: false)
        let fleet = LabControlRoomModel(hub: hub, preview: true)
        LabMarkKeys.shared.register(window, fleet: fleet, captured: { true }) { .machine("lab-01") }
        XCTAssertEqual(LabMarkKeys.shared.scope(for: window), .machine("lab-01"))
    }

    // MARK: Announcements

    func testRecordingChangesAreSaidOnce() {
        XCTAssertEqual(LabAnnounce.recording(from: .starting, to: .recording), "Recording started")
        XCTAssertEqual(LabAnnounce.recording(from: .recording, to: .paused), "Recording paused")
        XCTAssertEqual(LabAnnounce.recording(from: .paused, to: .recording), "Recording resumed")
        XCTAssertEqual(LabAnnounce.recording(from: .recording, to: .saving), "Recording stopped")
        XCTAssertNil(LabAnnounce.recording(from: .saving, to: .idle))
        XCTAssertNil(LabAnnounce.recording(from: .starting, to: .idle))
        XCTAssertEqual(LabAnnounce.notResponding("Lab-01", inputPaused: false), "Lab-01 isn\u{2019}t responding")
        XCTAssertEqual(LabAnnounce.notResponding("Lab-01", inputPaused: true), "Lab-01 isn\u{2019}t responding. Input paused.")
    }
}

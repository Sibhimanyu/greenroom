import XCTest

/// The faults of the night 2 experience review (plans/rooms/reports/n2-u1.md). The take pill is a value and is tested
/// as one. The rest live in views the test bundle does not compile, so their wiring is read from the source: it proves
/// the line is there, not that a press does it.
final class RoomsExperienceTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let rooms = root.appendingPathComponent("App/UI/Rooms")

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.rooms.appendingPathComponent(path), encoding: .utf8)
            .replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression)
    }

    // MARK: 1. Under a room's settings the list takes no key

    func testTheListIsBehindItsSettingsPanel() throws {
        let screen = try source("RoomsScreen.swift")
        XCTAssertNotNil(screen.range(of: #"RoomsListView\([^\n]*\)\s*\.roomsBehind\(store\.list\.settingsOf != nil\)\s*(\n[^\n]*)*?\.overlay"#,
                                     options: .regularExpression))
    }

    // MARK: 2. VoiceOver reads names, not code

    func testNoInterpolationIsSpelledOut() throws {
        let files = FileManager.default.enumerator(atPath: Self.rooms.path)?.compactMap { $0 as? String } ?? []
        XCTAssertGreaterThan(files.count, 100)
        for file in files where file.hasSuffix(".swift") {
            XCTAssertFalse(try source(file).contains(#"\\("#), "\(file) says \\(…) out loud")
        }
    }

    // MARK: 3. The count down is on the pill of the other pages

    func testThePillCountsDown() {
        var m = RoomModel(room: SampleData.newRoom())
        m.countdown = 3
        XCTAssertEqual(m.takePill?.words, "Recording starts in 3")
        XCTAssertEqual(m.takePill?.mark, .rolling)
        XCTAssertNil(m.takePill?.short)
        m.countdown = nil
        XCTAssertNil(m.takePill)
    }

    // MARK: 4. Screen Recording refused has a way to System Settings

    func testARefusedScreenOffersSystemSettings() throws {
        let controls = try source("Live/LiveRoomControls.swift")
        XCTAssertTrue(controls.contains("self.say(RoomScreenRefusal.words, RoomScreenRefusal.button)"))
        XCTAssertTrue(controls.contains("Privacy_ScreenCapture"))
        XCTAssertTrue(controls.contains("a.toastButton = {"))
    }

    // MARK: 6. The first open works from the keyboard, once

    func testTheWelcomeTakesReturnOnce() throws {
        let welcome = try source("FirstRun/RoomsSetupView.swift")
        XCTAssertTrue(welcome.contains(".focused($typing)"))
        XCTAssertTrue(welcome.contains(".keyboardShortcut(.defaultAction)"))
        XCTAssertTrue(welcome.contains("guard !opened"))
        XCTAssertTrue(welcome.contains("isARepeat"), "a held Return must not pass a page")
    }

    func testTheAccessCardTakesReturnOnce() throws {
        let card = try source("FirstRun/RoomsAccessCard.swift")
        XCTAssertTrue(card.contains(".keyboardShortcut(.defaultAction)"))
        XCTAssertTrue(card.contains("guard !pressed"))
        XCTAssertTrue(card.contains("isARepeat"), "a Return held down on the welcome must not press Continue")
    }

    // MARK: 7. A damaged or missing recording opens its page

    func testARowOpensWhatCanBeHelped() throws {
        let row = try source("After/RecordingRow.swift")
        XCTAssertTrue(row.contains("private func watch() { if recording.problem != .saving && recording.watchable {"))
    }

    // MARK: 8. The room's keys work in the first room

    /// Greyed at launch, the menu kept the keys until it was opened once (reports/n2-v10.md).
    func testTheRoomMenuIsNeverGreyed() throws {
        XCTAssertFalse(try source("Live/RoomKeyCommands.swift").contains(".disabled("))
    }

}

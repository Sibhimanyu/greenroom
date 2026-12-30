//
//  LabNewbieSafetyTests.swift
//
//  Newbie on This Mac (R54), the pure rules: what may be clicked and typed, the person's own mouse, where the card
//  goes and when Start waits for an app. Made-up windows; nothing on this Mac is read.
//
import XCTest

final class LabNewbieSafetyTests: XCTestCase {
    private let app = LabNewbieApp(name: "Safari", bundleID: "com.apple.Safari", pid: 100)
    private let screen = LabDesktopScreen(display: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                          visible: CGRect(x: 0, y: 25, width: 1440, height: 805), cursorLayer: 2_147_483_000)

    private func window(_ pid: Int32, _ bounds: CGRect, layer: Int = 0, number: Int = 1, owner: String = "x", alpha: Double = 1) -> LabDesktopWindow {
        LabDesktopWindow(number: number, pid: pid, owner: owner, bundleID: nil, layer: layer, bounds: bounds, alpha: alpha)
    }

    private var safari: LabDesktopWindow { window(100, CGRect(x: 100, y: 100, width: 800, height: 600), number: 5) }

    private func click(_ x: CGFloat, _ y: CGFloat, _ windows: [LabDesktopWindow], pass: Set<Int> = []) -> String? {
        LabNewbieSafety.pointProblem(CGPoint(x: x, y: y), app: app, windows: windows, screen: screen, passThrough: pass)
    }

    private let no = "Not done: that is outside Safari."

    func testOnlyTheChosenAppsWindows() {
        XCTAssertNil(click(500, 400, [safari]))
        XCTAssertEqual(click(50, 400, [safari]), no, "the desktop")
        XCTAssertEqual(click(500, 400, [window(7, CGRect(x: 400, y: 300, width: 300, height: 200)), safari]), no, "another app in front")
        XCTAssertNil(click(500, 400, [safari, window(7, screen.display)]), "another app behind")
        // The menu bar, and a system dialog.
        XCTAssertEqual(click(500, 12, [window(1, CGRect(x: 0, y: 0, width: 1440, height: 25), layer: 24), safari]), no)
        XCTAssertEqual(click(500, 400, [window(9, CGRect(x: 420, y: 320, width: 260, height: 180), layer: 8, owner: "SecurityAgent"), safari]), no)
        XCTAssertNil(click(500, 400, [window(100, CGRect(x: 450, y: 380, width: 200, height: 200), layer: 101), safari]), "its own menu")
    }

    func testWhatClicksGoThroughIsPassedOver() {
        let overlay = window(55, screen.display, layer: 25)
        let cursor = window(1, CGRect(x: 490, y: 390, width: 30, height: 30), layer: screen.cursorLayer)
        let unseen = window(7, screen.display, alpha: 0)
        XCTAssertNil(click(500, 400, [overlay, cursor, unseen, safari]))
        let card = window(200, CGRect(x: 450, y: 350, width: 340, height: 160), layer: 25, number: 77)
        XCTAssertNil(click(500, 400, [card, safari], pass: [77]))
        XCTAssertEqual(click(500, 400, [card, safari]), no, "any other window of Lab's is never clicked")
    }

    func testTheDockTheEdgesAndBanners() {
        let under = window(100, CGRect(x: 100, y: 500, width: 800, height: 400), number: 5)
        XCTAssertEqual(click(500, 860, [window(2, screen.display, layer: 20, owner: "Dock"), under]), no, "a window under the Dock")
        XCTAssertNil(click(500, 700, [under]))
        XCTAssertNil(click(500, 860, [window(100, screen.display)]), "full screen: the Dock is away")
        XCTAssertEqual(click(2, 2, [window(100, screen.display)]), no, "a hot corner")
        XCTAssertEqual(click(700, 899, [window(100, screen.display)]), no)
        XCTAssertEqual(click(2000, 100, [window(100, screen.display)]), no, "another display")
        let banner = window(3, screen.display, layer: 23, owner: "Notification Center")
        XCTAssertEqual(click(1300, 80, [banner, window(100, screen.display)]), no)
        XCTAssertNil(click(500, 400, [banner, window(100, screen.display)]))
    }

    func testKeysNeedTheAppInFrontAndNoSystemWindow() {
        func keys(_ front: Int32?, _ windows: [LabDesktopWindow]) -> String? {
            LabNewbieSafety.keyboardProblem(app: app, front: front, windows: windows, screen: screen)
        }
        XCTAssertNil(keys(100, [safari]))
        XCTAssertEqual(keys(7, [safari]), "Not done: Safari is not in front.")
        XCTAssertEqual(keys(nil, [safari]), "Not done: Safari is not in front.")
        let spotlight = window(8, CGRect(x: 400, y: 200, width: 600, height: 60), layer: 23, owner: "Spotlight")
        XCTAssertNotNil(keys(100, [spotlight, safari]))
    }

    func testKeysThatLeaveTheApp() {
        func leaves(_ name: String) -> Bool { LabNewbieSafety.leavesApp(LabNewbieBrain.keyStroke(name)!) }
        for key in ["cmd+Tab", "cmd+shift+Tab", "cmd+space", "cmd+alt+space", "cmd+q", "cmd+shift+q", "ctrl+cmd+q", "alt+cmd+Escape",
                    "cmd+h", "cmd+alt+d", "cmd+shift+3", "cmd+shift+4", "cmd+shift+/", "ctrl+up", "ctrl+down", "ctrl+left",
                    "ctrl+right", "ctrl+space", "ctrl+f2", "F3", "F4", "F11"] {
            XCTAssertTrue(leaves(key), key)
        }
        for key in ["Return", "Tab", "shift+Tab", "Escape", "Space", "cmd+a", "cmd+c", "cmd+v", "cmd+t", "cmd+w", "cmd+l",
                    "cmd+left", "alt+left", "up", "down", "PageDown", "F5", "Backspace"] {
            XCTAssertFalse(leaves(key), key)
        }
    }

    /// The helper marks what it posts; Lab has to know that mark, and reads it from the same number.
    func testTheMarkerIsTheHelpers() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Agent/helper/Sources/Platform/HelperInput.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertTrue(text.contains("private let injectedMarker: Int64 = 0x4C41_4231"))
        XCTAssertEqual(LabNewbieSafety.injectedMarker, 0x4C41_4231)
    }

    func testThePersonsMouse() {
        let card = CGRect(x: 1000, y: 40, width: 376, height: 190)
        var nudge = LabNewbieNudge(armedMs: 0)
        func move(_ x: CGFloat, _ ms: Int, marker: Int64 = 0) -> Bool {
            nudge.steppedIn(LabPersonInput(kind: .move, location: CGPoint(x: x, y: 300), marker: marker, ms: ms), card: card)
        }
        XCTAssertFalse(move(100, 100))
        XCTAssertFalse(move(400, 500), "the hand is still on the mouse just after Start")
        XCTAssertFalse(move(406, 2000), "a bump")
        XCTAssertFalse(move(411, 2050))
        XCTAssertTrue(move(420, 2100), "it adds up")
        XCTAssertFalse(move(440, 5000), "after a rest it is measured afresh")
        XCTAssertFalse(move(900, 5100, marker: LabNewbieSafety.injectedMarker), "Newbie's own")
        XCTAssertFalse(move(905, 5150), "measured from where its pointer left it")
        XCTAssertTrue(move(930, 5200))

        func press(_ kind: LabPersonInput.Kind, _ point: CGPoint, marker: Int64 = 0) -> Bool {
            var fresh = LabNewbieNudge(armedMs: 0)
            return fresh.steppedIn(LabPersonInput(kind: kind, location: point, marker: marker, ms: 10), card: card)
        }
        XCTAssertTrue(press(.click, CGPoint(x: 5, y: 5)), "a click counts at once")
        XCTAssertTrue(press(.scroll, CGPoint(x: 5, y: 5)))
        XCTAssertFalse(press(.click, CGPoint(x: 5, y: 5), marker: LabNewbieSafety.injectedMarker))
        XCTAssertFalse(press(.click, CGPoint(x: 1100, y: 100)), "on the card: the card's own business")
    }

    func testTheCardGetsOutOfTheWay() {
        let card = CGSize(width: 376, height: 190)
        var corner = LabNewbieLayout.Corner.topRight
        for point in [CGPoint(x: 1300, y: 80), CGPoint(x: 100, y: 80), CGPoint(x: 1000, y: 260), CGPoint(x: 1300, y: 780),
                      CGPoint(x: 720, y: 450), CGPoint(x: 100, y: 780)] {
            let placed = LabNewbieFloatPlacement.place(previous: corner, point: point, card: card, screen: screen)
            corner = placed.corner
            XCTAssertFalse(placed.frame.insetBy(dx: -40, dy: -40).contains(point), "\(point) \(placed.frame)")
            XCTAssertTrue(screen.visible.contains(placed.frame), "clear of the menu bar and the Dock: \(placed.frame)")
        }
        let still = LabNewbieFloatPlacement.place(previous: .bottomLeft, point: nil, card: card, screen: screen)
        XCTAssertEqual(still.corner, .bottomLeft)
    }

    func testStartWaitsForAnAppOnThisMac() {
        var draft = LabNewbieDraft()
        draft.tasks = ["Do it."]
        func why(_ apps: [LabNewbieApp]?) -> String? {
            LabNewbieRules.startBlockReason(draft, ready: true, machine: nil, keySaved: true, newKey: "", ollama: [], apps: apps)
        }
        XCTAssertNil(why(nil), "no app is asked for on other machines")
        XCTAssertNil(draft.app, "none is picked for them")
        XCTAssertEqual(why([app]), "Pick the app it may use.")
        draft.app = app
        XCTAssertNil(why([app]))
        XCTAssertEqual(why([]), "Safari is not open now. Pick an app.")
        XCTAssertEqual(draft.plan.app, app)
    }

    func testTheClipboardStaysThePersons() {
        XCTAssertTrue(LabNewbieSafety.pastes(LabKeyStroke("v", ["command"])))
        XCTAssertTrue(LabNewbieSafety.pastes(LabKeyStroke("V", ["command", "shift"])))
        XCTAssertFalse(LabNewbieSafety.pastes(LabKeyStroke("v", [])))
    }

    func testAShellFilesSettingsAndPasswordsAreNotOffered() {
        for id in ["com.apple.Terminal", "com.apple.finder", "com.apple.systempreferences", "com.apple.Passwords"] {
            XCTAssertFalse(LabNewbieSafety.mayOffer(id), id)
        }
        XCTAssertTrue(LabNewbieSafety.mayOffer("com.google.Chrome"))
        XCTAssertTrue(LabNewbieSafety.mayOffer(nil))
    }
}

//
//  HelperActivityTests.swift
//
//  `activity.event` without a Mac behind it: the rules against a small model of an accessibility tree, the recorder
//  against a made-up probe, and the two features through the controller on the synthetic platform.
//
import CoreGraphics
import XCTest

/// A test's element. `value` is what a field holds: the rules have no way to read it, and these tests check nothing
/// of it (or of a window's title) comes out.
private final class Node: AccessibleNode {
    var role: String?, subrole: String?, identifier: String?, title: String?, label: String?, titleElementText: String?
    var enabled: Bool? = true
    var frame: CGRect? = CGRect(x: 100, y: 100, width: 80, height: 20)
    var up: Node?
    var parent: AccessibleNode? { up }
    var hasCloseButton = false
    var value = "PRIVATE"

    init(_ role: String, subrole: String? = nil, title: String? = nil, label: String? = nil, in up: Node? = nil) {
        self.role = role; self.subrole = subrole; self.title = title; self.label = label; self.up = up
    }
}

private func describe(_ node: Node, windows: [String] = []) -> ElementDescription { ElementRules.describe(node) { windows } }

final class HelperElementRulesTests: XCTestCase {
    private let window = Node("AXWindow", title: "PRIVATE window")

    func testAButtonIsNamedByItsTitleOrLabel() {
        XCTAssertEqual(describe(Node("AXButton", title: "New Note", in: window)),
                       ElementDescription(role: "button", name: "New Note", ctx: "", active: true, frame: CGRect(x: 100, y: 100, width: 80, height: 20)))
        XCTAssertEqual(describe(Node("AXButton", label: "Share", in: window)).name, "Share")
        let off = Node("AXButton", title: "Send", in: window)
        off.enabled = false
        XCTAssertFalse(describe(off).active)
    }

    func testAPictureInsideAButtonIsTheButton() {
        let button = Node("AXButton", title: "Delete", in: window)
        let image = Node("AXImage", label: "PRIVATE picture", in: button)
        XCTAssertEqual(describe(image).role, "button")
        XCTAssertEqual(describe(image).name, "Delete")
    }

    func testRolesAreTheContractsWords() {
        let allowed: Set<String> = ["button", "link", "menuitem", "tab", "checkbox", "radio", "textbox", "combobox", "slider", "listitem", "treeitem",
                                    "image", "text", "document", "other"]
        for role in ["AXButton", "AXPopUpButton", "AXSlider", "AXRow", "AXCell", "AXImage", "AXWebArea", "AXGroup", "AXMenu", "AXWindow", "AXTable"] {
            XCTAssertTrue(allowed.contains(ElementRules.word(role: role, subrole: nil)), role)
        }
        XCTAssertEqual(ElementRules.word(role: "AXRow", subrole: "AXOutlineRow"), "treeitem")
        XCTAssertEqual(ElementRules.word(role: "AXCheckBox", subrole: "AXSwitch"), "checkbox")
    }

    func testTextContentAndValuesNeverComeOut() {
        for role in ["AXStaticText", "AXGroup", "AXRow", "AXCell", "AXImage", "AXWindow", "AXWebArea", "AXSlider", "AXUnknown"] {
            let d = describe(Node(role, title: "PRIVATE", label: "PRIVATE", in: window))
            XCTAssertEqual(d.name, "", role)
            XCTAssertEqual(d.ctx, "", role)
        }
        let area = Node("AXTextArea", title: "PRIVATE", label: "Note", in: window)
        XCTAssertEqual(describe(area).name, "Note")     // the label, never the title or value
        XCTAssertEqual(describe(area).role, "textbox")
        let popup = Node("AXPopUpButton", title: "PRIVATE choice", in: window)
        popup.titleElementText = "Account"
        XCTAssertEqual(describe(popup).name, "Account")
    }

    func testNothingFromASecureField() {
        let secure = Node("AXTextField", subrole: "AXSecureTextField", title: "PRIVATE", label: "PRIVATE", in: window)
        let clear = Node("AXButton", title: "PRIVATE", in: secure)
        for node in [secure, clear] {
            XCTAssertEqual(describe(node).name, "")
            XCTAssertEqual(describe(node).ctx, "")
            XCTAssertEqual(describe(node).role, "textbox")
        }
    }

    func testAMenuItemCarriesItsMenu() {
        let bar = Node("AXMenuBarItem", title: "File", in: Node("AXMenuBar"))
        let item = Node("AXMenuItem", title: "Export…", in: Node("AXMenu", in: bar))
        XCTAssertEqual(describe(item), ElementDescription(role: "menuitem", name: "Export…", ctx: "File", active: true, frame: item.frame))
        XCTAssertEqual(describe(bar).name, "File")
        XCTAssertEqual(describe(bar).ctx, "")
    }

    func testMenuItemsThatArePagesDocumentsOrWindowsHaveNoName() {
        for menu in ["History", "Bookmarks", "Window", "Tab"] {
            let item = Node("AXMenuItem", title: "PRIVATE page", in: Node("AXMenu", in: Node("AXMenuBarItem", title: menu)))
            XCTAssertEqual(describe(item).name, "", menu)
            XCTAssertEqual(describe(item).ctx, menu)
        }
        let recent = Node("AXMenuItem", title: "Open Recent", in: Node("AXMenu", in: Node("AXMenuBarItem", title: "File")))
        XCTAssertEqual(describe(recent).name, "Open Recent")
        XCTAssertEqual(describe(Node("AXMenuItem", title: "PRIVATE.txt", in: Node("AXMenu", in: recent))).name, "")
        let front = Node("AXMenuItem", title: "PRIVATE", in: window)
        front.identifier = "makeKeyAndOrderFront:"
        XCTAssertEqual(describe(front).name, "")
        XCTAssertEqual(describe(Node("AXMenuItem", title: "PRIVATE"), windows: ["PRIVATE"]).name, "")
    }

    func testNothingThatIsPartOfAWindowTitle() {
        XCTAssertEqual(describe(Node("AXButton", title: "private", in: window)).name, "")
        XCTAssertEqual(describe(Node("AXLink", title: "Budget", in: Node("AXWindow", title: "budget 2027 — Edited"))).name, "")
        XCTAssertEqual(describe(Node("AXButton", title: "Budget"), windows: ["Budget"]).name, "")     // no window of its own: all of them
        XCTAssertEqual(describe(Node("AXButton", title: "Save", in: window), windows: ["Save"]).name, "Save")     // another window's title
    }

    func testATabNamedAfterADocumentOrPageHasNoName() {
        let settings = Node("AXRadioButton", subrole: "AXTabButton", title: "Network", in: window)
        XCTAssertEqual(describe(settings, windows: ["Settings"]).name, "Network")
        XCTAssertEqual(describe(settings).role, "tab")
        XCTAssertEqual(describe(settings, windows: ["Network — Settings"]).name, "")
        XCTAssertEqual(ElementRules.describe(settings, bundleID: "com.apple.Safari") { [] }.name, "", "a browser's background tabs")
        settings.hasCloseButton = true
        XCTAssertEqual(describe(settings).name, "")
    }

    func testOnlyApplicationsAreNamedInTheDock() {
        XCTAssertEqual(describe(Node("AXDockItem", subrole: "AXApplicationDockItem", title: "Notes")).name, "Notes")
        XCTAssertEqual(describe(Node("AXDockItem", subrole: "AXMinimizedWindowDockItem", title: "PRIVATE")).name, "")
    }

    func testNamesAreOneShortLine() {
        func name(_ title: String) -> String { describe(Node("AXButton", title: title)).name }
        XCTAssertEqual(name("  Save   as \n"), "Save as")
        XCTAssertEqual(name("Dear all,\nsee below"), "")
        XCTAssertEqual(name(String(repeating: "a", count: 120)).count, ElementRules.maxName)
        XCTAssertEqual(name(String(repeating: "a", count: 121)), "")
    }
}

final class HelperActivityRulesTests: XCTestCase {
    private func w(_ id: UInt32, _ pid: Int32, layer: Int = 0, _ rect: CGRect = CGRect(x: 0, y: 0, width: 500, height: 500)) -> ScreenWindow {
        ScreenWindow(id: id, pid: pid, layer: layer, bounds: rect)
    }
    private let point = CGPoint(x: 100, y: 100)

    func testAnAnswerAfterTheAppOrWindowChangedIsDropped() {
        let before = WindowSnapshot(front: 10, windows: [w(1, 10), w(2, 20)])
        func changed(_ after: WindowSnapshot, app: Int32 = 10) -> Bool { ActivityRules.changed(from: before, to: after, at: point, app: app) }
        XCTAssertFalse(changed(before))
        XCTAssertTrue(changed(WindowSnapshot(front: 10, windows: [w(3, 10), w(1, 10)])), "a window opened over the click")
        XCTAssertTrue(changed(WindowSnapshot(front: 10, windows: [w(2, 20)])), "the window closed")
        XCTAssertTrue(changed(WindowSnapshot(front: 30, windows: before.windows)), "another app came forward")
        XCTAssertTrue(changed(WindowSnapshot(front: 10, windows: [w(3, 10, CGRect(x: 900, y: 900, width: 10, height: 10)), w(1, 10)])), "a new window elsewhere")
        // A menu opening beside the click is not a change.
        XCTAssertFalse(changed(WindowSnapshot(front: 10, windows: [w(9, 10, layer: 101, CGRect(x: 600, y: 0, width: 100, height: 100))] + before.windows)))
    }

    func testClickingAWindowBehindBringsItForwardAndIsNotAChange() {
        let behind = CGRect(x: 0, y: 0, width: 200, height: 200)
        let before = WindowSnapshot(front: 10, windows: [w(1, 10, CGRect(x: 600, y: 0, width: 100, height: 100)), w(2, 20, behind)])
        let after = WindowSnapshot(front: 20, windows: [w(2, 20, behind), before.windows[0]])
        XCTAssertFalse(ActivityRules.changed(from: before, to: after, at: point, app: 20))
    }

    func testTheEventIsInDisplayFractionsAndNeverAGuess() {
        let display = CGRect(x: 1000, y: 0, width: 1000, height: 500)
        let app = FrontApp(pid: 1, name: "Notes", bundleID: "com.apple.Notes")
        var element = ElementDescription(role: "button", name: "New Note", ctx: "", active: true, frame: CGRect(x: 1100, y: 100, width: 50, height: 15))
        let click = CGPoint(x: 1120, y: 105)
        XCTAssertEqual(ActivityRules.element(t: 5, app: app, element: element, click: click, display: display),
                       HostActivity(t: 5, kind: "element", app: "Notes", id: "com.apple.Notes", role: "button", name: "New Note", ctx: "",
                                    box: [0.1, 0.2, 0.05, 0.03], click: [0.12, 0.21], active: true))
        element.frame = CGRect(x: 1500, y: 300, width: 50, height: 15)
        XCTAssertNil(ActivityRules.element(t: 5, app: app, element: element, click: click, display: display))
        element.frame = nil
        XCTAssertNil(ActivityRules.element(t: 5, app: app, element: element, click: click, display: display)?.box)
        XCTAssertNil(ActivityRules.element(t: 5, app: app, element: element, click: CGPoint(x: 10, y: 10), display: display))
    }

    func testOneQuestionAtATimeAndTheNewestWins() {
        var slot = NewestWins<Int>()
        XCTAssertEqual(slot.offer(1), 1)
        XCTAssertNil(slot.offer(2))
        XCTAssertNil(slot.offer(3))
        XCTAssertEqual(slot.finished(), 3)
        XCTAssertTrue(slot.busy)
        XCTAssertNil(slot.finished())
        XCTAssertFalse(slot.busy)
    }

    func testIdle() {
        var idle = IdleTracker(now: 100)
        XCTAssertNil(idle.tick(now: 109.9))
        XCTAssertNil(idle.input(at: 105))
        XCTAssertNil(idle.tick(now: 114))
        XCTAssertEqual(idle.tick(now: 115.2), 115)
        XCTAssertNil(idle.tick(now: 200))
        XCTAssertEqual(idle.input(at: 201), 201)
        XCTAssertNil(idle.input(at: 202))
    }
}

private final class FakeProbe: ActivityProbe {
    let ownPID: Int32 = 1
    var canAsk = true
    var front = FrontApp(pid: 10, name: "Notes", bundleID: "com.apple.Notes")
    var watcher: ((FrontApp) -> Void)?
    var now = WindowSnapshot(front: 10, windows: [ScreenWindow(id: 1, pid: 10, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000))])
    var delay = 0.0
    /// Run while the tree is being asked (what happens between the click and the answer).
    var meanwhile: (() -> Void)?
    private(set) var asked: [CGPoint] = []
    private let lock = NSLock()

    func frontApp() -> FrontApp? { front }
    func watchFrontApp(_ handler: ((FrontApp) -> Void)?) { watcher = handler }
    func snapshot() -> WindowSnapshot { lock.lock(); defer { lock.unlock() }; return now }
    func element(at point: CGPoint, in snapshot: WindowSnapshot, seconds: Double) -> ElementAnswer? {
        lock.lock(); asked.append(point); lock.unlock()
        meanwhile?()
        Thread.sleep(forTimeInterval: delay)
        return ElementAnswer(app: front, element: ElementDescription(role: "button", name: "OK", ctx: "", active: true, frame: nil))
    }
}

final class HelperActivityRecorderTests: XCTestCase {
    private let probe = FakeProbe()
    private let lock = NSLock()
    private var events: [HostActivity] = []
    private var web: Int32?
    private var clock = 100.0

    private var seen: [HostActivity] { lock.lock(); defer { lock.unlock() }; return events }

    private func recorder(idleAfter: Double = 10) -> ActivityRecorder {
        ActivityRecorder(probe: probe, display: { CGRect(x: 0, y: 0, width: 1000, height: 1000) }, webPID: { [unowned self] in web },
                         stamp: { UInt64($0 * 1_000_000) }, now: { [unowned self] in lock.lock(); defer { lock.unlock() }; return clock },
                         idleAfter: idleAfter) { [unowned self] e in lock.lock(); events.append(e); lock.unlock() }
    }

    private func pause(_ s: Double = 0.2) { Thread.sleep(forTimeInterval: s) }

    func testTheAppAtTheStartAndOnEveryChangeThenTheElement() {
        let r = recorder()
        r.start(watchIdle: false)
        r.click(x: 0.5, y: 0.25, hostSeconds: 101)
        pause()
        probe.watcher?(probe.front)     // the same app again
        probe.watcher?(FrontApp(pid: 1, name: "Helper", bundleID: "x"))     // the helper itself
        probe.watcher?(FrontApp(pid: 11, name: "Safari", bundleID: "com.apple.Safari"))
        pause()
        r.stop()
        XCTAssertEqual(seen.map(\.kind), ["app", "element", "app"])
        XCTAssertEqual(seen.map(\.app), ["Notes", "Notes", "Safari"])
        XCTAssertEqual(seen[1].t, 101_000_000)
        XCTAssertEqual(seen[1].click, [0.5, 0.25])
    }

    func testNoAccessibilityNoQuestion() {
        probe.canAsk = false
        let r = recorder()
        r.start(watchIdle: false)
        r.click(x: 0.5, y: 0.5, hostSeconds: 101)
        pause()
        r.stop()
        XCTAssertEqual(probe.asked, [])
        XCTAssertEqual(seen.map(\.kind), ["app"])
    }

    func testClicksInTheTestChromeAreLeftToThePage() {
        web = 10
        let r = recorder()
        r.start(watchIdle: false)
        r.click(x: 0.5, y: 0.5, hostSeconds: 101)
        pause()
        r.stop()
        XCTAssertEqual(probe.asked, [])
        XCTAssertEqual(seen.map(\.kind), ["app"])
    }

    func testAWindowThatChangedBeforeTheAnswerDropsIt() {
        probe.meanwhile = { [probe] in probe.now.windows = [] }
        let r = recorder()
        r.start(watchIdle: false)
        r.click(x: 0.5, y: 0.5, hostSeconds: 101)
        pause()
        r.stop()
        XCTAssertEqual(seen.map(\.kind), ["app"])
    }

    func testALateAnswerIsGivenUpAndOnlyTheNewestWaits() {
        probe.delay = 0.4
        let r = recorder()
        r.start(watchIdle: false)
        for i in 1...4 { r.click(x: Double(i) / 10, y: 0.5, hostSeconds: 100 + Double(i)) }
        pause(1.2)
        r.stop()
        XCTAssertEqual(probe.asked.map(\.x), [100, 400])
        XCTAssertEqual(seen.map(\.kind), ["app"], "both took longer than 250 ms")
    }

    func testIdleOnAndOffWithItsTimes() {
        let r = recorder()
        r.start(watchIdle: true)
        pause(0.1)
        lock.lock(); clock = 112; lock.unlock()
        pause(0.6)
        r.input(at: 113)
        pause(0.1)
        r.stop()
        XCTAssertEqual(seen.filter { $0.kind == "idle" }, [HostActivity(t: 110_000_000, kind: "idle", on: true), HostActivity(t: 113_000_000, kind: "idle", on: false)])
    }
}

final class HelperWebAndActivityControllerTests: XCTestCase {
    private let lock = NSLock()
    private var sent: [String] = []
    private let platform = SyntheticPlatform()

    private func controller() -> HelperController {
        HelperController(platform: platform, send: { [unowned self] frame, _ in
            if case .text(let t) = frame { lock.lock(); sent.append(t); lock.unlock() }
            return true
        })
    }

    private var messages: [FromHelper] {
        lock.lock(); defer { lock.unlock() }
        return sent.compactMap { try? HelperJSON.decode(FromHelper.self, from: $0) }
    }
    private var activity: [HostActivity] { messages.compactMap { if case .relay(.activity(let a)) = $0 { return a } else { return nil } } }

    private func send(_ c: HelperController, _ m: ToHelper) { c.handle(.text(HelperJSON.encode(m))); c.q.sync {} }

    private func start(_ c: HelperController, preview: Bool) {
        send(c, .captureStart(sessionID: "s1", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 1_000, preview: preview))
    }

    func testWebLaunchExitAndQuit() {
        let c = controller()
        send(c, .webLaunch(testID: "w1"))
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(messages.contains(.webLaunched(testID: "w1", port: 1, pid: 4343, version: "synthetic")))
        platform.syntheticWeb.crash()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(messages.contains(.webExited(testID: "w1")))
        send(c, .webLaunch(testID: "w2"))
        send(c, .webQuit(testID: "w2"))
        platform.syntheticWeb.isAvailable = false
        send(c, .webLaunch(testID: "w3"))
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(messages.contains(.webFailed(testID: "w3", reason: WebRules.noChrome)))
        XCTAssertEqual(platform.syntheticWeb.asked, ["launch w1", "launch w2", "quit w2", "launch w3"])
        c.linkClosed()
    }

    func testTheEndOfASessionAndALostLinkCloseTheTestChrome() {
        let c = controller()
        start(c, preview: false)
        send(c, .webLaunch(testID: "w1"))
        send(c, .captureStop)
        send(c, .webLaunch(testID: "w2"))
        c.linkClosed()
        XCTAssertEqual(platform.syntheticWeb.asked, ["launch w1", "quit w1", "launch w2", "quit w2"])
    }

    func testASessionSaysTheAppAndWhatWasClickedAndAPreviewSaysNeither() {
        let c = controller()
        start(c, preview: true)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(activity, [])
        send(c, .captureStop)
        start(c, preview: false)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(activity.map(\.kind), ["app", "element"])
        XCTAssertEqual(activity.last?.name, "Synthetic button")
        send(c, .serviceHello(v: 1))
        Thread.sleep(forTimeInterval: 0.3)
        let controls: [String] = messages.compactMap { if case .controls(let list) = $0 { return list } else { return nil } }.last ?? []
        XCTAssertTrue(controls.contains("web"))
        XCTAssertTrue(controls.contains("activity"))
        c.linkClosed()
    }
}

/// My example of each new message: parsed and written back unchanged.
final class HelperNewMessagesTests: XCTestCase {
    static let toHelper = [
        #"{"type":"web.launch","test_id":"w1"}"#,
        #"{"type":"web.quit","test_id":"w1"}"#,
    ]
    static let fromHelper = [
        #"{"type":"web.launched","test_id":"w1","port":52144,"pid":4321,"version":"Chrome 159.0.8154.113"}"#,
        #"{"type":"web.failed","test_id":"w1","reason":"Google Chrome is not installed on this Mac."}"#,
        #"{"type":"web.exited","test_id":"w1"}"#,
        #"{"type":"relay","message":{"type":"activity.event","t":48999000,"kind":"app","app":"Safari","id":"com.apple.Safari"}}"#,
        #"{"type":"relay","message":{"type":"activity.event","t":48999000,"kind":"element","app":"Notes","id":"com.apple.Notes","role":"button","name":"New Note","ctx":"","box":[0.1,0.2,0.05,0.03],"click":[0.12,0.21],"active":true}}"#,
        #"{"type":"relay","message":{"type":"activity.event","t":48999000,"kind":"idle","on":true}}"#,
    ]

    private func roundTrip<T: Codable>(_ type: T.Type, _ text: String) throws {
        let written = HelperJSON.encode(try HelperJSON.decode(T.self, from: text))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(written.utf8)) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary, text)
    }

    func testRoundTrips() throws {
        for t in Self.toHelper { try roundTrip(ToHelper.self, t) }
        for t in Self.fromHelper { try roundTrip(FromHelper.self, t) }
    }
}

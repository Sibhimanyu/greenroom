import CoreGraphics
import XCTest

/// `--this-mac --leave-out-pid` (spec R54).
final class HelperThisMacRulesTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let lab: Int32 = 500, own: Int32 = 501, other: Int32 = 502

    private func window(_ pid: Int32, _ rect: CGRect, layer: Int = 0) -> ScreenWindow { ScreenWindow(id: 1, pid: pid, layer: layer, bounds: rect) }

    private func isLabs(_ x: CGFloat, _ y: CGFloat, _ windows: [ScreenWindow]) -> Bool {
        ThisMacRules.isOnLeftOut(CGPoint(x: x, y: y), windows: windows, leftOut: lab, own: own, display: display, cursorLayer: 1000)
    }

    func testTheWindowUnderThePointerDecides() {
        let labWindow = window(lab, CGRect(x: 100, y: 100, width: 300, height: 300))
        let front = window(other, CGRect(x: 200, y: 200, width: 100, height: 100))
        XCTAssertTrue(isLabs(150, 150, [front, labWindow]))
        XCTAssertFalse(isLabs(250, 250, [front, labWindow]), "another app's window is in front of Lab there")
        XCTAssertTrue(isLabs(250, 250, [labWindow, front]))
        XCTAssertFalse(isLabs(600, 600, [front, labWindow]), "bare desktop")
        XCTAssertFalse(isLabs(150, 150, []))
    }

    func testWhatClicksGoThroughIsPassedOver() {
        let labWindow = window(lab, CGRect(x: 100, y: 100, width: 300, height: 300))
        let overlay = window(own, display, layer: 1500)
        let dock = window(other, display, layer: 20)
        let cursor = window(other, CGRect(x: 140, y: 140, width: 30, height: 30), layer: 2000)
        XCTAssertTrue(isLabs(150, 150, [cursor, overlay, dock, labWindow]))
        // An ordinary full-screen app above Lab is not see-through, nor is a small floating panel.
        XCTAssertFalse(isLabs(150, 150, [window(other, display), labWindow]))
        XCTAssertFalse(isLabs(150, 150, [window(other, CGRect(x: 100, y: 100, width: 100, height: 100), layer: 3), labWindow]))
    }

    func testKeysGoToTheAppInFront() {
        XCTAssertTrue(ThisMacRules.keyIsForLeftOut(front: lab, leftOut: lab))
        XCTAssertFalse(ThisMacRules.keyIsForLeftOut(front: other, leftOut: lab))
        XCTAssertFalse(ThisMacRules.keyIsForLeftOut(front: nil, leftOut: lab))
    }

    func testNothingIsCapturedUntilBothAreListed() {
        XCTAssertTrue(ThisMacRules.canCapture(listed: [lab, own], leftOut: lab, own: own))
        XCTAssertFalse(ThisMacRules.canCapture(listed: [own], leftOut: lab, own: own))
        XCTAssertFalse(ThisMacRules.canCapture(listed: [lab], leftOut: lab, own: own))
        XCTAssertTrue(ThisMacRules.canCapture(listed: [lab], leftOut: lab, own: nil), "sound: macOS leaves the helper's own out")
        XCTAssertFalse(ThisMacRules.canCapture(listed: [], leftOut: lab, own: nil))
    }

    func testTheBundledCopyIsKnownByItsBundleID() {
        XCTAssertTrue(ThisMacRules.isThisMacBundle("com.sibhimanyu.greenroom.lab.agent.helper.thismac"))
        XCTAssertFalse(ThisMacRules.isThisMacBundle("com.sibhimanyu.greenroom.lab.agent.helper"))
        XCTAssertFalse(ThisMacRules.isThisMacBundle(nil))
    }

    func testHowItIsStarted() {
        let alive: (Int32) -> Bool = { $0 == 42 }
        let given = ThisMacRules.launch(socket: "/s", leaveOutPID: 7, stored: nil, alive: alive)
        XCTAssertEqual(given, ThisMacLaunch(socket: "/s", leaveOutPID: 7))
        XCTAssertEqual(given?.arguments, ["--socket", "/s", "--this-mac", "--leave-out-pid", "7"])
        // Half of what is needed is a mistake, not a reason to look at what was kept.
        XCTAssertNil(ThisMacRules.launch(socket: "/s", leaveOutPID: nil, stored: ["socket": "/k", "pid": "42"], alive: alive))
        XCTAssertNil(ThisMacRules.launch(socket: nil, leaveOutPID: 42, stored: nil, alive: alive))
        // "Quit & Reopen": no arguments, so what was kept, while that Lab still runs.
        XCTAssertEqual(ThisMacRules.launch(socket: nil, leaveOutPID: nil, stored: ["socket": "/k", "pid": "42"], alive: alive),
                       ThisMacLaunch(socket: "/k", leaveOutPID: 42))
        XCTAssertNil(ThisMacRules.launch(socket: nil, leaveOutPID: nil, stored: ["socket": "/k", "pid": "43"], alive: alive))
        XCTAssertNil(ThisMacRules.launch(socket: nil, leaveOutPID: nil, stored: nil, alive: alive))
        XCTAssertEqual(ThisMacLaunch(socket: "/k", leaveOutPID: 42).stored, ["socket": "/k", "pid": "42"])
    }
}

final class HelperThisMacControllerTests: XCTestCase {
    private final class Sent {
        private let lock = NSLock()
        private var messages: [String] = []
        func add(_ f: HelperFrame) { if case .text(let t) = f { lock.lock(); messages.append(t); lock.unlock() } }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return messages }
    }

    private func settle(_ c: HelperController) { c.q.sync {}; c.commandQueue.sync {}; c.q.sync {} }

    func testNoLevelsAreReadOrSaidAndAPreviewHasTheOverlayUp() {
        for thisMac in [false, true] {
            let platform = HelperControllerTests.TestPlatform()
            platform.thisMac = thisMac
            platform.leftOutPID = thisMac ? 101 : nil
            let sent = Sent()
            let c = HelperController(platform: platform, send: { f, _ in sent.add(f); return true }, levelPollSeconds: 0.05)
            c.handle(.text(#"{"type":"service.hello","v":1}"#))
            c.handle(.text(#"{"type":"capture.start","session_id":"p","screen":true,"camera":false,"mic":false,"fps":3,"max_dimension":320,"agent_clock_us":0,"preview":true}"#))
            settle(c)
            Thread.sleep(forTimeInterval: 0.3)
            XCTAssertEqual(sent.all.contains { $0.contains("device.levels") }, !thisMac, "this Mac: \(thisMac)")
            XCTAssertEqual(platform.overlay.shown > 0, thisMac, "only this Mac puts an (empty) overlay up in a preview")
            c.linkClosed()
        }
    }

    func testLabIsNotReportedAsAnAppTheTesterWentTo() {
        for leftOut in [Int32?.none, 101] {
            let platform = HelperControllerTests.TestPlatform()     // the synthetic app in front is pid 101
            platform.leftOutPID = leftOut
            let sent = Sent()
            let c = HelperController(platform: platform, send: { f, _ in sent.add(f); return true })
            c.handle(.text(#"{"type":"service.hello","v":1}"#))
            c.handle(.text(#"{"type":"capture.start","session_id":"s","screen":false,"camera":false,"mic":false,"agent_clock_us":0}"#))
            settle(c)
            Thread.sleep(forTimeInterval: 0.6)
            let apps = sent.all.filter { $0.contains("activity.event") && $0.contains("Synthetic App") }
            XCTAssertEqual(apps.isEmpty, leftOut != nil, "left out: \(String(describing: leftOut)), got \(apps.count)")
            c.linkClosed()
        }
    }
}

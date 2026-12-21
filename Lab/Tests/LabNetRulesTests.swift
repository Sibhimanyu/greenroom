import AppKit
import XCTest

/// R34 to R40: the pure decisions of the real agent connection.
final class LabNetRulesTests: XCTestCase {
    // MARK: Fingerprints

    func testFingerprintIsSHA256LowercaseHexWithoutColons() {
        // SHA-256 of the empty string.
        XCTAssertEqual(LabFingerprint.sha256Hex(der: Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertTrue(LabFingerprint.isValid(LabFingerprint.sha256Hex(der: Data([1, 2, 3]))))
        XCTAssertFalse(LabFingerprint.isValid("E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855"))
        XCTAssertFalse(LabFingerprint.isValid("abc"))
        XCTAssertFalse(LabFingerprint.isValid(String(repeating: "g", count: 64)))
    }

    func testFingerprintComparisonIgnoresCaseOnly() {
        let a = LabFingerprint.sha256Hex(der: Data([9]))
        XCTAssertTrue(LabFingerprint.equal(a, a.uppercased()))
        XCTAssertFalse(LabFingerprint.equal(a, LabFingerprint.sha256Hex(der: Data([10]))))
        XCTAssertFalse(LabFingerprint.equal(a, String(a.dropLast())))
    }

    // MARK: Words

    func testErrorWordsNameTheDeviceAndSayWhatToDo() {
        XCTAssertTrue(LabAgentWords.error(code: "unpaired", message: "", name: "Lab Mac 1").contains("pair it again"))
        XCTAssertTrue(LabAgentWords.error(code: "busy", message: "", name: "Lab Mac 1").contains("Another control room"))
        XCTAssertTrue(LabAgentWords.error(code: "wired_link_missing", message: "", name: "Lab Mac 1").contains("Ethernet"))
        XCTAssertTrue(LabAgentWords.error(code: "bad_profile", message: "delay too big", name: "X").contains("delay too big"))
        XCTAssertTrue(LabAgentWords.error(code: "never_heard_of_it", message: "", name: "X").contains("never_heard_of_it"))
    }

    func testAWiredLinkDownRefusesBecauseResultsWouldNotBeValid() {
        XCTAssertTrue(LabAgentWords.wiredDown(name: "Lab Mac 1").contains("would not be valid"))
    }

    func testLostSourcesSayWhichPermission() {
        XCTAssertTrue(LabAgentWords.sourceLost(device: "screen", reason: "denied", name: "A").contains("Screen Recording"))
        XCTAssertTrue(LabAgentWords.sourceLost(device: "camera", reason: "denied", name: "A").contains("Camera"))
        XCTAssertTrue(LabAgentWords.sourceLost(device: "mic", reason: "denied", name: "A").contains("Microphone"))
        XCTAssertTrue(LabAgentWords.controlDenied(reason: "accessibility_not_granted", name: "A").contains("Accessibility"))
    }

    func testPairFailuresBecomeTheSheetsVerdicts() {
        XCTAssertEqual(LabPairWords.verdict(reason: "wrong_code", triesLeft: 2), .wrong(triesLeft: 2))
        XCTAssertEqual(LabPairWords.verdict(reason: "wrong_code", triesLeft: 0), .windowClosed)
        XCTAssertEqual(LabPairWords.verdict(reason: "window_closed", triesLeft: 0), .windowClosed)
        XCTAssertEqual(LabPairWords.verdict(reason: "expired", triesLeft: 0), .windowExpired)
        XCTAssertEqual(LabPairWords.verdict(reason: "busy", triesLeft: 3), .busy)
        if case .failed = LabPairWords.verdict(.notTrusted) {} else { XCTFail("a man in the middle is a failure") }
        XCTAssertNotNil(LabPairingRules.message(for: .busy))
        XCTAssertEqual(LabPairingRules.message(for: .wrong(triesLeft: 1)), "That code did not match. One try left.")
    }

    // MARK: Marks

    private func stroke(_ tool: String = "pen", n: Int = 3, at x: Double = 0.1) -> LabMarkRecord {
        LabMarkRecord(tool: tool, color: "#FF3B30", points: (0..<n).map { [x + Double($0) * 0.01, 0.5] })
    }

    func testAStrokeIsBeginPointsEnd() {
        var wire = LabMarkWire()
        let a = stroke(n: 3)
        let partial = LabMarkRecord(tool: "pen", color: a.color, points: Array(a.points.prefix(1)))
        var m = wire.messages(to: LabMarkRules.State(marks: [], inProgress: partial))
        XCTAssertEqual(m, [.markBegin(id: "m1", tool: .pen, color: "#FF3B30", points: [UnitPoint(x: 0.1, y: 0.5)])])
        m = wire.messages(to: LabMarkRules.State(marks: [], inProgress: a))
        XCTAssertEqual(m, [.markPoints(id: "m1", points: LabMarkWire.points(Array(a.points.dropFirst())))])
        m = wire.messages(to: LabMarkRules.State(marks: [a], inProgress: nil))
        XCTAssertEqual(m, [.markEnd(id: "m1")])
    }

    func testRubbingOutOneStrokeErasesItByIDAndClearingClears() {
        var wire = LabMarkWire()
        let a = stroke(at: 0.1), b = stroke(at: 0.5)
        _ = wire.messages(to: LabMarkRules.State(marks: [a, b], inProgress: nil))
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [a], inProgress: nil)), [.markErase(id: "m2")])
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [], inProgress: nil)), [.markClear])
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [], inProgress: nil)), [])
    }

    func testAMovedStrokeIsErasedAndDrawnAgain() {
        var wire = LabMarkWire()
        let a = stroke(at: 0.1), moved = stroke(at: 0.3)
        _ = wire.messages(to: LabMarkRules.State(marks: [a], inProgress: nil))
        let m = wire.messages(to: LabMarkRules.State(marks: [moved], inProgress: nil))
        XCTAssertEqual(m.first, .markErase(id: "m1"))
        XCTAssertEqual(m.last, .markEnd(id: "m2"))
    }

    func testThePointerIsAFollowingDotThatEndsWithoutLeavingAMark() {
        var wire = LabMarkWire()
        let dot = stroke("pointer", n: 2)
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [], inProgress: dot)).first, .markBegin(id: "m1", tool: .pointer, color: "#FF3B30", points: LabMarkWire.points(dot.points)))
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [], inProgress: nil)), [.markEnd(id: "m1")])
    }

    func testTheEraserIsNeverStreamedOnlyItsResult() {
        var wire = LabMarkWire()
        let a = stroke()
        _ = wire.messages(to: LabMarkRules.State(marks: [a], inProgress: nil))
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [a], inProgress: stroke("eraser", n: 2))), [])
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [], inProgress: nil)), [.markClear])
    }

    func testALongStrokeIsSentInPiecesTheAgentTakes() {
        var wire = LabMarkWire()
        let long = stroke(n: 2500)
        let m = wire.messages(to: LabMarkRules.State(marks: [long], inProgress: nil))
        XCTAssertEqual(m.count, 4, "begin (1000), points (1000), points (500), end")
        for message in m {
            switch message {
            case .markBegin(_, _, _, let p), .markPoints(_, let p): XCTAssertLessThanOrEqual(p.count, 4096)
            default: break
            }
        }
    }

    func testPointsAreHeldInsideZeroToOne() {
        let p = LabMarkWire.points([[-0.5, 2], [0.25, 0.75], [0.5]])
        XCTAssertEqual(p, [UnitPoint(x: 0, y: 1), UnitPoint(x: 0.25, y: 0.75)])
    }

    func testResyncDrawsEverythingAgainAfterTheOverlayWasLost() {
        var wire = LabMarkWire()
        let a = stroke(at: 0.1), b = stroke(at: 0.5)
        _ = wire.messages(to: LabMarkRules.State(marks: [a, b], inProgress: nil))
        let m = wire.resync()
        XCTAssertEqual(m.first, .markClear)
        XCTAssertEqual(m.count, 1 + 2 * 2)
        // The ids are fresh and the device now has them: erasing the second works.
        XCTAssertEqual(wire.messages(to: LabMarkRules.State(marks: [a], inProgress: nil)), [.markErase(id: "m4")])
    }

    func testUnknownToolsDrawAsPen() { XCTAssertEqual(LabMarkWire.tool("laser"), .pen) }

    // MARK: Reconnecting

    func testReconnectBacksOffToFiveSeconds() {
        XCTAssertEqual((0..<6).map(LabReconnectRules.delay), [0.5, 1, 2, 4, 5, 5])
        XCTAssertEqual(LabReconnectRules.delay(attempt: 1000), 5)
        XCTAssertFalse(LabReconnectRules.shouldRetry(afterErrorCode: "unpaired"))
        XCTAssertFalse(LabReconnectRules.shouldRetry(afterErrorCode: "version"))
        XCTAssertTrue(LabReconnectRules.shouldRetry(afterErrorCode: "silent"))
        XCTAssertTrue(LabReconnectRules.shouldRetry(afterErrorCode: "busy"))
    }

    // MARK: Interfaces

    func testTheLabInterfaceIsTheFirstWiredEthernetUnlessTheSavedOneIsThere() {
        let en0 = LabInterfaceInfo(name: "en0", kind: .wifi), en5 = LabInterfaceInfo(name: "en5", kind: .wired)
        let en10 = LabInterfaceInfo(name: "en10", kind: .wired), lo = LabInterfaceInfo(name: "lo0", kind: .loopback)
        XCTAssertEqual(LabInterfaceRules.pick(saved: nil, available: [en0, en10, en5], allowLoopback: false), en5, "en5 sorts before en10")
        XCTAssertEqual(LabInterfaceRules.pick(saved: "en10", available: [en0, en10, en5], allowLoopback: false), en10)
        XCTAssertEqual(LabInterfaceRules.pick(saved: "en7", available: [en0, en5], allowLoopback: false), en5, "a saved interface that is gone falls back")
        XCTAssertNil(LabInterfaceRules.pick(saved: nil, available: [en0, lo], allowLoopback: false), "Wi-Fi is never the lab network by default, loopback only in DEBUG")
        XCTAssertEqual(LabInterfaceRules.pick(saved: nil, available: [en0, lo], allowLoopback: true), lo)
        XCTAssertNil(LabInterfaceRules.pick(saved: "lo0", available: [lo], allowLoopback: false))
        XCTAssertTrue(LabInterfaceRules.sentence(picked: nil).contains("No wired network"))
        XCTAssertEqual(LabInterfaceRules.sentence(picked: en5), "Lab network: en5 \u{00B7} Ethernet")
    }

    // MARK: Discovery

    func testTheBonjourRecordIsIdNameAndVersionOne() {
        let ok = LabDiscoveryRules.parse(txt: ["id": "913276a17af9ae91", "name": " Lab Mac 1 ", "v": "1"])
        XCTAssertEqual(ok, LabDiscoveredDevice(id: "913276a17af9ae91", name: "Lab Mac 1"))
        XCTAssertNil(LabDiscoveryRules.parse(txt: ["id": "913276a17af9ae91", "name": "x", "v": "2"]))
        XCTAssertNil(LabDiscoveryRules.parse(txt: ["id": "short", "name": "x", "v": "1"]))
        XCTAssertNil(LabDiscoveryRules.parse(txt: ["id": "913276A17AF9AE91", "name": "x", "v": "1"]), "ids are lowercase hex")
        XCTAssertEqual(LabDiscoveryRules.parse(txt: ["id": "913276a17af9ae91", "v": "1"])?.name, "Lab device")
        XCTAssertEqual(LabDiscoveryRules.parse(txt: ["id": "913276a17af9ae91", "name": String(repeating: "n", count: 90), "v": "1"])?.name.count, 60)
        XCTAssertEqual(LabDiscoveryRules.serviceType, "_greenroomlab._tcp")
    }

    // MARK: Take control input

    func testAPointOverThePictureIsZeroToOneOnTheDevice() throws {
        let rect = CGRect(x: 10, y: 20, width: 200, height: 100)
        let mid = try XCTUnwrap(LabControlInputRules.unit(CGPoint(x: 110, y: 70), in: rect))
        XCTAssertEqual(mid.x, 0.5, accuracy: 1e-9); XCTAssertEqual(mid.y, 0.5, accuracy: 1e-9)
        let corner = try XCTUnwrap(LabControlInputRules.unit(CGPoint(x: 1000, y: -50), in: rect))
        XCTAssertEqual(corner.x, 1); XCTAssertEqual(corner.y, 0)
        XCTAssertNil(LabControlInputRules.unit(.zero, in: .zero))
    }

    func testKeysUseTheHelpersNamesAndTheModifierBitsMatchAppKit() {
        XCTAssertEqual(LabControlInputRules.keyName(code: 36), "Return")
        XCTAssertEqual(LabControlInputRules.keyName(code: 0), "a")
        XCTAssertEqual(LabControlInputRules.keyName(code: 123), "ArrowLeft")
        XCTAssertNil(LabControlInputRules.keyName(code: 255))
        let flags: NSEvent.ModifierFlags = [.command, .shift]
        XCTAssertEqual(LabControlInputRules.modifiers(rawFlags: flags.rawValue), ["shift", "command"])
        XCTAssertEqual(LabControlInputRules.modifiers(rawFlags: NSEvent.ModifierFlags.option.rawValue), ["alt"])
        XCTAssertEqual(LabControlInputRules.modifiers(rawFlags: NSEvent.ModifierFlags.control.rawValue), ["control"])
    }

    func testOnlyAPlainEscapeGivesControlBack() {
        XCTAssertTrue(LabControlInputRules.releases(keyCode: 53, modifiers: []))
        XCTAssertFalse(LabControlInputRules.releases(keyCode: 53, modifiers: ["shift"]))
        XCTAssertFalse(LabControlInputRules.releases(keyCode: 36, modifiers: []))
    }

    func testMouseMovesAreThrottledToSixtyPerSecond() {
        var t = LabControlInputRules.throttle()
        XCTAssertTrue(t.accept(t: 0, x: 0.1, y: 0.1))
        XCTAssertFalse(t.accept(t: 0.005, x: 0.5, y: 0.5), "too soon")
        XCTAssertFalse(t.accept(t: 0.05, x: 0.1, y: 0.1), "not moved")
        XCTAssertTrue(t.accept(t: 0.05, x: 0.2, y: 0.2))
    }

    func testScrollLinesAreSignedForTheWire() {
        XCTAssertEqual(LabControlInputRules.scrollLines(deltaX: 0, deltaY: 3, precise: false).dy, -3)
        XCTAssertEqual(LabControlInputRules.scrollLines(deltaX: 20, deltaY: 0, precise: true).dx, -2)
    }

    func testTesterKeysReadLikeTheFakeDevicesDo() {
        XCTAssertEqual(LabInputWords.keyDisplay(key: "a", modifiers: ["command"]), "\u{2318}A")
        XCTAssertEqual(LabInputWords.keyDisplay(key: "Return", modifiers: []), "\u{21A9}")
        XCTAssertEqual(LabInputWords.keyDisplay(key: "F5", modifiers: ["shift", "command"]), "\u{21E7}\u{2318}F5")
        XCTAssertEqual(LabInputWords.system(os: "macos"), "macOS")
    }

    func testControlInputBecomesTheHelperMessages() {
        XCTAssertEqual(LabControlInput.button(x: 0.5, y: 0.25, button: .left, action: .click).message, .controlClick(x: 0.5, y: 0.25, button: .left, action: .click))
        XCTAssertEqual(LabControlInput.key(name: "Return", down: true, modifiers: ["shift"]).message, .controlKey(key: "Return", down: true, modifiers: ["shift"]))
        XCTAssertEqual(LabControlInput.scroll(x: 0.5, y: 0.5, dx: 0, dy: -3).message, .controlScroll(x: 0.5, y: 0.5, dx: 0, dy: -3))
    }
}

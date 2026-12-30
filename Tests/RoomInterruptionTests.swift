//
//  RoomInterruptionTests.swift
//  Greenroom Rooms
//
//  What an open room does when the Mac is interrupted (plans/rooms/INTERRUPTIONS.md): the parts that can be
//  tried with no device, no sleep and no real clock change.
//

import AVFoundation
import XCTest

final class RoomInterruptionTests: XCTestCase {
    func testTheSoundClockRunsOnTheMacsOwnSeconds() {
        XCTAssertEqual(GuestLinkRules.nextBeat(after: 100, now: 100), 100.01, accuracy: 1e-9)
        // Behind by much (the Mac was busy): the missed blocks are skipped, not played in a burst.
        XCTAssertEqual(GuestLinkRules.nextBeat(after: 100, now: 160), 159.9, accuracy: 1e-9)
        // Never held: the next beat is never more than one block ahead of one that was due.
        XCTAssertLessThanOrEqual(GuestLinkRules.nextBeat(after: 100, now: 99.99) - 99.99, 0.02 + 1e-9)
    }

    /// The clock on the wall can be set back; nothing that paces or drops a guest may read it.
    func testNoGuestClockReadsTheWall() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let sound = try String(contentsOf: root.appendingPathComponent("App/GuestLink/GuestSound.swift"), encoding: .utf8)
        let device = try String(contentsOf: root.appendingPathComponent("App/GuestLink/GuestAudioDevice.swift"), encoding: .utf8)
        XCTAssertFalse(sound.contains("Date()"))
        XCTAssertFalse(device.contains("Date()"))
    }

    /// A camera that failed is not left dead because the clock was set back since the last try.
    func testCameraRecoveryDoesNotReadTheWall() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let camera = try String(contentsOf: root.appendingPathComponent("App/Stage/CutoutPublisher.swift"), encoding: .utf8)
        XCTAssertTrue(camera.contains("let now = ProcessInfo.processInfo.systemUptime\n        if dead.isEmpty, now - lastRecoveryAt < 1"))
    }

    func testAStoppedEngineIsStartedAgain() {
        let engine = NSObject()
        var running = false, restarts = 0
        let done = expectation(description: "restarted")
        let keeper = GuestEngineKeeper(watching: engine, delay: 0.01, running: { running }, restart: {
            restarts += 1
            // The new device is not ready the first time.
            if restarts == 2 { running = true; done.fulfill() }
        })
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        wait(for: [done], timeout: 2)
        XCTAssertEqual(restarts, 2)
        withExtendedLifetime(keeper) {}
    }

    func testARunningEngineIsLeftAloneAndAGoneOneIsForgotten() {
        let engine = NSObject()
        var restarts = 0
        var keeper: GuestEngineKeeper? = GuestEngineKeeper(watching: engine, delay: 0.01, running: { true },
                                                           restart: { restarts += 1 })
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        settle()
        XCTAssertNotNil(keeper)
        keeper = nil
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        settle()
        XCTAssertEqual(restarts, 0)
    }

    func testAnEngineThatWillNotStartIsNotTriedForEver() {
        let engine = NSObject()
        var restarts = 0
        let keeper = GuestEngineKeeper(watching: engine, delay: 0.01, running: { false }, restart: { restarts += 1 })
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        settle(0.5)
        XCTAssertEqual(restarts, GuestEngineKeeper.tries)
        withExtendedLifetime(keeper) {}
    }

    func testARoomStaysAwakeOnlyForSomebody() {
        XCTAssertFalse(RoomAwake.wanted(open: true, someoneHere: false, sharing: false, pictureOnAScreen: false))
        XCTAssertTrue(RoomAwake.wanted(open: true, someoneHere: true, sharing: false, pictureOnAScreen: false))
        XCTAssertTrue(RoomAwake.wanted(open: true, someoneHere: false, sharing: true, pictureOnAScreen: false))
        XCTAssertTrue(RoomAwake.wanted(open: true, someoneHere: false, sharing: false, pictureOnAScreen: true))
        XCTAssertFalse(RoomAwake.wanted(open: false, someoneHere: true, sharing: true, pictureOnAScreen: true))
    }

    func testTheBatteryLineComesBackAfterAPullAndStaysAwayAfterOK() {
        var battery = RoomBattery()
        XCTAssertNil(battery.line(recording: true, onBattery: true, percent: 11))
        XCTAssertNil(battery.line(recording: true, onBattery: false, percent: 4))
        XCTAssertNil(battery.line(recording: true, onBattery: true, percent: nil))
        XCTAssertNil(battery.line(recording: false, onBattery: true, percent: 4))
        XCTAssertEqual(battery.line(recording: true, onBattery: true, percent: 9),
                       "Battery at 9%. Plug in to keep recording.")
        XCTAssertEqual(battery.line(recording: true, onBattery: true, percent: 8),
                       "Battery at 8%. Plug in to keep recording.")
        // Plugged in: gone. The charger pulled again in the same recording: said again.
        XCTAssertNil(battery.line(recording: true, onBattery: false, percent: 8))
        XCTAssertNotNil(battery.line(recording: true, onBattery: true, percent: 7))
        // OK silences it for this recording, through a plug and a pull.
        battery.putAway()
        XCTAssertNil(battery.line(recording: true, onBattery: true, percent: 6))
        XCTAssertNil(battery.line(recording: true, onBattery: false, percent: 6))
        XCTAssertNil(battery.line(recording: true, onBattery: true, percent: 5))
        // The next recording says it again.
        XCTAssertNil(battery.line(recording: false, onBattery: true, percent: 5))
        XCTAssertNotNil(battery.line(recording: true, onBattery: true, percent: 5))
    }

    func testTheBatteryLineTakesItsPlaceAmongTheWarnings() {
        func line(_ kind: RoomProblem.Kind, _ text: String) -> RoomProblem { RoomProblem(kind: kind, text: text, button: "OK") }
        var lines = RoomLines()
        lines.battery = line(.batteryLow, "battery")
        lines.guests = line(.guestLost, "guests")
        lines.nearlyFull = line(.diskNearlyFull, "full")
        XCTAssertEqual(lines.ordered.map(\.text), ["full", "battery", "guests"])
        XCTAssertEqual(RoomLines.dismissal(of: line(.batteryLow, "battery"), stopped: nil, folder: nil, wake: nil), .battery)
    }

    private func settle(_ seconds: TimeInterval = 0.2) {
        let waited = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
        wait(for: [waited], timeout: seconds + 2)
    }
}

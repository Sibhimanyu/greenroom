import XCTest

final class RoomEnergyLogTests: XCTestCase {
    private var time = 0.0
    private var cpu = 0.0
    private var reads = 0
    private var lines: [String] = []

    private func made() -> RoomEnergyLog {
        RoomEnergyLog(now: { [unowned self] in time },
                      read: { [unowned self] in
                          reads += 1
                          return RoomEnergySample(app: RoomEnergyUse(cpu: cpu, joules: cpu * 2, wakeups: cpu * 100),
                                                  helpers: ["caphost": RoomEnergyUse(cpu: cpu / 10)])
                      },
                      log: { [unowned self] in lines.append($0) })
    }

    func testAChangeAfterAMinuteWritesTheStretchThatEnded() {
        let log = made()
        log.note(RoomEnergyState())
        time = 120; cpu = 12
        log.note(RoomEnergyState(room: true, call: true, recording: true))
        XCTAssertEqual(lines, ["Energy: room list, window front, 2.0 min: 0.20 W, 10.0% of one processor, 10 wakeups/s. "
            + "Helpers: caphost 1.0% of one processor, 0 wakeups/s"])
    }

    func testTheLineSaysWhoseThreadsAreAliveAndWhatEachLotUsed() {
        let one = { (id: UInt32, name: String, seconds: Double) in RoomThreadCost.Used(thread: id, name: name, seconds: seconds) }
        let before = RoomEnergySample(threads: [one(1, "main", 1), one(2, "meeting client (util)", 4)])
        let after = RoomEnergySample(threads: [one(1, "main", 1), one(2, "meeting client (util)", 10),
                                               one(3, "meeting client (util)", 0), one(4, "WebRTC", 0.06)])
        XCTAssertTrue(RoomEnergyLog.line("room list", 600, before, after)
            .hasSuffix(". Threads 4: meeting client (util) 2 (1.0%), WebRTC 1, main 1"),
                      RoomEnergyLog.line("room list", 600, before, after))
    }

    func testAShortStretchGetsNoLineAndIsNotCountedInTheNext() {
        let log = made()
        log.note(RoomEnergyState())
        time = 30; cpu = 30
        log.note(RoomEnergyState(window: .hidden))
        XCTAssertEqual(lines, [])
        time = 130; cpu = 31
        log.note(RoomEnergyState())
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("Energy: room list, window hidden, 1.7 min: 0.02 W, 1.0%"), lines[0])
    }

    func testAStateThatGoesOnIsWrittenEveryTenMinutes() {
        let log = made()
        log.note(RoomEnergyState(room: true))
        for second in stride(from: 2.0, through: 1300, by: 2) { time = second; log.tick() }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("Energy: room open, window front, 10.0 min") })
    }

    func testToldTheSameThingAndTickedEarlyItReadsNothing() {
        let log = made()
        log.note(RoomEnergyState())
        for second in 1...500 { time = Double(second); log.note(RoomEnergyState()); log.tick() }
        XCTAssertEqual(reads, 1)
    }

    func testTheCountersOfThisProcessAreThere() {
        let mine = RoomEnergyReading.sample().app
        XCTAssertGreaterThan(mine.cpu, 0)
    }

    func testAThreadIsNamedAfterTheOutermostLibraryOfOurs() {
        let main = "/A/Rooms.app/Contents/MacOS/Rooms"
        let zoom = "/A/Rooms.app/Contents/Frameworks/util.framework/Versions/A/util"
        let base = ["/usr/lib/system/libsystem_kernel.dylib", "/usr/lib/system/libsystem_pthread.dylib"]
        func name(_ images: [String]) -> String { RoomThreadOwner.name(images: images, main: main).name }
        XCTAssertEqual(name([base[0], zoom, base[1]]), "meeting client (util)")
        XCTAssertTrue(RoomThreadOwner.name(images: [zoom], main: main).lasting)
        XCTAssertEqual(name([base[0], main, base[1]]), "ours")
        XCTAssertEqual(name(["/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox", base[1]]), "video coding")
        XCTAssertEqual(name(base), "system")
    }

    func testAThreadOfOurOwnProcessIsRead() {
        let done = DispatchSemaphore(value: 0), up = DispatchSemaphore(value: 0)
        var port: thread_act_t = 0
        let thread = Thread { port = mach_thread_self(); up.signal(); done.wait() }
        thread.start()
        up.wait()
        XCTAssertFalse(RoomThreadOwner.of(port).isEmpty)
        done.signal()
    }
}

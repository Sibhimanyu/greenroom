import XCTest

/// Spec: docs/specs/crash-reports.md R2. The fixture is synthetic, in the shape of
/// the .ips files macOS writes (a header line, then the body); no real report is kept.
final class CrashIPSTests: XCTestCase {
    static let header = #"{"app_name":"Greenroom","timestamp":"2026-11-26 01:34:24.00 +0530","app_version":"1.9.2","build_version":"49","bundleID":"com.example.greenroom","bug_type":"309"}"#

    static func body(pid: Int = 70702, captured: String = "2026-11-26 01:34:16.7378 +0530",
                     launched: String = "2026-11-26 01:32:16.3707 +0530", withExceptionBacktrace: Bool = false) -> String {
        let frames = (0..<20).map { i in
            i == 0 ? #"{"imageOffset":38480,"symbol":"__pthread_kill","symbolLocation":8,"imageIndex":0}"#
                   : #"{"imageOffset":\#(1000 + i),"imageIndex":1}"#
        }.joined(separator: ",")
        let thrown = withExceptionBacktrace
            ? #","lastExceptionBacktrace":[{"imageOffset":99932,"symbol":"objc_exception_throw","symbolLocation":88,"imageIndex":0},{"imageOffset":5,"symbol":"-[NSBundle _initUniqueWithURL:]","symbolLocation":0,"imageIndex":0}]"#
            : ""
        return #"""
        {"pid":\#(pid),"captureTime":"\#(captured)","procLaunch":"\#(launched)","procName":"Greenroom",
        "exception":{"type":"EXC_CRASH","signal":"SIGABRT","codes":"0x0, 0x0"},
        "termination":{"indicator":"Abort trap: 6","namespace":"SIGNAL","code":6},
        "asi":{"libsystem_c.dylib":["abort() called"]},
        "faultingThread":0,
        "threads":[{"triggered":true,"id":1,"queue":"com.apple.main-thread","frames":[\#(frames)]}],
        "usedImages":[{"name":"libsystem_kernel.dylib","uuid":"aaaa","path":"/usr/lib/system/libsystem_kernel.dylib"},{"name":"Greenroom","uuid":"BUILD-UUID-1","path":"/Applications/Greenroom.app/Contents/MacOS/Greenroom"}]\#(thrown)}
        """#
    }

    static func file(pid: Int = 70702, captured: String = "2026-11-26 01:34:16.7378 +0530", launched: String = "2026-11-26 01:32:16.3707 +0530",
                     withExceptionBacktrace: Bool = false) -> String {
        header + "\n" + body(pid: pid, captured: captured, launched: launched, withExceptionBacktrace: withExceptionBacktrace)
    }

    // Spec: crash-reports R2
    func testReadsTheExceptionSignalAndMessage() throws {
        let d = try XCTUnwrap(CrashIPS.parse(Self.file()))
        XCTAssertEqual(d.exceptionType, "EXC_CRASH")
        XCTAssertEqual(d.signal, "SIGABRT")
        XCTAssertEqual(d.termination, "Abort trap: 6")
        XCTAssertEqual(d.abortMessages, ["abort() called"])
        XCTAssertEqual(d.appVersion, "1.9.2")
        XCTAssertEqual(d.build, "49")
        XCTAssertEqual(d.pid, 70702)
        XCTAssertEqual(d.crashedThread, "com.apple.main-thread")
        XCTAssertEqual(d.appImageUUID, "BUILD-UUID-1")
    }

    // Spec: crash-reports R2
    func testKeepsTheTopFifteenFramesWithSymbolsOrOffsets() throws {
        let d = try XCTUnwrap(CrashIPS.parse(Self.file()))
        XCTAssertEqual(d.frames.count, 15)
        XCTAssertEqual(d.frames[0], "0  libsystem_kernel.dylib  __pthread_kill + 8")
        XCTAssertEqual(d.frames[1], "1  Greenroom  +1001")
    }

    // Spec: crash-reports R2
    func testReadsWhereAnExceptionWasThrownWhenPresent() throws {
        let d = try XCTUnwrap(CrashIPS.parse(Self.file(withExceptionBacktrace: true)))
        XCTAssertEqual(d.exceptionFrames.count, 2)
        XCTAssertEqual(d.exceptionFrames[1], "1  libsystem_kernel.dylib  -[NSBundle _initUniqueWithURL:] + 0")
        XCTAssertTrue(try XCTUnwrap(CrashIPS.parse(Self.file())).exceptionFrames.isEmpty)
    }

    // Spec: crash-reports R2
    func testTimesAreParsedWithTheirZone() throws {
        let d = try XCTUnwrap(CrashIPS.parse(Self.file()))
        // 01:34:16.7378 +0530 is 20:04:16 UTC the day before.
        XCTAssertEqual(d.capturedAt?.timeIntervalSince1970 ?? 0, 1_795_637_056.7, accuracy: 1.0)
        XCTAssertEqual(CrashIPS.parseDate("2026-11-26 01:34:24.00 +0530")?.timeIntervalSince1970 ?? 0, 1_795_637_064, accuracy: 1.0)
        XCTAssertNil(CrashIPS.parseDate("yesterday"))
    }

    // Spec: crash-reports R2
    func testGarbageIsNotAReport() {
        XCTAssertNil(CrashIPS.parse("not json at all"))
        XCTAssertNil(CrashIPS.parse(""))
    }

    private func run(pid: Int32 = 70702, launched: Date) -> RunMarker {
        RunMarker(launchedAt: launched, lastAlive: launched.addingTimeInterval(100), version: "1.9.2", build: "49", pid: pid, os: "macOS 27")
    }

    // Spec: crash-reports R2
    func testPickPrefersTheRunsOwnProcess() throws {
        let launched = try XCTUnwrap(CrashIPS.parseDate("2026-11-26 01:32:16.3707 +0530"))
        let other = Self.file(pid: 5, captured: "2026-11-26 01:36:00.0000 +0530", launched: "2026-11-26 01:32:16.3707 +0530")
        let mine = Self.file(pid: 70702)
        let picked = CrashIPS.pick([("a.ips", other), ("b.ips", mine)], run: run(launched: launched), before: launched.addingTimeInterval(3600))
        XCTAssertEqual(picked?.pid, 70702)
    }

    // Spec: crash-reports R2
    func testPickTakesTheNewestAfterTheRunBeganWhenNoProcessMatches() throws {
        let launched = try XCTUnwrap(CrashIPS.parseDate("2026-11-26 01:32:16.3707 +0530"))
        let older = Self.file(pid: 1, captured: "2026-11-26 01:33:00.0000 +0530")
        let newer = Self.file(pid: 2, captured: "2026-11-26 01:35:00.0000 +0530")
        let picked = CrashIPS.pick([("a", older), ("b", newer)], run: run(pid: 99, launched: launched), before: launched.addingTimeInterval(3600))
        XCTAssertEqual(picked?.pid, 2)
    }

    // Spec: crash-reports R2
    func testPickIgnoresReportsFromBeforeTheRunOrAfterThisLaunch() throws {
        let launched = try XCTUnwrap(CrashIPS.parseDate("2026-11-26 01:32:16.3707 +0530"))
        let before = Self.file(pid: 1, captured: "2026-11-25 23:00:00.0000 +0530")
        let after = Self.file(pid: 2, captured: "2026-11-26 05:00:00.0000 +0530")
        XCTAssertNil(CrashIPS.pick([("a", before), ("b", after)], run: run(pid: 99, launched: launched), before: launched.addingTimeInterval(3600)))
        XCTAssertNil(CrashIPS.pick([], run: run(launched: launched), before: launched.addingTimeInterval(3600)))
    }
}

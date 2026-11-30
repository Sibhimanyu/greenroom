import XCTest

/// Spec: docs/specs/crash-reports.md R1.
final class LogSeverityRulesTests: XCTestCase {
    private func sev(_ s: String) -> LogSeverity { LogSeverityRules.severity(of: s) }

    // Spec: crash-reports R1
    func testFailuresAreProblems() {
        for line in [
            "Failed: That meeting is hosted on another Zoom account.",
            "Pre-flight: ending stale meeting 123 FAILED",
            "Recording failed: disk full",
            "Couldn\u{2019}t switch the meeting to \u{201C}Mic\u{201D}",
            "Meeting video: view 3 refused, wait over (dataType=0)",
            "WARNING: the SDK let go of our video source",
            "Meeting join timed out after 120 s",
            "A separate voice file did not close cleanly",
            "Meeting status: Failed (error 12, end reason 0)",
            "Sent a crash report to nobody",
        ] { XCTAssertEqual(sev(line), .problem, line) }
    }

    // Spec: crash-reports R1
    func testOrdinaryLinesAreInfo() {
        for line in [
            "Meeting is live \u{2014} you\u{2019}re hosting from Greenroom.",
            "Screen: First frame: whole screen, 1662\u{00D7}1080.",
            "Meeting video: 640x480: 25.0 fps achieved (asked for 25), 0.8 ms per frame on average, 1.8 ms worst.",
            "Meeting audio: off: unsubscribed (ZoomSDKError_Success).",
            "Recording stopped: 6084 frames over 203 s. No frames were dropped. Saved 2 separate voices.",
            "Meeting status: InMeeting (error 101, end reason 0)",
            "Admitted everyone waiting",
        ] { XCTAssertEqual(sev(line), .info, line) }
    }

    // Spec: crash-reports R1
    func testAnUnusualStatusPairIsStillNews() {
        XCTAssertEqual(sev("Meeting status: Ended (error 3017, end reason 5)"), .problem)
    }
}

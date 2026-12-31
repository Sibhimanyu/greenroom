import XCTest

/// Spec: docs/specs/crash-reports.md R3.
final class LogRedactionTests: XCTestCase {
    private func r(_ s: String) -> String { LogRedaction.redact(s) }
    private let t = "2026-11-29T15:39:46.205Z "

    // Spec: crash-reports R3
    func testNothingPrivateIsUnchanged() {
        for line in [
            t + "Meeting video: 640x480: 25.0 fps achieved (asked for 25), 0.8 ms per frame on average.",
            t + "Meeting status: InMeeting (error 101, end reason 0)",
            t + "Admitted everyone waiting",
            t + "Recording stopped: 6084 frames over 203 s. No frames were dropped.",
            t + "Audio probe: A @5s: mixed callbacks 500, 48000 Hz, 2 ch, one-way users 1 [user 16778240: 500 callbacks]",
        ] { XCTAssertEqual(r(line), line) }
    }

    // Spec: crash-reports R3
    func testParticipantNamesGoFromTheAppsSentences() {
        XCTAssertEqual(r(t + "Sibhi -8A is waiting to join."), t + "[name] is waiting to join.")
        XCTAssertEqual(r(t + "Sent Ana Ruiz back to the waiting room"), t + "Sent [name] back to the waiting room")
        XCTAssertEqual(r(t + "request from Ana Ruiz user=16778240 id=3"), t + "request from [name] user=16778240 id=3")
        XCTAssertEqual(r(t + "deny Ana Ruiz user=16778240: ok"), t + "deny [name] user=16778240: ok")
        XCTAssertEqual(r(t + "Spotlight student: Ana Ruiz"), t + "Spotlight student: [name]")
        XCTAssertEqual(r(t + "Created Physics 101. Invite link copied."), t + "Created [name]. Invite link copied.")
        XCTAssertEqual(r(t + "Deleted Physics 101."), t + "Deleted [name].")
        XCTAssertEqual(r(t + "Layout has view windows: Gallery, Ana Ruiz."), t + "Layout has view windows: [\u{2026}]")
        XCTAssertEqual(r(t + "Workspace has view windows: Gallery, Ana Ruiz."), t + "Workspace has view windows: [\u{2026}]")
        XCTAssertEqual(r(t + "Admitted Ana Ruiz."), t + "Admitted [name].")
    }

    // Spec: crash-reports R3
    func testQuotedTitlesGo() {
        XCTAssertEqual(r(t + "Selected \u{201C}Weekly sync with Ana\u{201D} (82345678901)."),
                       t + "Selected \u{201C}\u{2026}\u{201D} ([meeting id]).")
        XCTAssertEqual(r(t + "Screen: Screen wanted: window com.zoho.cliq \u{201C}(9) a.b@corp.com\u{201D}, display automatic (round 1)."),
                       t + "Screen: Screen wanted: window com.zoho.cliq \u{201C}\u{2026}\u{201D}, display automatic (round 1).")
        XCTAssertEqual(r(t + "Applying \u{201C}My secret layout\u{201D} now\u{2026}"), t + "Applying \u{201C}\u{2026}\u{201D} now\u{2026}")
    }

    // Spec: crash-reports R3
    func testWindowTitlesGo() {
        XCTAssertEqual(r(t + "Screen: Cliq \u{2013} (7) sibhi@corp.com is on another desktop or full screen; following it there."),
                       t + "Screen: [window] is on another desktop or full screen; following it there.")
        XCTAssertEqual(r(t + "no picture from Budget 2027.xlsx \u{2014} macOS isn\u{2019}t drawing it"),
                       t + "no picture from [window] \u{2014} macOS isn\u{2019}t drawing it")
    }

    // Spec: crash-reports R3
    func testEmailsLinksAndPasscodesGo() {
        XCTAssertEqual(r("owner is jo.smith@example.com today"), "owner is [email] today")
        XCTAssertEqual(r("Invite https://zoom.us/j/81234567890?pwd=AbCdEf123 copied"), "Invite [link] copied")
        XCTAssertEqual(r("opened zoommtg://zoom.us/join?confno=81234567890&pwd=xyz"), "opened [link]")
        XCTAssertEqual(r("Passcode: hunter2 set"), "Passcode: [removed] set")
        XCTAssertEqual(r("sent {\"zak\":\"abc.def\"} to the SDK"), "sent {\"zak\":[removed]} to the SDK")
        XCTAssertEqual(r("pwd=abc123 ok"), "pwd=[removed] ok")
    }

    // Spec: crash-reports R3
    func testTokensAndMeetingNumbersGo() {
        XCTAssertEqual(r("Authorization: Bearer abc.def-ghi_123"), "Authorization: [removed]")
        XCTAssertEqual(r("bearer abc123xyz used"), "Bearer [removed] used")
        XCTAssertEqual(r("jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig123 here"), "jwt [token] here")
        XCTAssertEqual(r("key 0123456789abcdef0123456789abcdef0123 here"), "key [token] here")
        XCTAssertEqual(r("ending stale meeting 82345678901 succeeded"), "ending stale meeting [meeting id] succeeded")
    }

    // Spec: crash-reports R3
    func testPathsLoseTheUserAndTheSessionFolder() {
        XCTAssertEqual(r(t + "Recording saved: /Users/sibhi-zstch1643/Documents/Greenroom/Green - 2026-11-29 21-09/2026-11-29 21-09-16.mp4 (1 clip marked)"),
                       t + "Recording saved: /Users/[user]/Documents/Greenroom/[session folder]/2026-11-29 21-09-16.mp4 (1 clip marked)")
        XCTAssertEqual(r("Saved /Users/sam/Documents/Greenroom Rooms/Physics - 2026-11-29 09-00/take.mp4"),
                       "Saved /Users/[user]/Documents/Greenroom Rooms/[session folder]/take.mp4")
        XCTAssertEqual(r("Moved to Trash: Physics - 2026-11-29 09-00/take.mp4"), "Moved to Trash: [session folder]/take.mp4")
    }

    // Spec: crash-reports R3
    func testTheTimeAtTheStartStays() {
        XCTAssertEqual(r("2026-11-29T15:39:46Z Ana is waiting to join."), "2026-11-29T15:39:46Z [name] is waiting to join.")
    }
}

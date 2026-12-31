import XCTest

/// One way to ask: every question's words, its presses' order and colour, and what Return and Escape press.
final class RoomPromptTests: XCTestCase {
    /// As drawn: the words, then g (green), r (red), o (a second thing) or w (the way out). `returns` nil: nothing.
    private let expected: [(id: String, title: String, presses: String, returns: String?)] = [
        ("discard-layout", "Discard changes?", "Discard:r|Cancel:w", "Cancel"),
        ("reset-layouts", "Reset layouts?", "Reset layouts:r|Cancel:w", "Cancel"),
        ("leave-making", "Discard this room?", "Discard:r|Cancel:w", "Cancel"),
        ("leave-changes", "Discard changes?", "Discard:r|Cancel:w", "Cancel"),
        ("questions-off", "Turn questions off?", "Turn off:r|Cancel:w", "Cancel"),
        ("hide-question", "Hide this question?", "Hide:r|Cancel:w", "Cancel"),
        ("delete-feedback", "Delete this feedback?", "Delete:r|Cancel:w", "Cancel"),
        ("withdraw", "Withdraw maya@example.com\u{2019}s invite?", "Withdraw:r|Cancel:w", "Cancel"),
        ("remove-watcher", "Remove maya@example.com?", "Remove:r|Cancel:w", "Cancel"),
        ("remove-person", "Remove Maya?", "Remove:r|Cancel:w", "Cancel"),
        ("remove-device", "Remove Your phone?", "Remove:r|Cancel:w", "Cancel"),
        ("link-personal-on", "Use your personal meeting link?", "Use it:g|Cancel:w", "Use it"),
        ("link-personal-off", "Go back to the room\u{2019}s own link?", "Use the room\u{2019}s link:g|Cancel:w", "Use the room\u{2019}s link"),
        ("personal-busy", "Your personal meeting link is in use", "Use the room\u{2019}s link:g|Not now:w", "Use the room\u{2019}s link"),
        ("personal-unknown", "Your personal meeting link couldn\u{2019}t be checked", "Use the room\u{2019}s link:g|Not now:w", "Use the room\u{2019}s link"),
        ("new-code", "Make a new code?", "New code:r|Cancel:w", "Cancel"),
        ("sign-out", "Sign out of Greenroom?", "Sign out:r|Cancel:w", "Cancel"),
        ("share-off", "Turn off the link?", "Turn off:r|Cancel:w", "Cancel"),
        ("anyone-off", "Turn off the link for anyone?", "Turn off:r|Cancel:w", "Cancel"),
        ("away-link-off", "Turn off the link for anyone?", "Turn off:r|Cancel:w", "Cancel"),
        ("anyone-not-off", "Nothing was deleted", "Delete:r|Cancel:w", "Cancel"),
        ("remove-picture", "Remove this picture?", "Remove picture:r|Cancel:w", "Cancel"),
        ("remove-room-link", "Remove greenroom.onslate.in/book-reading?", "Remove link:r|Cancel:w", "Cancel"),
        ("start-over", "Start over with Maya\u{2019}s room?", "Start over:r|Cancel:w", "Cancel"),
        ("delete-room", "Delete Hall?", "Delete room:r|Cancel:w", "Cancel"),
        ("delete-recording", "Delete this recording?", "Delete:r|Cancel:w", "Cancel"),
        ("delete-shared", "Delete this recording?", "Delete, keep sharing:r|Stop sharing and delete:r|Cancel:w", "Cancel"),
        ("not-deleted", "Nothing was deleted", "Stop sharing and delete:r|Cancel:w", "Cancel"),
        ("close", "End the room?", "End:r|Cancel:w", "Cancel"),
        ("close-recording", "End the room?", "End:r|Cancel:w", "Cancel"),
        ("close-unsaved", "Discard changes?", "End:r|Cancel:w", "Cancel"),
        ("quit-unsaved", "Discard changes?", "Quit:r|Cancel:w", "Cancel"),
        ("close-window", "End the room?", "End:r|Keep it running:o|Cancel:w", "Cancel"),
        ("quit", "End the meeting and quit?", "End meeting and quit:r|Cancel:w", "Cancel"),
        ("quit-recording", "End the meeting and quit?", "End meeting and quit:r|Keep recording:w", "Keep recording"),
        ("new-link", "Make a new link?", "Make a new link:r|Cancel:w", "Cancel"),
        ("start-again", "Start again from the recording?", "Start again:r|Cancel:w", "Cancel"),
        ("stop-adding", "Stop adding it?", "Stop adding:r|Cancel:w", "Cancel"),
        ("end-call", "End the call?", "End call:r|Cancel:w", "Cancel"),
        ("stop", "Stop recording?", "Stop and save:r|Keep recording:w", "Keep recording"),
        ("door", "Maya is here", "Let in:g|Not now:w", "Let in"),
        ("door-helper", "Maya wants to help", "Moderator:g|Operator:g|Not now:w", nil),
        ("slide-show", "The slide show opened in another window.", "Show it:g|Not now:w", "Show it"),
        ("laptop", "Maya is sharing. Show it?", "Show:g|Not now:w", "Show"),
        ("cable", "Maya\u{2019}s laptop has a second display. Show the audience screen on it?",
         "Show it there:g|Not now:w", "Show it there"),
        ("screen", "Show Gallery + chat again?", "Show it:g|Something else:o|Not now:w", "Show it"),
        ("forget-display", "Forget LG TV?", "Forget:r|Cancel:w", "Cancel"),
        ("remove-screen", "Remove Chat screen?", "Remove:r|Cancel:w", "Cancel"),
        ("share-again", "LG TV is back.", "Share again:g|Not now:w", "Share again"),
        ("share", "Share your screen?", "Share:g|Not now:w", "Share"),
        ("share-record", "Share your screen and start recording?", "Start:g|Record without sharing:o|Not now:w", "Start"),
    ]

    private func drawn(_ prompt: RoomPrompt) -> String {
        let letter: [RoomPressKind: String] = [.main: "g", .destructive: "r", .other: "o", .wayOut: "w"]
        return prompt.order.map { "\(prompt.presses[$0].words):\(letter[prompt.presses[$0].kind]!)" }.joined(separator: "|")
    }

    func testEveryQuestionInTheTable() {
        let table = RoomPrompt.table
        XCTAssertEqual(table.map(\.id), expected.map(\.id))
        for (row, want) in zip(table, expected) {
            let prompt = row.prompt
            XCTAssertEqual(prompt.title, want.title, row.id)
            XCTAssertEqual(drawn(prompt), want.presses, row.id)
            XCTAssertEqual(prompt.returns().map { prompt.presses[$0].words }, want.returns, "Return: \(row.id)")
            guard let escape = prompt.escape else { XCTFail("no way out: \(row.id)"); continue }
            XCTAssertEqual(prompt.presses[escape].kind, .wayOut, "Escape: \(row.id)")
            XCTAssertTrue([RoomPrompt.cancel, RoomPrompt.notNow, RoomPrompt.keepRecording].contains(prompt.presses[escape].words),
                          row.id)
            XCTAssertNotEqual(prompt.returns().map { prompt.presses[$0].kind }, .destructive, row.id)
        }
    }

    /// The acts the web asks about too read the same there (`rooms-web.test.js` reads the same file).
    func testTheMacAndTheWebAskOneWay() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/questions/test/rooms-prompts-fixtures.json")
        let shared = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let table = Dictionary(uniqueKeysWithValues: RoomPrompt.table.map { ($0.id, $0.prompt) })
        var walked = 0
        for (id, value) in shared {
            guard let want = value as? [String: Any] else { continue }
            let prompt = try XCTUnwrap(table[id], id)
            XCTAssertEqual(prompt.title, want["title"] as? String, id)
            // The Mac puts how long it has run first.
            XCTAssertTrue(prompt.text.hasSuffix(want["text"] as? String ?? "-") || want["text"] as? String == "", id)
            XCTAssertEqual(prompt.order.map { [prompt.presses[$0].words, prompt.presses[$0].kind.rawValue] },
                           want["presses"] as? [[String]], id)
            walked += 1
        }
        XCTAssertEqual(walked, 8)
    }

    func testReturnAndEscapeWithoutASafeAnswer() {
        let red = RoomPrompt(title: "Delete", presses: [RoomPress("Delete", .destructive)])
        XCTAssertNil(red.returns())
        XCTAssertEqual(red.escape, 0, "a lone press puts it away")
        let close = RoomPrompt(title: "Help", presses: [RoomPress("Close", .main)])
        XCTAssertEqual(close.returns(), 0)
        XCTAssertEqual(close.escape, 0)
    }

    /// A macOS alert the everyday app words: what each button was said to do, and macOS\u{2019}s own keys.
    func testTheEverydayAlertsDrawnAsRoomsDialogs() {
        struct Row {
            let title: String
            let buttons: [String]
            /// What the alert\u{2019}s maker says of each.
            var said: [RoomPressKind?] = []
            var keys: [String]? = nil
            let drawn: String
            let returns: String?
            let escape: String
        }
        let rows: [Row] = [
            Row(title: "New code", buttons: ["New code", "Cancel"], said: [.destructive, nil],
                drawn: "New code:r|Cancel:w", returns: "Cancel", escape: "Cancel"),
            Row(title: "Quit and leave", buttons: ["Leave & Quit", "Cancel"], said: [.destructive, .wayOut],
                keys: ["", "\r"], drawn: "Leave & Quit:r|Cancel:w", returns: "Cancel", escape: "Cancel"),
            Row(title: "Edit not saved", buttons: ["Keep Editing", "Quit Anyway"], said: [.wayOut, .destructive],
                keys: ["\r", ""], drawn: "Quit Anyway:r|Keep Editing:w", returns: "Keep Editing", escape: "Keep Editing"),
            Row(title: "Jobs running", buttons: ["Quit Anyway", "Keep Running"], said: [.destructive, nil],
                keys: ["\r", ""], drawn: "Quit Anyway:r|Keep Running:w", returns: "Keep Running", escape: "Keep Running"),
            Row(title: "Make host?", buttons: ["Make host", "Cancel"], said: [.main, nil], keys: ["\r", "\u{1b}"],
                drawn: "Make host:g|Cancel:w", returns: "Make host", escape: "Cancel"),
            Row(title: "Rename", buttons: ["Rename", "Cancel"], keys: ["\r", "\u{1b}"],
                drawn: "Rename:g|Cancel:w", returns: "Rename", escape: "Cancel"),
            Row(title: "Save to your account?", buttons: ["Save to account", "Keep on this Mac only"], keys: ["\r", ""],
                drawn: "Save to account:g|Keep on this Mac only:w", returns: "Save to account", escape: "Keep on this Mac only"),
            Row(title: "A web page says", buttons: ["OK"], keys: ["\r"], drawn: "OK:g", returns: "OK", escape: "OK"),
            Row(title: "No keys", buttons: ["OK", "Cancel"], keys: ["", ""], drawn: "OK:g|Cancel:w", returns: nil,
                escape: "Cancel"),
        ]
        for row in rows {
            let kinds = RoomPrompt.kinds(row.said.isEmpty ? row.buttons.map { _ in nil } : row.said)
            let prompt = RoomPrompt(title: row.title, presses: zip(row.buttons, kinds).map { RoomPress($0, $1) })
            XCTAssertEqual(drawn(prompt), row.drawn, row.title)
            XCTAssertEqual(prompt.returns(keys: row.keys).map { row.buttons[$0] }, row.returns, "Return: \(row.title)")
            XCTAssertEqual(prompt.escape.map { row.buttons[$0] }, row.escape, "Escape: \(row.title)")
        }
    }

    /// What `RoomsDialogs` reads: AppKit gives the first button Return as it is added.
    @MainActor func testAnAlertsFirstButtonHasReturn() {
        let alert = NSAlert()
        alert.addButton(withTitle: "Close room")
        alert.addButton(withTitle: "Cancel")
        XCTAssertEqual(alert.buttons.map(\.keyEquivalent).first, "\r")
    }

    /// Every card the room\u{2019}s opening question can be has a way out.
    func testEveryShareCardHasAWayOut() {
        for card in [RoomShareCard(title: RoomShareAsk.waitingTitle, others: [.recordWithout, .notNow], waiting: true),
                     RoomShareCard(title: RoomShareAsk.failedTitle, main: .recordWithout, others: [.notNow]),
                     RoomShareCard(title: RoomShareAsk.recordTitle, main: .start, others: [.notNow]),
                     RoomShareCard(title: RoomShareAsk.question, main: .chooseWindow, others: [.wholeScreen, .notNow])] {
            XCTAssertEqual(card.prompt.escape.map { card.prompt.presses[$0].words }, RoomPrompt.notNow, card.title)
        }
    }

    /// Deleting by a button\u{2019}s words is gone: nothing under the rooms interface may bring it back.
    func testAPressGetsItsKindFromNowhereElse() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Kit/RoomsDialog.swift")
        let source = try String(contentsOf: kit, encoding: .utf8)
        XCTAssertFalse(source.contains("hasPrefix"))
        XCTAssertFalse(source.contains("words.contains"))
    }
}

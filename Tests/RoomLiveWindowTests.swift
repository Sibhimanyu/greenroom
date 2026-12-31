import Foundation
import XCTest

/// Closing the rooms window on the "Describe it" page: its assistant ends, and the page goes unless it holds work
/// the window has to bring back. The window here is never put on a screen.
@MainActor final class RoomLiveWindowTests: XCTestCase {
    private final class Helper: RoomAssistant {
        var up = false
        var status: RoomAssistantStatus { .init() }
        var onStatus: (() -> Void)?
        func open() { up = true }
        func ask(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome { .superseded }
        func check(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome { .superseded }
        func cancel() {}
        func choose(_ choice: RoomAssistantChoice) {}
        func close() { up = false }
    }

    func testShutEndsTheAssistantKeepsTheWordsAndArrivingStartsItAgain() {
        let helper = Helper()
        let model = RoomLiveModel(draft: RoomSpokenDraft(), assistant: helper)
        model.arrive()
        model.type("there is an audience screen with the chat. ")
        let changes = model.changes
        model.shut()
        XCTAssertFalse(helper.up)
        XCTAssertEqual(model.changes, changes)
        model.arrive()
        XCTAssertTrue(helper.up)
    }

    /// The page\u{2019}s views are not built here: what it does when the window goes is read from it. Proven once on the
    /// real page and runner off screen (plans/rooms/reports/n4-when-it-goes-wrong.md).
    func testThePageSaysSoItselfWhenTheWindowCloses() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Describe/Live/RoomLivePage.swift"), encoding: .utf8)
        XCTAssertTrue(page.contains("""
        .onReceive(RoomLiveModel.window(NSWindow.willCloseNotification)) {
                    model.shut()
                    if !actions.setup.keepsDraft() { close() }
                }
        """))
        XCTAssertTrue(page.contains("RoomLiveModel.window(NSWindow.didBecomeKeyNotification)) { model.arrive() }"))
    }
}

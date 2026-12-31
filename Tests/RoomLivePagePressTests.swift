import AppKit
import Combine
import XCTest

/// The live "Describe it" page's presses: Open room makes what is shown, typed and spoken words both stay, and the
/// microphone does not stay on with nobody at the page. No microphone is opened.
@MainActor final class RoomLivePagePressTests: XCTestCase {
    private final class Ears: RoomHearingSource {
        var feed: AsyncStream<RoomHearingEvent>.Continuation?
        func availability() async -> RoomHearingAvailability { .ready }
        func download(progress: @escaping (RoomHearingAvailability) -> Void) async {}
        func start() async -> AsyncStream<RoomHearingEvent>? { AsyncStream { self.feed = $0 } }
        func stop() { feed?.finish() }
    }

    private func listening(_ model: RoomLiveModel, _ ears: Ears) async {
        await model.look()
        model.talk()
        for _ in 0..<400 where ears.feed == nil { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(model.listening)
    }

    private func page() -> (RoomLiveModel, Ears) {
        let ears = Ears()
        let model = RoomLiveModel(draft: RoomSpokenDraft(), hearing: ears)
        model.resize(CGSize(width: 1100, height: 500))
        return (model, ears)
    }

    func testOpenRoomWhileStillTalkingKeepsWhatIsShown() async {
        let (model, ears) = page()
        await listening(model, ears)
        model.hear(.partial("there is an audience screen with the chat"))
        let shown = model.changes, screens = model.state.screens
        XCTAssertFalse(shown.isEmpty)
        model.finishWords()
        XCTAssertFalse(model.listening)
        XCTAssertEqual(model.changes, shown)
        XCTAssertEqual(model.state.screens.keys.map(\.rawValue).sorted(), screens.keys.map(\.rawValue).sorted())
    }

    func testTypedWordsStayWhenTheMicrophoneIsPressed() async {
        let (model, ears) = page()
        model.type("there is an audience screen with the chat. ")
        let typed = model.changes
        XCTAssertFalse(typed.isEmpty)
        await listening(model, ears)
        model.hear(.partial("and questions are on"))
        for change in typed { XCTAssertTrue(model.changes.contains(change), "typed words are still in the room: \(change)") }
        XCTAssertTrue(model.typed.isEmpty, "said, not left waiting in the box")
    }

    func testSleepAndTheClosingWindowAreNoticed() {
        let app = NotificationCenter(), mac = NotificationCenter()
        var seen = 0
        let watch = RoomLiveModel.away(app: app, mac: mac).sink { seen += 1 }
        mac.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(seen, 1)
        let other = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        app.post(name: NSWindow.willCloseNotification, object: other)
        XCTAssertEqual(seen, 1, "a menu or a sheet closing is not leaving")
        other.identifier = NSUserInterfaceItemIdentifier("main")
        app.post(name: NSWindow.willCloseNotification, object: other)
        XCTAssertEqual(seen, 2)
        watch.cancel()
    }
}

import AppKit
import CoreMedia
import XCTest

/// A long room: what is opened or joined again and again must not pile up. Each is done 200 times.
@MainActor final class RoomLongRunTests: XCTestCase {
    private static let times = 200

    private final class Counting: NotificationCenter, @unchecked Sendable {
        var held = 0
        override func addObserver(forName name: NSNotification.Name?, object obj: Any?, queue: OperationQueue?,
                                  using block: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol {
            held += 1
            return super.addObserver(forName: name, object: obj, queue: queue, using: block)
        }
        override func removeObserver(_ observer: Any) {
            held -= 1
            super.removeObserver(observer)
        }
    }

    func testTheAssistantLeavesNoObserverBehind() {
        let center = Counting()
        weak var last: RoomAssistantRunner?
        autoreleasepool {
            let runner = RoomAssistantRunner(found: [], center: center, settles: false)
            for _ in 0..<Self.times {
                runner.open()
                runner.close()
            }
            last = runner
        }
        XCTAssertEqual(center.held, 0)
        XCTAssertNil(last)
    }

    func testTheSheetsOverAWindowAreFollowedOnceHoweverOftenHeld() {
        var laid = 0
        let follow = RoomSeenFollow(above: { _, _ in }, away: { _ in }, pressed: { false }, visible: { _ in true })
        let windows = (0..<2).map { _ in NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true) }
        windows.forEach { $0.isReleasedWhenClosed = false }
        for i in 0..<Self.times {
            follow.hold(windows[i % 2], sheets: []) { _ in laid += 1 }
        }
        laid = 0
        for window in windows { NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: window) }
        XCTAssertEqual(laid, 1, "one observer, on the window held now")
        follow.end()
        for window in windows { NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: window) }
        XCTAssertEqual(laid, 1)
    }

    private final class Sink: NSObject, StageFrameSink {
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {}
    }

    func testFrameReadersThatLeaveAreForgotten() {
        let list = StageSinkList()
        let stays = Sink()
        list.add(stays)
        for i in 0..<Self.times {
            autoreleasepool {
                let sink = Sink()
                list.add(sink)
                list.add(sink)
                if i % 2 == 0 { list.remove(sink) }   // the other half simply go
            }
        }
        XCTAssertEqual(list.live().count, 1)
    }

    private final class Line: RoomPresenterLine {
        var chatters: [StageChatter] = []
        var chatHeard: ((StageChatWord, String) -> Void)?
        func sayOnChat(_ words: String, seat: String) -> Bool { true }
    }

    func testAPresenterWhoReconnectsLeavesOneConversation() {
        let line = Line()
        weak var last: RoomPresenterChat?
        autoreleasepool {
            let chat = RoomPresenterChat(line: line, after: { _, _ in })
            for i in 0..<Self.times {
                line.chatters = [StageChatter(slot: 1, seat: "A", name: "P")]
                line.chatHeard?(.can(true, page: "page\(i)"), "A")
                line.chatHeard?(.said(id: "same", text: "hello"), "A")
                line.chatters = []
                line.chatHeard?(.can(false), "A")
            }
            XCTAssertEqual(chat.lines.count, 1)
            chat.forget()
            XCTAssertEqual(chat.lines.count, 0)
            last = chat
        }
        XCTAssertNil(last, "the line must not keep a closed room\u{2019}s chat")
    }

    func testTheDescribePageIsLetGoEveryTime() async {
        var pages: [() -> AnyObject?] = []
        for _ in 0..<Self.times {
            autoreleasepool {
                let model = RoomLiveModel(draft: RoomSpokenDraft(), rest: .milliseconds(1))
                model.type("There is an audience screen")
                model.stopListening()
                pages.append { [weak model] in model }
            }
        }
        for _ in 0..<400 where pages.contains(where: { $0() != nil }) { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(pages.filter { $0() != nil }.count, 0)
    }

    /// The CPU report of 27 December 2026: the Describe page held the main thread for 90 s working out what had
    /// been said. A long description is worked out well inside a stall, however often the page asks.
    func testALongDescriptionIsWorkedOutQuickly() {
        let sayings = ["There is an audience screen with the chat", "put the slides on the left and me on the right",
                       "record it too", "make my camera smaller", "people can ask questions on their phones",
                       "I want a second monitor for me with the questions", "move the chat to the bottom",
                       "no, the other way", "show the code in the corner", "and use my name on the screen"]
        var draft = RoomSpokenDraft()
        var worst: TimeInterval = 0
        for i in 0..<60 {
            draft.say(sayings[i % sayings.count] + ".")
            let began = ProcessInfo.processInfo.systemUptime
            _ = draft.changes
            worst = max(worst, ProcessInfo.processInfo.systemUptime - began)
        }
        // About 0.15 s on 28 December in a debug build: far from the report, still over the watcher\u{2019}s half.
        XCTAssertLessThan(worst, 1)
    }
}

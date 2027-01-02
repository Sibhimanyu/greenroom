import AppKit
import SwiftUI
import XCTest

/// Night 3, Z2: what keeps the main thread free. Counts, not clocks. No window here is ever put on a screen.
@MainActor final class RoomLightTests: XCTestCase {
    private final class Made { var rows = 0 }

    /// A window whose "can it be seen" is set by hand.
    private final class Window: NSWindow {
        var seen = false { didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) } }
        override var occlusionState: NSWindow.OcclusionState { seen ? .visible : [] }
    }

    private func window(_ view: some View) -> Window {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless],
                            backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view.frame(width: 300, height: 400))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testALongPanelListMakesOnlyTheRowsInView() {
        let made = Made()
        // Nested as a panel\u{2019}s page has it: scrolling, a column, then the list.
        let window = window(ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("At the door")
                RoomsLazyRows {
                    ForEach(0..<200, id: \.self) { n in Text("Person \(n)").frame(height: 48).onAppear { made.rows += 1 } }
                }
                Text("Audience")
            }
        })
        pump(0.3)
        XCTAssertGreaterThan(made.rows, 0)
        XCTAssertLessThan(made.rows, 40, "200 rows in a 400 point window")
        _ = window
    }

    /// How often the main run loop wakes in half a second: a still page a handful of times, a runaway pulse thousands.
    private func wakes() -> Int {
        var count = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in count += 1 }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        pump(0.5)
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        return count
    }

    func testThePulseRestsWhileItsWindowCannotBeSeen() {
        let window = window(Image(systemName: "circle.fill").modifier(RoomsSeenPulse(isActive: true)))
        pump(0.3)
        XCTAssertLessThan(wakes(), 100, "never seen")
        // Said to be seen while it is not on a screen, the pulse runs away: the fault itself, and proof that it starts.
        window.seen = true
        pump(0.3)
        XCTAssertGreaterThan(wakes(), 300)
        window.seen = false
        pump(1)
        XCTAssertLessThan(wakes(), 100, "hidden again")
    }

    /// The mic menu\u{2019}s level and the code\u{2019}s placeholder: a `TimelineView` with a short step runs away unseen.
    func testTheMovingBarsRestWhileTheirWindowCannotBeSeen() {
        let views: [(String, AnyView)] = [
            ("mic level", AnyView(MicLevelBar(level: { 0.4 }))),
            ("code placeholder", AnyView(RoomsCodePlaceholder().frame(width: 190, height: 190))),
        ]
        for (name, view) in views {
            let window = window(view)
            pump(0.3)
            XCTAssertLessThan(wakes(), 100, "\(name), never seen")
            window.seen = true
            pump(0.3)
            XCTAssertGreaterThan(wakes(), 300, "\(name) moves when seen")
            window.seen = false
            pump(1)
            XCTAssertLessThan(wakes(), 100, "\(name), hidden again")
            window.contentView = nil
        }
    }

    func testLivePicturesAreMadeOnlyWhileTheirWindowCanBeSeen() {
        let window = window(Text("People"))
        var ticks = 0, unseen = 0
        let live = RoomsSeenTicks(window, every: 0.05, unseen: { unseen += 1 }) { ticks += 1 }
        defer { live.stop() }
        pump(0.3)
        XCTAssertEqual(ticks, 0, "covered or gone")
        XCTAssertGreaterThan(unseen, 3)
        window.seen = true
        XCTAssertEqual(ticks, 1, "right at once as it is seen")
        pump(0.3)
        XCTAssertGreaterThan(ticks, 3)
        window.seen = false
        let at = ticks
        pump(0.3)
        XCTAssertEqual(ticks, at)
        live.stop()
        window.seen = true
        pump(0.2)
        XCTAssertEqual(ticks, at, "stopped")
    }

    /// The screen the audience looks at is never stopped: only these, the people\u{2019}s own windows, the small
    /// copy on its card and the small picture of Next, ask whether they are seen. (That the projector draws with no window of ours at all is
    /// `RoomAudienceRedrawTests`.)
    func testNothingThatDrawsTheAudienceScreenRests() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        var asking: [String: Int] = [:]
        for case let file as URL in files where file.pathExtension == "swift" && file.lastPathComponent != "RoomsLight.swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            let count = source.components(separatedBy: "RoomsSeenTicks").count - 1
            if count > 0 { asking[file.lastPathComponent] = count }
        }
        XCTAssertEqual(Set(asking.keys), ["LiveRoomPeopleScreen.swift", "RoomAudienceCopies.swift",
                                          "LiveRoomFaces.swift", "LiveRoomGallery.swift", "LiveAudienceNext.swift"])
        // In the audience windows\u{2019} own file it is the card\u{2019}s small copy alone.
        XCTAssertEqual(asking["RoomAudienceCopies.swift"], 1)
        let audience = try String(contentsOf: app.appendingPathComponent("UI/Rooms/Live/RoomAudienceCopies.swift"), encoding: .utf8)
        let preview = try XCTUnwrap(audience.range(of: "final class AudiencePreviewView"))
        XCTAssertTrue(audience[preview.upperBound...].contains("RoomsSeenTicks.isSeen("))
        // And Next\u{2019}s alone, never the screen\u{2019}s.
        XCTAssertEqual(asking["LiveAudienceNext.swift"], 1)
        let next = try String(contentsOf: app.appendingPathComponent("UI/Rooms/Live/LiveAudienceNext.swift"), encoding: .utf8)
        let small = try XCTUnwrap(next.range(of: "struct LiveAudienceNextPicture"))
        XCTAssertTrue(next[small.upperBound...].contains("RoomsSeenTicks.isSeen("))
    }

    /// Night 3, D2: unseen, the Faces window still works out who is talking, their order and who is asked for (a take
    /// may want them); only the drawing and its pictures are left. Read from the source: it needs the engine.
    func testTheFacesWindowLeavesOnlyTheDrawingUnseen() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Live/LiveRoomFaces.swift")
        let faces = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(faces.contains("unseen: { [weak self] in self?.refresh() }"))
        let order = try XCTUnwrap(faces.range(of: "order.step("))
        let gate = try XCTUnwrap(faces.range(of: "if !window.isUp || RoomsSeenTicks.isSeen(window.panelWindow) { draw("))
        let asks = try XCTUnwrap(faces.range(of: "ask(drawn.compactMap"))
        XCTAssertLessThan(order.lowerBound, gate.lowerBound)
        XCTAssertLessThan(gate.lowerBound, asks.lowerBound)
        XCTAssertFalse(faces[order.upperBound..<gate.lowerBound].contains("state.people ="))
    }

    func testTheRoomUsesBoth() throws {
        let rooms = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms")
        func source(_ file: String) throws -> String { try String(contentsOf: rooms.appendingPathComponent(file), encoding: .utf8) }
        XCTAssertFalse(try source("Room/RoomTitleBar.swift").contains(".symbolEffect("))
        XCTAssertTrue(try source("Room/RoomTitleBar.swift").contains("RoomsSeenPulse("))
        XCTAssertTrue(try source("People/PeoplePanel.swift").contains("RoomsLazyRows"))
        XCTAssertTrue(try source("People/PanelTabs.swift").contains("RoomsLazyRows("))
    }
}

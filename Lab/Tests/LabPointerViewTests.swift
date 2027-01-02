//
//  LabPointerViewTests.swift
//
//  The Pointer while only viewing: the machine window's real picture stack, hosted in a window that is never put on screen,
//  gives the mouse to the pointer view, and a move there leaves for the device as `pointer.move`, never as input.
//  What this cannot check is AppKit handing a real cursor's moves to the tracking area (that needs a key window and the
//  user's mouse).
//
import SwiftUI
import XCTest

final class LabPointerFakeAgent: LabAgentConnection {
    let deviceID: String
    var deviceName: String { "Mac 1" }
    var sent: [LabHostCommand] = []
    init(_ id: String) { deviceID = id }
    func connect(sink: LabMediaSink) {}
    func disconnect() {}
    func send(_ command: LabHostCommand) { sent.append(command) }
}

@MainActor
final class LabPointerViewTests: XCTestCase {
    private var dir: URL!
    private var agent: LabPointerFakeAgent!
    private var fleet: LabControlRoomModel!

    override func setUp() async throws {
        _ = NSApplication.shared
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-pointer-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        hub.statusOverride["d1"] = LabAgentStatus(reachable: true, linked: true, system: "macOS 15", capabilities: LabCapabilities(["pointer"]))
        hub.refreshStatuses()
        let agent = LabPointerFakeAgent("d1")
        self.agent = agent
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")), connections: { _ in agent }, freeBytes: { 100_000_000_000 })
        fleet.tiles[0].link = .connected
        fleet.tiles[0].hasScreen = true
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func offScreen(_ content: NSView, size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<5 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private func moved(to point: CGPoint, in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }

    private var pointerMoves: [(Double, Double)] {
        agent.sent.compactMap { if case let .pointer(.pointerMove(x, y)) = $0 { return (x, y) }; return nil }
    }

    private var inputs: Int { agent.sent.filter { if case .controlInput = $0 { return true }; if case .control = $0 { return true }; return false }.count }

    func testInViewTheWindowsPictureGivesTheMouseToThePointer() async throws {
        let tile = fleet.tiles[0]
        let size = CGSize(width: 800, height: 450)
        let host = NSHostingView(rootView: LabStage(fleet: fleet, tile: tile, size: size))
        let window = offScreen(host, size: size)
        try await settle(window)

        fleet.setPointing(true, on: tile)
        XCTAssertTrue(tile.pointing)
        try await settle(window)

        // The middle of the picture, then a point near a corner.
        let middle = CGPoint(x: 400, y: 225)
        let hit = try XCTUnwrap(host.hitTest(host.superview!.convert(middle, from: nil)) as? LabPointerTrackingView, "nothing lies over the pointer view")
        XCTAssertTrue(hit.trackingAreas.contains { $0.options.contains(.mouseMoved) && $0.options.contains(.inVisibleRect) }, "moves come through a tracking area")
        XCTAssertEqual(hit.frame.size, size)
        hit.mouseMoved(with: moved(to: middle, in: window))
        XCTAssertEqual(pointerMoves.count, 1)
        XCTAssertEqual(pointerMoves.first?.0 ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(pointerMoves.first?.1 ?? 0, 0.5, accuracy: 0.01)
        XCTAssertFalse(tile.inControl)
        XCTAssertEqual(inputs, 0, "pointing is never input")
    }

    // MARK: Full screen

    private func fullScreen(_ tile: LabTile) -> (LabFullScreenView, NSWindow) {
        let size = CGSize(width: 1280, height: 800)
        let view = LabFullScreenView(frame: CGRect(origin: .zero, size: size), safeTop: 0, tile: tile, model: fleet, exit: { [weak self] in self?.exits += 1 })
        let window = offScreen(view, size: size)
        view.attach()
        return (view, window)
    }

    private var exits = 0

    private func hit(_ view: NSView, _ point: CGPoint) -> NSView? { view.hitTest(view.superview!.convert(point, from: nil)) }

    private func key(_ code: UInt16, _ characters: String, down: Bool = true, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: code)!
    }

    private func click(_ point: CGPoint, in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testViewingInFullScreenPointsAndSendsNoInput() async throws {
        let tile = fleet.tiles[0]
        let (view, window) = fullScreen(tile)
        try await settle(window)
        XCTAssertEqual(view.mode, .view)
        XCTAssertFalse(view.capture.isCaptured)

        // A click with nothing on: nothing is captured or sent.
        let middle = CGPoint(x: 640, y: 400)
        view.capture.mouseDown(with: click(middle, in: window))
        XCTAssertFalse(view.capture.isCaptured)

        // P turns the pointer on; the mouse then points.
        XCTAssertTrue(view.viewKey(key(35, "p", in: window)))
        XCTAssertTrue(tile.pointing)
        try await settle(window)
        let target = try XCTUnwrap(hit(view, middle) as? LabPointerTrackingView)
        target.mouseMoved(with: moved(to: middle, in: window))
        XCTAssertEqual(pointerMoves.count, 1)
        XCTAssertEqual(pointerMoves.first?.0 ?? 0, 0.5, accuracy: 0.01)

        // Letters go nowhere; a short Esc is not an exit.
        XCTAssertTrue(view.viewKey(key(0, "a", in: window)))
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", in: window)))
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", down: false, in: window)))
        XCTAssertEqual(exits, 0)
        XCTAssertEqual(inputs, 0)

        // Holding Esc leaves.
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", in: window)))
        view.capture.escapeTick(at: ProcessInfo.processInfo.systemUptime + LabEscapeHold.exitAfter)
        XCTAssertEqual(exits, 1)
        view.tearDown()
        XCTAssertTrue(tile.pointing, "the machine window goes on pointing")
    }

    func testDrawInFullScreenViewTakesTheMouseAndEscTurnsItOff() async throws {
        let tile = fleet.tiles[0]
        let (view, window) = fullScreen(tile)
        XCTAssertTrue(view.viewKey(key(2, "d", in: window)))
        XCTAssertTrue(tile.drawing)
        try await settle(window)
        let middle = CGPoint(x: 640, y: 400)
        XCTAssertTrue(hit(view, middle) is AnnotationCanvasView, "\(String(describing: hit(view, middle)))")
        XCTAssertFalse(view.viewKey(key(35, "p", in: window)), "the pens' own letter")
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", in: window)))
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", down: false, in: window)))
        XCTAssertFalse(tile.drawing)
        XCTAssertEqual(exits, 0)
        view.tearDown()
    }

    func testSpaceTalksWhileHeldAndMListensWhileViewingOnly() async throws {
        let tile = fleet.tiles[0]
        tile.stream = .full
        let (view, window) = fullScreen(tile)
        try await settle(window)
        XCTAssertTrue(view.viewKey(key(49, " ", in: window)))
        XCTAssertTrue(fleet.isTalking(toAnyOf: [tile.id]))
        XCTAssertTrue(view.viewKey(key(49, " ", down: false, in: window)))
        XCTAssertFalse(fleet.isTalking(toAnyOf: [tile.id]), "held, never latched")
        XCTAssertTrue(tile.muted)
        XCTAssertTrue(view.viewKey(key(46, "m", in: window)))
        XCTAssertFalse(tile.muted)

        // Control arrives while Space is held: the talk ends, and from then the keys are theirs.
        XCTAssertTrue(view.viewKey(key(49, " ", in: window)))
        fleet.setControl(true, on: tile)
        tile.inControl = true; tile.controlPending = false
        try await settle(window)
        XCTAssertFalse(fleet.isTalking(toAnyOf: [tile.id]))
        XCTAssertFalse(view.viewKey(key(49, " ", in: window)))
        XCTAssertFalse(view.viewKey(key(46, "m", in: window)))
        view.tearDown()
    }

    func testEndingControlLeavesFullScreen() async throws {
        let tile = fleet.tiles[0]
        tile.stream = .full
        let (view, window) = fullScreen(tile)
        fleet.setPointing(true, on: tile)
        try await settle(window)

        fleet.setControl(true, on: tile)
        try await settle(window)
        XCTAssertEqual(view.mode, .asking)
        XCTAssertFalse(view.capture.isCaptured)
        XCTAssertFalse(tile.pointing)

        tile.inControl = true; tile.controlPending = false
        try await settle(window)
        XCTAssertEqual(view.mode, .control)
        XCTAssertTrue(view.capture.isCaptured)
        XCTAssertFalse(view.capture.viewOnly)
        XCTAssertFalse(view.viewKey(key(35, "p", in: window)), "in control every key is theirs")

        fleet.setControl(false, on: tile)
        try await settle(window)
        XCTAssertEqual(view.mode, .view)
        XCTAssertFalse(view.capture.isCaptured)
        XCTAssertTrue(view.capture.viewOnly)
        XCTAssertEqual(exits, 1, "ending control goes back to View and leaves full screen (CR45)")
        view.tearDown()
    }

    // MARK: Draw in control

    private func control(_ tile: LabTile) {
        tile.stream = .full
        fleet.setControl(true, on: tile)
        tile.inControl = true; tile.controlPending = false
    }

    func testInControlTheWindowsPenHasTheMouseWhileDrawing() async throws {
        let tile = fleet.tiles[0]
        control(tile)
        let size = CGSize(width: 800, height: 450)
        let host = NSHostingView(rootView: LabStage(fleet: fleet, tile: tile, size: size))
        let window = offScreen(host, size: size)
        try await settle(window)
        let middle = CGPoint(x: 400, y: 225)
        XCTAssertTrue(hit(host, middle) is LabControlCaptureView)
        fleet.setDrawing(true, on: tile)
        try await settle(window)
        XCTAssertTrue(hit(host, middle) is AnnotationCanvasView, "\(String(describing: hit(host, middle)))")
        fleet.setDrawing(false, on: tile)
        try await settle(window)
        XCTAssertTrue(hit(host, middle) is LabControlCaptureView)
    }

    func testDrawInControlInFullScreenPausesAndResumes() async throws {
        let tile = fleet.tiles[0]
        control(tile)
        let (view, window) = fullScreen(tile)
        view.capture.isKey = { _ in true }
        try await settle(window)
        XCTAssertTrue(view.capture.isCaptured)

        fleet.setDrawing(true, on: tile)
        try await settle(window)
        XCTAssertFalse(view.capture.isCaptured)
        XCTAssertEqual(exits, 0, "full screen stays")
        let middle = CGPoint(x: 640, y: 400)
        XCTAssertTrue(hit(view, middle) is AnnotationCanvasView)
        view.capture.mouseDown(with: click(middle, in: window))

        // The keys are this Mac's: the pens' letters pass, and a short Esc ends the drawing only.
        XCTAssertFalse(view.viewKey(key(35, "p", in: window)))
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", in: window)))
        XCTAssertTrue(view.viewKey(key(53, "\u{1b}", down: false, in: window)))
        XCTAssertFalse(tile.drawing)
        XCTAssertTrue(tile.inControl)
        XCTAssertTrue(view.capture.isCaptured)
        XCTAssertEqual(exits, 0)
        XCTAssertFalse(agent.sent.contains { if case .controlInput = $0 { return true }; return false }, "nothing went to the tester")

        // Ending control while drawing leaves you drawing, and full screen (CR45).
        fleet.setDrawing(true, on: tile)
        fleet.setControl(false, on: tile)
        try await settle(window)
        XCTAssertEqual(view.mode, .view)
        XCTAssertTrue(tile.drawing)
        XCTAssertTrue(hit(view, middle) is AnnotationCanvasView)
        XCTAssertEqual(exits, 1)
        view.tearDown()
    }
}

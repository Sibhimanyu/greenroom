//
//  PoppedPanels.swift
//  Greenroom
//
//  Panels of the Meeting window that were popped out of its side column into windows of their own
//  (docs/specs/side-panels.md, R4 to R8). One window per panel: Chat, Participants, Studio, Notes.
//
//  A popped-out window is an ordinary titled, resizable, movable window (the same non-activating
//  panel kind as the other pop-outs, so it can sit over a full-screen Meeting window without pulling
//  Greenroom in front). Its content is the same view the side column shows, over the same state
//  (the chat draft lives in the chat's own composer state, the Studio's in the recording panel
//  model, Notes in SessionNotes), so nothing is lost either way. "Back to the side" in the title bar
//  re-docks it. Closing it just closes it. Frames are kept for the run.
//
import AppKit
import SwiftUI

@MainActor
final class PoppedPanels: ObservableObject {
    static let shared = PoppedPanels()

    /// Which panels have a window open.
    @Published private(set) var open: Set<MeetingSidePanel> = []
    /// Participants' list while its window is open; the Meeting window's grid (or the Bar's tick) feeds it.
    private(set) var peopleView: MeetingPeopleView?

    private var windows: [MeetingSidePanel: NSWindow] = [:]
    private var watchers: [MeetingSidePanel: Watcher] = [:]
    private var frames: [MeetingSidePanel: NSRect] = [:]

    func window(for panel: MeetingSidePanel) -> NSWindow? { windows[panel] }
    func isOpen(_ panel: MeetingSidePanel) -> Bool { open.contains(panel) }
    func owns(_ candidate: NSWindow) -> Bool { windows.values.contains(candidate) }

    // MARK: Open, bring forward, close

    /// Opens the panel's window, or brings it forward when it already is one (R5).
    func show(_ panel: MeetingSidePanel) {
        if windows[panel] != nil { bringForward(panel); return }
        let frame = SidePanelRules.popOutFrame(panel, remembered: frames[panel],
                                               meeting: ParticipantGridWindowController.meetingWindow?.frame,
                                               areas: NSScreen.screens.map(\.visibleFrame), cascade: open.count)
        let made = KeyablePanel(contentRect: frame,
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        made.title = SidePanelRules.windowTitle(panel)
        made.isReleasedWhenClosed = false
        made.hidesOnDeactivate = false
        made.minSize = SidePanelRules.minSize(panel)
        made.appearance = NSAppearance(named: .darkAqua)
        made.collectionBehavior = [.managed, .fullScreenAuxiliary]
        made.contentView = content(for: panel)
        made.setFrame(frame, display: false)
        let watcher = Watcher(panel: panel, owner: self)
        made.delegate = watcher
        addBackButton(to: made, watcher: watcher)
        WindowFrost.install(in: made, solid: MeetingTheme.windowNS)
        WindowShareController.attach(to: made, dark: true)
        windows[panel] = made
        watchers[panel] = watcher
        open.insert(panel)
        RecordingPanelController.shared.hostsChanged()
        // On the desktop in view (a full-screen Meeting window's included), then key so typing works.
        made.comeToThisDesktop(settledBehavior: [.managed, .fullScreenAuxiliary])
        made.makeKey()
        if panel == .people { ParticipantGridWindowController.refreshNow() }
    }

    func bringForward(_ panel: MeetingSidePanel) {
        guard let window = windows[panel] else { return }
        window.comeToThisDesktop(settledBehavior: [.managed, .fullScreenAuxiliary])
        window.makeKey()
    }

    /// Closes one window (no-op when it is not open).
    func close(_ panel: MeetingSidePanel) {
        windows[panel]?.close()
    }

    /// The meeting ended: Chat, Participants and Studio go; Notes saves itself first (R8).
    func closeForMeetingEnd() {
        for panel in MeetingSidePanel.allCases where SidePanelRules.closesWhenMeetingEnds(panel) { close(panel) }
    }

    fileprivate func windowClosed(_ panel: MeetingSidePanel, frame: NSRect) {
        frames[panel] = frame
        windows[panel] = nil
        watchers[panel] = nil
        if panel == .people { peopleView = nil }
        open.remove(panel)
        RecordingPanelController.shared.hostsChanged()
    }

    // MARK: Content

    private func content(for panel: MeetingSidePanel) -> NSView {
        switch panel {
        case .chat:
            guard let bridge = ParticipantGridWindowController.chatBridge ?? CoordinatorController.shared?.zoomChatBridge else {
                return NSView()
            }
            return hosted(ChatWindowView(chat: bridge).environment(\.meetingZoomChat, true).tint(Brand.green))
        case .people:
            let people = MeetingPeopleView(frame: .zero)
            people.autoresizingMask = [.width, .height]
            peopleView = people
            let container = NSView()
            container.addSubview(people)
            people.frame = container.bounds
            return container
        case .shots:
            return hosted(PoppedStudioView().tint(Brand.green))
        case .notes:
            return hosted(SessionNotesPanelView(notes: SessionNotes.shared).tint(Brand.green))
        }
    }

    private func hosted<V: View>(_ view: V) -> NSView {
        let host = FirstMouseHostingView(rootView: view)
        host.sizingOptions = []
        return host
    }

    // MARK: Back to the side

    private func addBackButton(to window: NSWindow, watcher: Watcher) {
        let label = SidePanelRules.backLabel
        let button = NSButton(title: label, target: watcher, action: #selector(Watcher.back))
        button.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: label)
        button.imagePosition = .imageLeading
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .small
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.sizeToFit()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: button.frame.width + 12, height: max(28, button.frame.height + 8)))
        button.frame.origin = NSPoint(x: 0, y: (host.frame.height - button.frame.height) / 2)
        host.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = host
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
    }

    fileprivate func back(_ panel: MeetingSidePanel) {
        CoordinatorController.shared?.meetingControls?.dock(panel)
    }

    /// Hears the window: closing, and the button.
    private final class Watcher: NSObject, NSWindowDelegate {
        let panel: MeetingSidePanel
        weak var owner: PoppedPanels?
        init(panel: MeetingSidePanel, owner: PoppedPanels) { self.panel = panel; self.owner = owner }

        @objc func back() { MainActor.assumeIsolated { owner?.back(panel) } }

        func windowWillClose(_ notification: Notification) {
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated { owner?.windowClosed(panel, frame: window.frame) }
        }
    }
}

/// The Studio in a window of its own: the side column's view, as wide as the window is.
struct PoppedStudioView: View {
    var body: some View {
        let panel = RecordingPanelController.shared
        GeometryReader { geometry in
            RecordingPanelView(model: panel.model, feed: panel.feed, previews: panel.previews, style: .side,
                               sideWidth: geometry.size.width)
        }
    }
}

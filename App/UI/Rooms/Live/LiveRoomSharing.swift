//
//  LiveRoomSharing.swift
//  Greenroom Rooms
//
//  Folds the live room into the bar while you share your screen, or when you leave it running, and brings it
//  back (step 13). The rules are RoomSharingRules; the panel is Bar/SharingBarWindow.
//

import AppKit
import Combine
import SwiftUI

@MainActor final class LiveRoomSharing {
    private var flow = RoomShareFlow()
    private var state: RoomSharing {
        get { flow.sharing }
        set { flow.sharing = newValue }
    }
    private let bar = SharingBarWindow(reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
                                       log: { CoordinatorController.sessionLog($0) })
    private var watch: AnyCancellable?
    private var captured: AnyCancellable?
    /// A share is asked for (the yes is given): the bar may be built ahead of its picture.
    private var shareAsked = false
    private weak var coordinator: CoordinatorController?
    /// The room window came forward some other way (the Dock, Settings): the bar makes way.
    var onRoomWanted: () -> Void = {}

    init() {
        // The share turned from a whole screen into something else, or back. A turn later: it is posted from inside
        // a change to the list.
        // And when a capture starts or ends: that is where another display shows.
        captured = NotificationCenter.default.publisher(for: ShareVisibleWindows.didChange)
            .merge(with: NotificationCenter.default.publisher(for: ShareVisibleWindows.captureDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.frost() } }
        watch = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] note in
                // The room's own window only: a click on the audience screen or the chat leaves the bar.
                guard let self, self.state.stand == .bar, let window = note.object as? NSWindow,
                      MainWindow.matches(window), !BrowserWindowController.owns(window) else { return }
                self.onRoomWanted()
            }
    }

    var waits: RoomWaits?
    let cover = LiveRoomScreenCover()
    /// When the window was last asked to leave full screen.
    private var leftFullScreen = -Double.infinity
    var isBar: Bool { state.stand == .bar }
    /// The bar's own card asks about someone at the door.
    var showsCards: Bool { isBar && bar.showsCards }

    /// Its own hold, beside the recording's.
    private let awake = StayAwake(hold: .system(reason: "Greenroom has people in a room"),
                                  log: { CoordinatorController.sessionLog($0) },
                                  beginLine: "Keeping the Mac awake for the people in the room.",
                                  endLine: "The Mac may sleep again (the room has nobody to show).")

    func keepAwake(_ wanted: Bool) {
        if wanted { awake.begin() } else { awake.end() }
    }
    var leftRunning: Bool { state.leftRunning }
    func openRoom() {
        let gone = isBar && Self.roomWindow == nil
        state.openRoom()
        if gone { SwiftUIActions.openWindow?(id: MainWindow.sceneID) }
    }
    func leaveRunning() { state.leaveRunning() }
    func openSmall() { bar.grow() }
    func fold() { state.fold() }
    func youStopped() { state.youStopped() }

    /// Before the model is shown: where the room stands, and whether it offers Fold. The room folds once a picture
    /// of the screen is coming in. `words` when the share ended by itself; `stop` when it is still asked for.
    func follow(_ m: inout RoomModel, asked: Bool, needs: Set<RoomNeed>, coordinator: CoordinatorController)
        -> (words: String?, stop: Bool) {
        let needsRoom = state.wantsRoom(needs)
        var refused: RoomShareFlow.Refused?
        if coordinator.roomIsCall, case .refused = coordinator.shareChannelState {
            refused = coordinator.shareTarget.kind == .presentation ? .laptop : .yourScreen
        }
        // The board’s tools are in the room itself, so it is not drawing over a screen.
        let overScreen = coordinator.isDrawing && coordinator.drawing.roomBoard == nil && coordinator.roomIsOpen
        if state.followDrawing(overScreen, needsRoom: needsRoom) {
            coordinator.stopRoomDrawing()
            m.drawing = nil
        }
        shareAsked = asked
        return flow.follow(&m, Self.facts(asked: asked, coordinator), refused: refused, needsRoom: needsRoom,
                           at: ProcessInfo.processInfo.systemUptime)
    }

    private static func facts(asked: Bool, _ coordinator: CoordinatorController) -> RoomShareWatch.Facts {
        // Nothing shared: the watch looks no further (`RoomShareWatch.follow`), so the Mac is not asked about its lock
        // on every beat.
        guard asked else { return RoomShareWatch.Facts() }
        let status = coordinator.stage?.status
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        let display = coordinator.shareTarget.kind == .display ? coordinator.stage?.capturedDisplayUUID : nil
        return RoomShareWatch.Facts(
            // The whiteboard is a sheet of our own: nothing has to come in before it is shared.
            asked: true, board: coordinator.shareTarget.kind == .whiteboard,
            live: status?.screenLive == true || coordinator.shareTarget.kind == .whiteboard,
            asleep: locked || CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            permissionLost: status?.screenLive != true && status?.lastError == StageScreenSource.permissionMessage,
            display: display,
            connected: display == nil ? [] : LocalDeviceResolver.activeDisplays().map(\.id))
    }

    /// The window on screen matches the stand.
    func present(_ m: RoomModel, actions: RoomActions, coordinator: CoordinatorController, used: [String]) {
        let room = Self.roomWindow
        // The bar shows the picture only in a count down (`SharingBar`): the rest of a share pays for none.
        LiveRoomPictureDemand.shared.bar(up: state.stand == .bar && m.countsDownToAnotherPicture && m.countdown != nil, coordinator)
        self.coordinator = coordinator
        // Before the share is followed: a window comes up as the room keeps it.
        let id = m.room.id
        RoomFrost.seen.follow(room: id, kept: m.room.setup?.seen ?? []) { actions.keepSeen(id, $0) }
        frost()
        cover.check(coordinator)
        let taken = Set(used.compactMap { DisplayResolver.screen(forUUID: $0).flatMap(DisplayResolver.displayID(of:)) })
        var shown = m
        // The room's own pill is what Fold would lead to.
        shown.hides.insert(.fold)
        // With nothing of yours shared there is nothing to draw on; the board is drawn in the room.
        if !shown.iAmSharing || shown.boardUp { shown.drawing = nil }
        func content(_ down: Bool, _ space: CGFloat, _ small: Bool, _ setSmall: @escaping (Bool) -> Void) -> AnyView {
            AnyView(SharingBar(model: shown, actions: actions, picture: SharingPicture(coordinator: coordinator),
                               opensDown: down, room: space, small: small, setSmall: setSmall)
                .modifier(RoomShortcutHints(front: false)))
        }
        guard state.stand == .bar else {
            LiveRoomAudience.keepRoomInSight()
            bar.hide(room: room)
            guard shareAsked else { return bar.dropPrepared() }
            // A turn later: the press is over before anything is built for what follows it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.shareAsked, self.state.stand != .bar else { return }
                self.bar.prepare { content(false, SharingBarWindow.size.height, false, { _ in }) }
            }
            return
        }
        // A window in full screen leaves it first, or its space stays behind, black. The bar comes on a later beat.
        if let room, room.isVisible, room.styleMask.contains(.fullScreen) {
            let now = ProcessInfo.processInfo.systemUptime
            if now - leftFullScreen > 2 { leftFullScreen = now; room.toggleFullScreen(nil) }
            return
        }
        // Never in the picture, whatever was chosen for it before.
        if let number = room?.windowNumber, number > 0 { ShareVisibleWindows.remove(number) }
        bar.show(shows: shown, content, used: taken, people: nil, room: room)
        waits?.end(.share)
    }

    /// The room closed: the window comes back.
    func end() {
        cover.end()
        awake.end()
        let isBarShown = isBar
        _ = state.follow(sharing: false, roomOpen: false)
        RoomFrost.follow(RoomSeenShare())
        RoomFrost.seen.follow(room: nil, kept: []) { _ in }
        LiveRoomPictureDemand.shared.barGone()
        bar.vanish(room: Self.roomWindow)
        // Ended from the bar with the window closed: Home is still there.
        if isBarShown && Self.roomWindow == nil { SwiftUIActions.openWindow?(id: MainWindow.sceneID) }
        LiveRoomAudience.lowerRoom()
        flow = RoomShareFlow()
    }

    private func frost() {
        let display = coordinator.map { "\($0.effectiveCaptureDisplayUUID)|\($0.stage?.capturedDisplayUUID ?? "")" }
        RoomFrost.follow(RoomSeenShare(sharing: state.sharesScreen, wholeDisplay: ShareVisibleWindows.kind == .display,
                                       goingOut: coordinator?.stage?.status.screenLive == true,
                                       display: display ?? ""))
    }

    private static var roomWindow: NSWindow? { RoomsWindows.main }
}

/// The program as it is now, for the count down. `present` asks for it.
private struct SharingPicture: View {
    let coordinator: CoordinatorController
    @ObservedObject private var feed: ProgramPreviewFeed

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        feed = coordinator.consolePreview.feed
    }

    var body: some View { ProgramPicture(image: feed.image) { EmptyView() } }
}

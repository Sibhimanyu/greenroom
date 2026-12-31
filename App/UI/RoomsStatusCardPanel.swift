//
//  RoomsStatusCardPanel.swift
//  Greenroom Rooms
//
//  Hangs the card below the menu bar icon, without bringing Greenroom forward, and presses what is pressed in it: the
//  toolbar\u{2019}s own presses on the open room (`RoomActions`), and the keys\u{2019} way where a press asks first
//  (`LiveRoomStore.press`), so the same question comes up in the same place. End and Stop ask in their own row.
//

import SwiftUI
import AppKit

/// What is chosen in the card, and whether "Save a clip" is out.
@MainActor private final class RoomsStatusState: ObservableObject {
    @Published var chosen: RoomsStatusRules.Row?
    @Published var clipsOpen = false
    /// End or Stop, asked in its own row.
    @Published var asked: RoomConfirm?
    lazy var confirms: RoomConfirmKeeper = {
        let keeper = RoomConfirmKeeper(voiceOver: { NSWorkspace.shared.isVoiceOverEnabled })
        keeper.keepGoing = { [weak self] in self?.asked = nil }
        return keeper
    }()

    func ask(_ kind: RoomConfirmKind?) { asked = confirms.follow(kind) }
}

/// The card, drawn again as the room changes.
private struct RoomsStatusLive: View {
    @ObservedObject var store: LiveRoomStore
    @ObservedObject var state: RoomsStatusState
    let recording: () -> RecordingPhase
    let press: (RoomsStatusRules.Row) -> Void
    let confirm: () -> Void
    let sized: (CGSize) -> Void

    static func card(_ store: LiveRoomStore, _ state: RoomsStatusState, recording: RecordingPhase) -> RoomsStatusRules.Card {
        RoomsStatusRules.card(store.current, recording: recording, updates: AppIdentity.updatesEnabled,
                              share: RoomShareMenu.words, clipsOpen: state.clipsOpen)
    }

    var body: some View {
        RoomsStatusCard(card: Self.card(store, state, recording: recording()), chosen: state.chosen,
                        choose: { state.chosen = $0 }, press: press,
                        asked: state.asked.flatMap { asked in store.current.map { (asked, $0.confirmWords(asked.kind)) } },
                        confirm: confirm, keepGoing: { state.ask(nil) })
            .padding(RoomsSpace.x6)
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: { $0.size }, action: sized)
    }
}

@MainActor
enum RoomsStatusPanel {
    private static var panel: RoomsPressPanel?
    private static var monitors: [Any] = []
    private static let state = RoomsStatusState()

    /// `outside`: the presses that are not the room\u{2019}s own (open the app, Settings, Quit, a take with no room).
    static func toggle(below button: NSStatusBarButton, coordinator: CoordinatorController,
                       outside: @escaping (RoomsStatusRules.Row) -> Void) {
        if panel != nil { return close() }
        guard let window = button.window else { return }
        let store = LiveRoomStore.shared(coordinator)
        state.chosen = nil
        state.clipsOpen = false
        state.ask(nil)
        let press: (RoomsStatusRules.Row) -> Void = { row in run(row, store: store, outside: outside) }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = window.screen?.visibleFrame ?? .zero
        // The top stays under the icon as rows come and go.
        let place: (CGSize) -> Void = { size in
            let x = min(max(anchor.midX - size.width / 2, visible.minX), visible.maxX - size.width)
            panel?.setFrame(CGRect(x: x, y: anchor.minY - size.height + RoomsSpace.x4, width: size.width, height: size.height),
                            display: true)
        }
        let host = NSHostingView(rootView: RoomsStatusLive(store: store, state: state,
                                                           recording: { coordinator.recordingPhase },
                                                           press: press, confirm: { RoomsStatusPanel.confirm(store) },
                                                           sized: { size in DispatchQueue.main.async { place(size) } }))
        let made = RoomsWindows.make(RoomsPressPanel.self, .menuCard, contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                     styleMask: [.borderless, .nonactivatingPanel])
        made.title = "Rooms menu"
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.contentView = host
        panel = made
        place(host.fittingSize)
        made.orderFrontRegardless()
        // The person opened a menu: it takes the keyboard, without bringing Greenroom forward, and Escape closes it.
        made.needsKeys("menu", true)
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            guard event.window === panel else { return event }
            let code = event.keyCode
            let taken = MainActor.assumeIsolated {
                key(code, card: RoomsStatusLive.card(store, state, recording: coordinator.recordingPhase), press: press)
            }
            return taken ? nil : event
        }) { monitors.append(keys) }
        // A press anywhere else closes it.
        if let away = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { close() }
        }) { monitors.append(away) }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            if event.window !== panel { close() }
            // The icon's own click has already closed the menu; letting it through would reopen it.
            return event.window === button.window ? nil : event
        }) { monitors.append(inside) }
    }

    static func close() {
        state.ask(nil)
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        panel?.orderOut(nil)
        panel = nil
    }

    /// Arrows, Return (and Space) and Escape. False leaves the key to whoever else wants it.
    private static func key(_ code: UInt16, card: RoomsStatusRules.Card, press: (RoomsStatusRules.Row) -> Void) -> Bool {
        // While a row asks: Escape keeps going, and no key answers it.
        if state.asked != nil {
            if code == 53 { state.ask(nil) }
            return code == 53 || code == 36 || code == 76 || code == 49 || (123...126).contains(code)
        }
        let moves: [UInt16: RoomsStatusRules.Move] = [126: .up, 125: .down, 123: .left, 124: .right]
        let lines = RoomsStatusRules.lines(card)
        if let move = moves[code] {
            state.chosen = RoomsStatusRules.move(state.chosen, move, in: lines)
        } else if code == 36 || code == 76 || code == 49 {
            if let chosen = state.chosen, lines.contains(where: { $0.contains(chosen) }) { press(chosen) }
        } else if code == 53 {
            if state.clipsOpen { (state.clipsOpen, state.chosen) = (false, .clips) } else { close() }
        } else {
            return false
        }
        return true
    }

    /// The row\u{2019}s second press: the room\u{2019}s own yes.
    fileprivate static func confirm(_ store: LiveRoomStore) {
        let kind = state.asked?.kind
        close()
        guard let model = store.current else { return }
        switch kind {
        case .endRoom: store.actions.confirmClose()
        case .stopRecording:
            guard model.isRecording else { return }
            store.actions.stop()
            store.actions.confirmStop()
        case nil: break
        }
    }

    private static func run(_ row: RoomsStatusRules.Row, store: LiveRoomStore,
                            outside: (RoomsStatusRules.Row) -> Void) {
        if row == .clips { return state.clipsOpen.toggle() }
        // End and Stop ask here, in the row that was pressed.
        if store.current != nil && (row == .end || row == .stop) {
            return state.ask(row == .end ? .endRoom : .stopRecording)
        }
        if !row.stays { close() }
        guard let model = store.current, row != .settings, row != .quit, row != .updates else { return outside(row) }
        let actions = store.actions.openingTheRoom(for: model)
        // A question is up already: the room, with it, instead of a press that would be swallowed.
        if row.asks && store.roomKeyBlocked && !store.sharingBar.isBar { return store.bringRoomForward() }
        switch row {
        case .head, .answer:
            if store.sharingBar.isBar { actions.unfold() }
            store.bringRoomForward()
        case .mic: actions.setMic(model.micTurningOff ? false : !model.micOn)
        case .camera: actions.setCamera(model.cameraTurningOff ? false : !model.cameraOn)
        case .share:
            if model.iAmSharing { actions.stopShare() } else { store.press(.share, anywhere: true) }
        case .record: actions.record()
        case .cancelCountdown: actions.cancelCountdown()
        case .pause: actions.pause()
        case .resume: actions.resume()
        case .stop, .end: break
        case .clip(let minutes): actions.saveClip(minutes)
        // In its own window, over whatever is in front.
        case .participants: actions.chooseTab(.people)
        case .chat: actions.chooseTab(.chat)
        case .open, .clips, .settings, .updates, .quit: break
        }
    }
}

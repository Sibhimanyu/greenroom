//
//  LiveRoomPanelWindows.swift
//  Greenroom Rooms
//
//  Questions, Feedback, the audience screen’s panel and Reactions, each popped out into a `RoomFloatingWindow`.
//

import SwiftUI

@MainActor final class RoomPanelWindowState: ObservableObject {
    @Published var model: RoomModel?
    var actions = RoomActions()
}

struct RoomPanelWindowRoot: View {
    let panel: RoomPanel
    @ObservedObject var state: RoomPanelWindowState

    var body: some View {
        if let model = state.model { RoomPanelWindowPage(panel: panel, model: model, actions: state.actions) }
    }
}

/// The windows of Questions, Feedback and the audience screen.
@MainActor final class LiveRoomPanelWindows {
    /// The room draws again.
    var changed: () -> Void = {}
    private var out: Set<RoomPanel> = []
    private var windows: [RoomPanel: (window: RoomFloatingWindow, state: RoomPanelWindowState)] = [:]

    func wire(_ actions: inout RoomActions) {
        actions.panelPopOut = { [weak self] panel in
            guard let self, self.window(panel) != nil else { return }
            self.out.insert(panel)
            self.changed()
            self.windows[panel]?.window.front()
        }
        actions.panelBringBack = { [weak self] panel in
            self?.windows[panel]?.window.close()
            self?.gone(panel)
        }
    }

    func write(into model: inout RoomModel) {
        // Questions turned off: their panel closes, in a window as beside the picture.
        if out.contains(.questions) && !model.room.questionsOn {
            windows[.questions]?.window.close()
            windows[.questions]?.state.model = nil
            out.remove(.questions)
        }
        model.windowsOut = out
    }

    func present(_ model: RoomModel, actions: RoomActions) {
        for panel in out {
            guard let (window, state) = windows[panel] else { continue }
            state.actions = actions
            // "Room settings" pressed out here opens in the room window, which may be behind.
            state.actions.showRoomSettingsAt = {
                actions.showRoomSettingsAt($0)
                CoordinatorController.shared?.showRooms()
            }
            if state.model != model { state.model = model }
            if !window.isUp { window.show(AnyView(RoomPanelWindowRoot(panel: panel, state: state))) }
        }
    }

    /// The room closed.
    func end() {
        for (window, state) in windows.values {
            window.close()
            state.model = nil
        }
        out = []
    }

    private func gone(_ panel: RoomPanel) {
        windows[panel]?.state.model = nil
        out.remove(panel)
        changed()
    }

    private func window(_ panel: RoomPanel) -> RoomFloatingWindow? {
        if let made = windows[panel] { return made.window }
        let kinds: [RoomPanel: RoomFloatingWindow.Kind] = [.questions: RoomFloatingWindow.questions,
                                                           .feedback: RoomFloatingWindow.feedback,
                                                           .audience: RoomFloatingWindow.audience,
                                                           .reactions: RoomFloatingWindow.reactions]
        guard let kind = kinds[panel] else { return nil }
        let window = RoomFloatingWindow(kind)
        window.closedByPerson = { [weak self] in self?.gone(panel) }
        windows[panel] = (window, RoomPanelWindowState())
        return window
    }
}

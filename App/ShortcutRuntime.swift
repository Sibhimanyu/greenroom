//
//  ShortcutRuntime.swift
//  Greenroom
//
//  Turns the bindings in ShortcutStore into system-wide hotkeys, and runs the
//  action when one is pressed. Re-registers by itself whenever the bindings or
//  the layout library change, so a change in Settings works at once, with no
//  relaunch.
//
//  Each action resolves the coordinator at press time and guards on session
//  state, mirroring the buttons' enabled states: a shortcut that does not apply
//  right now does nothing.
//
import AppKit
import Combine

@MainActor
final class ShortcutRuntime {

    static let shared = ShortcutRuntime()

    private var cancellables = Set<AnyCancellable>()
    private var attached = false
    /// Ids already reported as taken, so an edit elsewhere does not repeat the line.
    private var reported: Set<String> = []
    private var layouts: [ShortcutLayoutRef] = []

    func start() {
        let store = ShortcutStore.shared
        // Published fires before the value lands, so each is read a turn later.
        store.$bindings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        store.$recordingSlot
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        attachToCoordinator()
        // The coordinator can be built a beat after launch.
        DispatchQueue.main.async { [weak self] in self?.attachToCoordinator() }
        refresh()
    }

    /// "Use layout" rows follow the library: a new layout gets a row, a renamed one
    /// a new title, and a deleted one loses its binding. Only those changes are
    /// watched; dragging a piece in the editor changes the library dozens of times
    /// a second and must not re-register every key each time.
    private func attachToCoordinator() {
        guard !attached, let coordinator = CoordinatorController.shared else { return }
        attached = true
        coordinator.$layoutLibrary
            .map { WorkspaceSwitchRules.pickable($0).map { ShortcutLayoutRef(id: $0.id, name: $0.name) } }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] refs in
                guard let self else { return }
                self.layouts = refs
                ShortcutStore.shared.prune(keepingTemplates: Set(refs.map(\.id)))
                self.refresh()
            }
            .store(in: &cancellables)
    }

    /// Registers what the store says, or nothing while a recorder is listening.
    func refresh() {
        let store = ShortcutStore.shared
        guard store.recordingSlot == nil else {
            HotkeyManager.shared.unregisterAll()
            return
        }
        let slots = ShortcutCatalog.slots(layouts: layouts)
        // Window-scoped rows are answered by their own window (MeetingControlPanel), never
        // registered system-wide.
        // Rooms: Active speaker's default key is not claimed, as it opens a window of the old interface. A key the person
        // set on it themselves still is.
        let old = ShortcutSlot.action(.viewActiveSpeaker)
        let skip = RoomsSurface.isOn && !store.bindings.isCustomised(old)
        let resolved = store.bindings.resolved(among: slots).filter { $0.slot.scope == .global && !(skip && $0.slot == old) }
        let hotkeys = resolved.map { entry in
            HotkeyManager.Hotkey(id: entry.slot.id, keyCode: entry.combo.keyCode,
                                 modifiers: entry.combo.modifiers) {
                ShortcutRuntime.perform(entry.slot)
            }
        }
        let failed = Set(HotkeyManager.shared.replaceAll(hotkeys))
        store.setRegisteredSlots(slots)
        store.setUnavailable(failed)

        // Another running app already owning a combination is the one way these
        // silently do nothing, so say it in the log as well as on the row.
        let fresh = failed.subtracting(reported)
        if !fresh.isEmpty {
            let labels = resolved.filter { fresh.contains($0.slot.id) }.map(\.combo.glyphs).sorted()
            CoordinatorController.shared?.reportUnavailableShortcuts(labels)
        }
        reported = failed
    }

    // MARK: - Actions

    static func perform(_ slot: ShortcutSlot) {
        guard !MandatoryUpdateScreen.shared.isBlocking else { return }
        guard let c = CoordinatorController.shared else { return }
        switch slot {
        case .layout(let id):
            c.useLayout(id)
        case .action(let action):
            switch action {
            case .startClass:
                // The same answer that fades Home's Start says why nothing happens (ButtonReasons.start).
                if let why = c.startUnavailableReason { ToastController.show(why, kind: .failure); return }
                CrewPlanningState.shared.startDirectly { c.start() }   // crew invites: an early scheduled meeting asks first
            case .endSession:
                guard c.phase.isCameraBusy else { return }
                c.requestEnd(.endSession, from: .shortcut) // destructive - always asks
            case .toggleRecording:
                // Idle (nothing live, nothing starting) starts a recording through
                // Home's one flow: countdown, then the tape.
                let idle = c.phase.canStart
                guard !c.isSavingRecording,
                      idle || c.stageLive || c.isRecording || c.recordingCountdown != nil || c.stageSessionUp else { return }
                c.toggleRecording()
            case .togglePause:
                guard c.isRecording, !c.isSavingRecording else { return }
                c.togglePauseRecording()
            case .toggleDrawing:
                c.toggleDrawing()
            case .toggleRecordingPanel:
                // R30.12: the panel needs a live meeting (its choices reset at the start); without one the shortcut
                // opens Settings > Studio. From the keyboard it must not take the keyboard from the app in front.
                switch ShotsShortcutRules.target(meetingLive: c.phase.isInMeeting && c.sessionMode == .meeting, recordTakeUp: c.phase.recordOnlyActive) {
                case .panel: RecordingPanelController.shared.toggle(takeKey: false)
                case .studioSettings: c.openSettings(tab: "studio")
                }
            case .clip1: c.markClip(minutes: 1)
            case .clip2: c.markClip(minutes: 2)
            case .clip5: c.markClip(minutes: 5)
            case .newSection: c.newSection()
            case .snapBack:
                c.snapWindowsBack()
            case .toggleMeeting:
                // Gated in the action: needs a placed Meeting piece in the layout.
                c.toggleSpeakerTile()
            case .toggleMic:
                if c.roomIsOpen { return c.setRoomMic(on: !c.roomMicIsOn) }
                guard let controls = c.meetingControls, controls.inMeeting else { return }
                controls.toggleMute()
                ToastController.show(controls.muted ? "Microphone muted" : "Microphone on", kind: .success)
            case .toggleCamera, .toggleVideoStopped:
                // R30.1: the camera shortcut and Stop video are one thing, the same as the camera button and the
                // camera menu's last row: Zoom's real video on or off (one setMyVideo call).
                let toast = StopVideoRules.shortcutToast(c.toggleStopVideo())
                switch toast.style {
                case .done: ToastController.show(toast.title, kind: .success)
                case .refused: ToastController.show(toast.title, kind: .failure)
                case .quiet: ToastController.show(toast.title, kind: .info)
                }
            case .toggleChat:
                guard let controls = c.meetingControls, controls.inMeeting else { return }
                controls.toggleChat()
            case .toggleNotes:
                guard SessionNotes.sessionIsLive(c) else { return }
                SessionNotes.shared.guardedToggle {
                    if let controls = c.meetingControls { controls.toggleNotes() } else { SessionNotes.shared.toggle() }
                }
            case .showMeetingWindow:
                c.openMeetingWindow() // custom-UI meetings only; guards itself
            case .toggleMeetingBar:
                MeetingControlBarController.toggleCollapsed() // only while the bar is on screen
            case .shrinkMeeting:
                c.toggleMeetingShrunk() // custom-UI meetings only; guards itself
            case .shrinkToBar:
                c.collapseMeeting() // normally answered by the meeting window itself
            case .cycleMeetingView:
                ParticipantGridWindowController.cycleMeetingView()
            case .openGreenroom:
                c.bringMainWindowForward()
            case .openSessions:
                c.mainPage = .sessions
                c.bringMainWindowForward()
            default:
                // The nine view windows: open it, or close it if it is open.
                guard let view = action.meetingView, c.zoomChatClient.didInit,
                      c.phase.isInMeeting else { return }
                MeetingViewWindows.toggle(view)
            }
        }
    }
}

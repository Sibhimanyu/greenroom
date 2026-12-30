//
//  RoomModelPanels.swift
//  Greenroom Rooms
//
//  The cards beside the picture and the windows they can have: which are out, and the presses that put one back.
//
import Foundation

// MARK: - Panels (day 11)

/// Every card beside the picture. All of them close.
enum RoomPanel: String, Equatable, CaseIterable {
    case people, chat, feedback, questions, recording, audience, reactions
    case add, person, door, saved, recordings, roomSettings, takeSounds
    /// Only ever a window, never beside the picture, as the room itself shows faces: not one that "pops out".
    case faces
    /// Everyone in the meeting in a grid: only ever a window too.
    case gallery

    /// It stays open while you work, so it can have a window of its own; the rest are one short task.
    var popsOut: Bool { [.people, .chat, .feedback, .questions, .recording, .audience, .reactions].contains(self) }
    /// One name for the panel, its window and its menu row.
    var title: String {
        switch self {
        case .people: return "Participants"
        case .faces: return "Faces"
        case .gallery: return "Gallery"
        case .chat: return "Chat"
        case .feedback: return "Feedback"
        case .questions: return "Questions"
        case .recording: return "Recording layout"
        case .takeSounds: return "Being recorded"
        case .audience: return "Displays"
        case .reactions: return "Reactions"
        case .add: return "Add people"
        case .person: return "Person"
        case .door: return "At the door"
        case .saved: return "Saved"
        case .recordings: return "Recordings"
        case .roomSettings: return "Room settings"
        }
    }
}

extension RoomTab {
    var panel: RoomPanel {
        switch self {
        case .people: return .people
        case .chat: return .chat
        case .questions: return .questions
        case .feedback: return .feedback
        }
    }
}

extension RoomModel {
    /// The panel has a window of its own.
    func isOut(_ panel: RoomPanel) -> Bool {
        switch panel {
        case .people: return peopleIsOut
        case .faces: return facesIsOut
        case .gallery: return galleryIsOut
        case .chat: return chatPanel.isOut
        case .recording: return recordingLayoutPanel?.isOut == true
        default: return windowsOut.contains(panel)
        }
    }
}

extension RoomModel {
    /// The card's place is asked for by Room settings, whatever it held last and popped out or not; someone at the
    /// door or Add people still comes first.
    var withSettingsCard: RoomModel {
        var shown = self
        (shown.cardOpen, shown.tab, shown.personOpen, shown.peopleIsOut) = (true, .people, nil, false)
        return shown
    }
    /// The Recording layout panel, whichever is chosen on it.
    var recordingLayoutPanel: RoomRecordingView? { separate ?? layoutPanel }
    /// The recording differs from your view and the panel that shows it is not on screen: the pill on the picture
    /// says so. It is the window's own: never part of the recording, the audience screen or a share.
    var offScreenLayoutWords: String? {
        guard let separate, !separate.isOut, card != .recordingView, notice == nil,
              // A layout still waiting for its screen records what you see.
              !separate.waitsForScreen || separate.differs else { return nil }
        return isRecording ? RoomRecordingViewRules.differentNow : RoomRecordingViewRules.differentNext
    }
}

/// Put back and close, for any window.
extension RoomActions {
    func popOut(_ panel: RoomPanel) {
        switch panel {
        case .people: peoplePopOut()
        case .chat: chatPopOut()
        case .recording: recordingPanelPopOut()
        case .faces: faces.show()
        case .gallery: gallery.show()
        default: panelPopOut(panel)
        }
    }

    /// A toolbar button of a panel in its own window: pressed again, that window closes.
    func toggleWindow(_ panel: RoomPanel, in model: RoomModel) {
        if model.isOut(panel) { closeWindow(panel, in: model) } else { popOut(panel) }
    }

    /// People, Chat, Questions or Feedback, pressed again: it closes, beside the picture or in its own window.
    func togglePanel(_ tab: RoomTab, in model: RoomModel) {
        if model.isOut(tab.panel) { closeWindow(tab.panel, in: model) }
        else if !overOtherApps && model.panelShows(tab) { closeCard() }
        else { chooseTab(tab) }
    }

    /// The same for Displays.
    func toggleDisplays(in model: RoomModel) {
        if model.isOut(.audience) { closeWindow(.audience, in: model) }
        else if !overOtherApps && model.card == .audience { audience.closeCard() }
        else { toggleAudienceScreen() }
    }

    /// The same for the Reactions panel.
    func toggleReactions(in model: RoomModel) {
        if model.isOut(.reactions) { closeWindow(.reactions, in: model) }
        else if !overOtherApps && model.card == .reactions { closeCard() }
        else { openReactions() }
    }

    /// The window goes, and nothing else changes.
    private func bringBack(_ panel: RoomPanel) {
        switch panel {
        case .faces: faces.close()
        case .gallery: gallery.close()
        case .people: peopleBringBack()
        case .chat: chatBringBack()
        case .recording: recordingPanelBringBack()
        default: panelBringBack(panel)
        }
    }

    /// Every way in to a panel that has a window of its own brings that window forward, and opens nothing beside
    /// the picture. Both are asked at the press. `folded`: the room is folded into the bar, so beside its picture is
    /// nowhere, and a panel asked for from anywhere (a key, the Room menu, another window) opens in its own window.
    func keepingOut(folded: @escaping () -> Bool = { false }, _ isOut: @escaping (RoomPanel) -> Bool) -> RoomActions {
        let inner = self
        var a = self
        a.chooseTab = { isOut($0.panel) || (folded() && $0.panel.popsOut) ? inner.popOut($0.panel) : inner.chooseTab($0) }
        a.showDoor = { isOut(.people) ? inner.popOut(.people) : inner.showDoor() }
        a.openRecordingLayout = {
            if !isOut(.recording) { inner.openRecordingLayout() }
            if isOut(.recording) || folded() { inner.popOut(.recording) }
        }
        a.audience.openCard = { isOut(.audience) ? inner.popOut(.audience) : inner.audience.openCard() }
        a.toggleAudienceScreen = { isOut(.audience) ? inner.popOut(.audience) : inner.toggleAudienceScreen() }
        a.openReactions = { isOut(.reactions) || folded() ? inner.popOut(.reactions) : inner.openReactions() }
        // "What do you want on it?" is a card in the room, whichever window asked for it.
        // A popped-out panel's button: its page is in the room window.
        a.showRoomSettingsAt = { inner.unfold(); inner.showRoomSettingsAt($0) }
        a.editLayout = { inner.unfold(); inner.editLayout($0) }
        return a
    }

    /// The bar over other apps covers nothing it need not: a panel opens in its own window and the room stays
    /// folded. Only what the room window alone can show unfolds it.
    func openingTheRoom(for model: RoomModel) -> RoomActions {
        let full = self
        var a = self
        a.overOtherApps = true
        a.chooseTab = { full.popOut($0.panel) }
        a.openReactions = { full.popOut(.reactions) }
        a.toggleQuestions = {
            full.toggleQuestions()
            if !model.room.questionsOn { full.popOut(.questions) }
        }
        a.openRecordingLayout = {
            if !model.isOut(.recording) { full.openRecordingLayout() }
            full.popOut(.recording)
        }
        // A screen still waiting is asked about on the bar itself; else the audience screen's window.
        func audience(_ open: () -> Void) {
            let asks = model.audience?.asksOnTheBar ?? false
            if !model.isOut(.audience) { open() }
            if !asks { full.popOut(.audience) }
        }
        a.toggleAudienceScreen = { audience(full.toggleAudienceScreen) }
        a.audience.openCard = { audience(full.audience.openCard) }
        a.recordSeparately = { if !model.isOut(.recording) { full.unfold() }; full.recordSeparately($0) }
        a.showPastSessions = { full.unfold(); full.showPastSessions() }
        a.showRecordings = { full.unfold(); full.showRecordings() }
        a.showRoomSettings = { full.unfold(); full.showRoomSettings() }
        a.showRoomSettingsAt = { full.unfold(); full.showRoomSettingsAt($0) }
        a.chooseBackground = { full.unfold(); full.chooseBackground() }
        a.editLayout = { full.unfold(); full.editLayout($0) }
        a.openAdd = { full.unfold(); full.openAdd($0) }
        a.addLaptop = { full.unfold(); full.addLaptop() }
        a.fixProblem = { full.unfold(); full.fixProblem() }
        return a
    }

    /// Put back: the window goes and the panel is beside the picture again.
    func putBack(_ panel: RoomPanel) {
        bringBack(panel)
        // Over another app the room is folded: the panel is beside its picture, so it opens too.
        unfold()
        switch panel {
        case .people: chooseTab(.people)
        case .chat: chooseTab(.chat)
        case .feedback: chooseTab(.feedback)
        case .questions: chooseTab(.questions)
        case .recording: openRecordingLayout()
        case .audience: audience.openCard()
        case .reactions: openReactions()
        default: break
        }
    }

    /// "Record only them" is pressed in the People window too, with the room folded into the bar: the room opens with
    /// Recording layout. A layout panel in a window of its own is brought forward instead.
    func showRecordingLayout(in model: RoomModel?) {
        if model?.isOut(.recording) != true { unfold() }
        openRecordingLayout()
    }

    /// "Show or hide Recording", its key. While you share it is the panel's own window over what you present, and
    /// the room stays folded; a second press closes it.
    func toggleRecordingPanel(in model: RoomModel?) {
        guard let model else { return }
        if model.isOut(.recording) { return closeWindow(.recording, in: model) }
        if model.iAmSharing { return openingTheRoom(for: model).openRecordingLayout() }
        if model.card == .recordingView { return closeRecordingPanel() }
        showRecordingLayout(in: model)
    }

    /// The window's X: it closes, and does not come back beside the picture. Nothing is turned off.
    func closeWindow(_ panel: RoomPanel, in model: RoomModel) {
        // Hidden first, so the card never shows for a moment.
        if panel == .recording { closeRecordingPanel() }
        bringBack(panel)
        // What was left chosen behind it would come back now that the window is gone.
        if model.cardOpen && model.openPerson == nil && model.shownTab.panel == panel { closeCard() }
        if panel == .audience { audience.closeCard() }
        if panel == .reactions && model.reactionsCardOpen { closeCard() }
    }
}

//
//  StudioSettingsTab.swift
//
//  Settings -> Studio, built like Workspaces (docs/specs/studio-recording.md, R41; it supersedes R38's page). This file is the
//  coordinator adapter: it feeds `StudioPageContent` plain values, runs the scene actions (click = starts here, duplicate,
//  rename, delete, reset, move, new) and the inline editor, and keeps Settings undo. Every change is one whole-library
//  replacement (`CoordinatorController.replaceShotLibrary`), so an edit to the scene on the recording applies once the
//  edit has rested (R33.5's intent: the recording never gets a half-edited scene) and undo restores the picture too.
//  What shows and what each card says is decided by `StudioPageRules`. Everything here can also be changed during the meeting.
//
import SwiftUI

struct StudioSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @StateObject private var editorLive = ShotEditorLive()
    @State private var showModeration = false
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        content
            .onAppear {
                editorLive.attach(coordinator.phase.isInMeeting ? coordinator.program : nil)
                if let id = coordinator.shotEditorRequest { openRequested(id) }
            }
            // R41.5: a deep link (the Studio panel's "Edit looks") selects that card.
            .onChange(of: coordinator.shotEditorRequest) { _, id in if let id { openRequested(id) } }
            .onChange(of: coordinator.phase.isInMeeting) { _, inMeeting in editorLive.attach(inMeeting ? coordinator.program : nil) }
            .sheet(isPresented: $showModeration) {
                ChatModerationSheet(approveFirst: $coordinator.overlaySettings.approveFirst,
                                    filterOn: $coordinator.overlaySettings.filterOn,
                                    words: coordinator.overlaySettings.ownerWords,
                                    setWords: { coordinator.overlaySettings.ownerWords = $0 },
                                    done: { showModeration = false })
            }
    }

    // MARK: The page

    private var library: ShotLibrary { coordinator.shotLibrary }
    private var startsHere: String {
        StudioSwitchRules.selectedID(savedID: coordinator.startingLookID, startingShot: coordinator.startingShot, library: library)
    }
    private var meetingSees: String? { LookGalleryRules.meetingSeesID(saved: coordinator.meetingCameraID, library: library) }

    /// Nil outside a meeting (nothing to say); inside, how many others are there.
    private var othersInMeeting: Int? {
        coordinator.phase.isInMeeting ? coordinator.zoomChatClient.meetingRoster().filter { !$0.isMyself }.count : nil
    }

    private var content: some View {
        StudioPageContent(
            studioOn: $coordinator.studioOn,
            startWithMeeting: $coordinator.autoRecordOnStart,
            chatOn: Binding(get: { coordinator.overlaySettings.chatOn },
                            set: { coordinator.overlaySettings = RecordLiteRules.settingChat($0, from: coordinator.overlaySettings) }),
            reactionsOn: Binding(get: { coordinator.overlaySettings.reactionsOn },
                                 set: { coordinator.overlaySettings = RecordLiteRules.settingReactions($0, from: coordinator.overlaySettings) }),
            moderate: { showModeration = true },
            looks: LookGalleryRules.cards(library: library, startsHere: startsHere, meetingSees: meetingSees,
                                          secondCameraInUse: coordinator.studioCameraSlots.second != nil, othersInMeeting: othersInMeeting),
            library: library,
            selectedID: startsHere,
            meetingSeesID: meetingSees,
            resetMessage: StudioSwitchRules.resetMessage(customCount: library.saved.filter { !ShotBuiltIns.isBuiltIn($0.id) }.count,
                                                         editedCount: library.saved.filter { ShotBuiltIns.isBuiltIn($0.id) }.count),
            editor: { AnyView(editor($0)) },
            select: { coordinator.startRecordingsHere($0) },
            newLook: newLook,
            lookAction: { action, id in perform(action, on: id) },
            rename: rename,
            resetAll: resetAll)
    }

    // MARK: The inline editor (R41.5)

    private func editor(_ id: String) -> some View {
        ShotEditorView(library: library, live: coordinator.shot,
                       livePicture: editorLive.picture, emptyBoxes: editorLive.emptyBoxes,
                       initialSelection: id,
                       onSave: { design in change("Edit Scene") { $0.save(design) } },
                       onDelete: { id in change("Delete Scene") { $0.delete(id) } },
                       onReset: { id in change("Reset Scene") { $0.reset(id) } },
                       onDraftChanged: { editorLive.setDraft($0) })
            .inline()
            .meetingCamera(coordinator.meetingCameraID)
            .cameraLook(EditorCameraLook(
                shape: $coordinator.webcamShape,
                look: CameraLookModel(background: $coordinator.cameraBackground, backgroundImage: $coordinator.cameraBackgroundImage,
                                      removal: $coordinator.backgroundRemoval, mirror: $coordinator.cameraMirror,
                                      chooseImage: { coordinator.chooseCameraBackgroundImage() })))
    }

    private func openRequested(_ id: String) {
        coordinator.startRecordingsHere(StudioSwitchRules.requestedID(id, library: library))
        coordinator.shotEditorRequest = nil
    }

    // MARK: Changes, with undo

    /// One change to the library, undoable from Settings (Edit > Undo), like Workspaces.
    private func change(_ name: String, _ edit: (inout ShotLibrary) -> Void) {
        var next = coordinator.shotLibrary
        edit(&next)
        apply(next, named: name)
    }

    private func apply(_ next: ShotLibrary, named name: String) {
        let old = coordinator.shotLibrary
        guard next != old else { return }
        coordinator.replaceShotLibrary(next)
        undoManager?.registerUndo(withTarget: coordinator) { _ in apply(old, named: name) }
        undoManager?.setActionName(name)
    }

    // MARK: Scene actions

    private func perform(_ action: LookAction, on id: String) {
        switch action {
        case .startHere:
            coordinator.startRecordingsHere(id)
        case .showToMeeting:
            coordinator.meetingCameraID = id == meetingSees ? "" : id
        case .duplicate:
            var copyID: String?
            change("Duplicate Scene") { lib in copyID = lib.duplicate(id)?.id }
            if let copyID { coordinator.startRecordingsHere(copyID) }
        case .rename:
            break   // the card renames itself in place (`rename`)
        case .delete:
            change("Delete Scene") { $0.delete(id) }
        case .reset:
            change("Reset Scene") { $0.reset(id) }
        case .moveLeft:
            change("Move Scene") { $0.move(id, by: -1) }
        case .moveRight:
            change("Move Scene") { $0.move(id, by: 1) }
        }
    }

    private func rename(_ id: String, _ text: String) {
        guard var design = library.design(id), !ShotBuiltIns.isBuiltIn(id) else { return }
        let name = text.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != design.name else { return }
        design.name = name
        change("Rename Scene") { $0.save(design) }
    }

    /// R41.3: "+ New scene": a custom scene with one camera box, saved at once, selected (so its editor opens).
    private func newLook() {
        var draft = ShotEditorRules.newDraft(existingNames: library.all.map(\.name))
        draft = ShotEditorRules.adding(.camera1, to: draft).design
        change("New Scene") { $0.save(draft) }
        coordinator.startRecordingsHere(draft.id)
    }

    private func resetAll() {
        let old = coordinator.shotLibrary
        coordinator.resetStudioScenes()
        guard coordinator.shotLibrary != old else { return }
        undoManager?.registerUndo(withTarget: coordinator) { _ in apply(old, named: "Reset Scenes") }
        undoManager?.setActionName("Reset Scenes")
    }
}

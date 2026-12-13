//
//  StudioSettingsTab.swift
//
//  Settings -> Studio as one calm page (docs/specs/studio-recording.md, R38; it supersedes the R24 form): camera
//  cards, the gallery of looks, and On the recording. This file is the coordinator adapter: it feeds `StudioPageContent`
//  plain values, runs the sheets (the look editor, the chat moderation) and the look actions. What shows and what each
//  card says is decided by `StudioPageRules`. Everything here can also be changed during the meeting.
//
import AVFoundation
import SwiftUI

struct StudioSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @StateObject private var editorLive = ShotEditorLive()
    @StateObject private var thumbs = StudioCameraThumbs()

    private enum Sheet: Identifiable, Equatable {
        case editor(id: String?)   // nil: a new look
        case moderation
        case addPhone
        var id: String { switch self { case .editor(let id): return "editor-\(id ?? "new")"; case .moderation: return "moderation"; case .addPhone: return "add-phone" } }
    }

    @State private var sheet: Sheet?
    @State private var sources: [CameraSource] = []
    @State private var slots = CameraSlots(main: nil, second: nil)
    @State private var visible = false
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var confirmDelete: String?
    @State private var confirmReset: String?

    var body: some View {
        content
            .onAppear {
                visible = true
                refreshCameras()
                editorLive.attach(coordinator.phase.isInMeeting ? coordinator.program : nil)
                if let id = coordinator.shotEditorRequest { openRequested(id) }
            }
            .onDisappear { visible = false; thumbs.stopAll() }
            .onChange(of: coordinator.shotEditorRequest) { _, id in if let id { openRequested(id) } }
            .onChange(of: coordinator.phase.isInMeeting) { _, inMeeting in editorLive.attach(inMeeting ? coordinator.program : nil) }
            .onChange(of: coordinator.camera2UID) { _, _ in refreshCameras() }
            // R39.1: a phone that connects or goes is one more card, or one less.
            .onReceive(coordinator.wifiCamera.$state.map { $0.phone != nil }.removeDuplicates()) { connected in
                refreshCameras()
                if connected, sheet == .addPhone { sheet = nil }
            }
            .onChange(of: coordinator.cameraDirectorSettings.cameraUIDs) { _, _ in refreshCameras() }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in refreshCameras() }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in refreshCameras() }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .editor(let id): editorSheet(id)
                case .moderation: moderationSheet
                case .addPhone: addPhoneSheet
                }
            }
            .alert("Rename look", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Rename") { commitRename() }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Delete this look?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
                Button("Delete look", role: .destructive) { if let id = confirmDelete { coordinator.deleteShotDesign(id) }; confirmDelete = nil }
            } message: { Text("It leaves the Studio panel. If it is on the recording, the recording goes back to My stage.") }
            .confirmationDialog("Reset this look to its default?", isPresented: Binding(get: { confirmReset != nil }, set: { if !$0 { confirmReset = nil } })) {
                Button("Reset to default", role: .destructive) { if let id = confirmReset { coordinator.resetShotDesign(id) }; confirmReset = nil }
            } message: { Text("Your edits to this built-in look are removed.") }
    }

    // MARK: The page

    private var library: ShotLibrary { coordinator.shotLibrary }
    private var startsHere: String {
        LookGalleryRules.startsHereID(savedID: coordinator.startingLookID, startingShot: coordinator.startingShot, library: library)
    }
    private var meetingSees: String? { LookGalleryRules.meetingSeesID(saved: coordinator.meetingCameraID, library: library) }

    /// Nil outside a meeting (nothing to say); inside, how many others are there.
    private var othersInMeeting: Int? {
        coordinator.phase.isInMeeting ? coordinator.zoomChatClient.meetingRoster().filter { !$0.isMyself }.count : nil
    }

    private var content: some View {
        StudioPageContent(
            cards: CameraCardRules.cards(sources: sources, slots: slots),
            slots: slots,
            looks: LookGalleryRules.cards(library: library, startsHere: startsHere, meetingSees: meetingSees,
                                          secondCameraInUse: slots.second != nil, othersInMeeting: othersInMeeting),
            library: library,
            chatStyle: Binding(get: { coordinator.overlaySettings.chatStyle },
                               set: { coordinator.overlaySettings = StudioPageWords.settingChat($0, from: coordinator.overlaySettings) }),
            startWithMeeting: $coordinator.autoRecordOnStart,
            cameraPicture: { card in AnyView(StudioCameraPicture(card: card, image: thumbs.pictures[card.id])) },
            applySlots: { next in
                coordinator.applyStudioCameraSlots(next)
                refreshCameras()
            },
            addPhone: { sheet = .addPhone },
            disconnectPhone: { coordinator.wifiCamera.disconnect() },
            openLook: { sheet = .editor(id: $0) },
            newLook: { sheet = .editor(id: nil) },
            lookAction: { action, id in perform(action, on: id) },
            moderate: { sheet = .moderation },
            startsHereID: startsHere,
            meetingSeesID: meetingSees)
    }

    // MARK: Cameras

    private func refreshCameras() {
        sources = LocalDeviceResolver.cameraSources(providers: coordinator.cameraSourceProviders)
        slots = coordinator.studioCameraSlots
        // R38.2: live thumbnails only while the tab is on screen.
        thumbs.sync(visible ? Set(sources.filter { $0.kind.isDevice }.map(\.id)) : [])
    }

    // MARK: Sheets

    private func openRequested(_ id: String) {
        sheet = .editor(id: library.design(id) != nil ? id : ShotBuiltIns.myStageID)
        coordinator.shotEditorRequest = nil
    }

    private func editorSheet(_ id: String?) -> some View {
        ShotEditorView(library: library, live: coordinator.shot,
                       livePicture: editorLive.picture, emptyBoxes: editorLive.emptyBoxes,
                       initialSelection: id, startsNew: id == nil,
                       onSave: { coordinator.saveShotDesign($0) },
                       onDelete: { coordinator.deleteShotDesign($0) },
                       onReset: { coordinator.resetShotDesign($0) },
                       onDraftChanged: { editorLive.setDraft($0) })
            .meetingCamera(coordinator.meetingCameraID)
            .cameraLook(EditorCameraLook(
                shape: $coordinator.webcamShape,
                look: CameraLookModel(background: $coordinator.cameraBackground, backgroundImage: $coordinator.cameraBackgroundImage,
                                      removal: $coordinator.backgroundRemoval, mirror: $coordinator.cameraMirror,
                                      chooseImage: { coordinator.chooseCameraBackgroundImage() })))
            .chatCorner($coordinator.overlaySettings.chatCorner)
            .onClose { sheet = nil }
            .padding(20)
            .frame(minWidth: 780, idealWidth: 860, minHeight: 520)
    }

    /// R39.3: the QR code and what the phone is doing; the server listens while this is open.
    private var addPhoneSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(CameraCardRules.addPhoneTitle).font(.system(size: 17, weight: .semibold))
            WifiCameraPanel(model: coordinator.wifiCamera)
            HStack { Spacer(); Button("Done") { sheet = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 480)
        .onAppear { coordinator.wifiCamera.pairing = true; coordinator.syncWifiCamera() }
        .onDisappear { coordinator.wifiCamera.pairing = false; coordinator.syncWifiCamera() }
    }

    private var moderationSheet: some View {
        ChatModerationSheet(approveFirst: $coordinator.overlaySettings.approveFirst,
                            filterOn: $coordinator.overlaySettings.filterOn,
                            words: coordinator.overlaySettings.ownerWords,
                            setWords: { coordinator.overlaySettings.ownerWords = $0 },
                            done: { sheet = nil })
    }

    // MARK: Look actions

    private func perform(_ action: LookAction, on id: String) {
        switch action {
        case .startHere:
            coordinator.startRecordingsHere(id)
        case .showToMeeting:
            coordinator.meetingCameraID = id == meetingSees ? "" : id
        case .duplicate:
            var lib = library
            if let copy = lib.duplicate(id) { coordinator.saveShotDesign(copy) }
        case .rename:
            renameText = library.design(id)?.name ?? ""
            renaming = id
        case .delete:
            confirmDelete = id
        case .reset:
            confirmReset = id
        }
    }

    private func commitRename() {
        defer { renaming = nil }
        guard let id = renaming, var design = library.design(id), !ShotBuiltIns.isBuiltIn(id) else { return }
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        design.name = name
        coordinator.saveShotDesign(design)
    }
}

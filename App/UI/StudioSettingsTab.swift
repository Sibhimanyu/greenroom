//
//  StudioSettingsTab.swift
//
//  Settings -> Studio: how each meeting's recording STARTS (docs/specs/studio-recording.md, R24): the starting
//  shot, whether the meeting gets the recording's picture too, camera and screen as two pictures, the chat and
//  reactions on the recording with their position, and the moderation of the chat. All of it can still change
//  during the meeting in the Studio panel; the overlay and channel choices are the same saved settings the panel
//  edits, so the two stay in step. What shows is decided by `StudioSettingsRules`; dependants fold away (animated),
//  never grey.
//
import SwiftUI

struct StudioSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @StateObject private var editorLive = ShotEditorLive()

    private var style: ChatOverlayStyle { coordinator.overlaySettings.chatStyle }
    private var sharing: Bool { SharePopoutRules.isSharing(coordinator.shareTarget) }

    /// A saved Camera 2 that is not in the list (unplugged, or now the main camera): shown so the picker is not blank.
    private var missingCamera2: String? {
        let id = coordinator.camera2UID
        guard !id.isEmpty, !coordinator.camera2Choices.contains(where: { $0.id == id }) else { return nil }
        return LocalDeviceResolver.cameraName(uid: id) ?? "Saved camera"
    }

    /// R36.1: Camera 2's rows show when some other camera could fill the slot, or one is saved.
    private var showsCamera2: Bool {
        CameraSourceRules.showsCamera2(choices: coordinator.camera2Choices.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) })
            || !coordinator.camera2UID.isEmpty
    }

    private var showsMeetingCamera: Bool {
        MeetingCameraRules.showsRow(camera2Chosen: coordinator.effectiveCamera2UID != nil, saved: coordinator.meetingCameraID)
    }

    /// A saved arrangement that no longer qualifies (deleted, or a screen box added): named so the picker is not blank.
    private var missingArrangement: String? {
        let id = coordinator.meetingCameraID
        guard !id.isEmpty, !MeetingCameraRules.eligible(coordinator.shotLibrary).contains(where: { $0.id == id }) else { return nil }
        return coordinator.shotLibrary.design(id)?.name ?? "Saved arrangement"
    }

    /// R36.1: picking a Camera 2 goes through the slot rules (the same device never fills both slots).
    private var camera2Binding: Binding<String> {
        Binding(get: { coordinator.camera2UID }, set: { coordinator.pickCamera2($0) })
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                .onChange(of: coordinator.shotEditorRequest) { _, id in
                    if id != nil { withAnimation { proxy.scrollTo(Self.shotsAnchor, anchor: .top) } }
                }
                .onAppear {
                    editorLive.attach(coordinator.phase.isInMeeting ? coordinator.program : nil)
                    if coordinator.shotEditorRequest != nil { DispatchQueue.main.async { proxy.scrollTo(Self.shotsAnchor, anchor: .top) } }
                }
                .onChange(of: coordinator.phase.isInMeeting) { _, inMeeting in
                    editorLive.attach(inMeeting ? coordinator.program : nil)
                }
        }
    }

    private static let shotsAnchor = "studio-shots"

    private var form: some View {
        Form {
            Section("Recording studio") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Starting shot")
                    GreenroomSegmented("Starting shot", selection: $coordinator.startingShot, options: StartingShot.allCases) {
                        Text($0.title).font(.system(size: 12))
                    }
                    .fullWidth()
                    Text(StudioSettingsRules.startingShotCaption).font(.caption).foregroundStyle(.secondary)
                }
                // R37: moved here from Devices; the same saved setting as Home's Recording pop-out switch.
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Record automatically with the meeting", isOn: $coordinator.autoRecordOnStart)
                        .help("Off: press Record or \(ShortcutStore.phrase(.toggleRecording)). Files land in Documents/Greenroom.")
                    Text(LaunchDefaults.autoRecordCaption).font(.caption).foregroundStyle(.secondary)
                }
            }

            // R34.1, R36.1: Camera 2, a second camera slot; hidden (never greyed) when no other camera could fill it.
            if showsCamera2 {
                Section("Camera 2") {
                    Picker("Camera 2", selection: camera2Binding) {
                        Text("None").tag("")
                        ForEach(coordinator.camera2Choices) { Text($0.name).tag($0.id) }
                        if let saved = missingCamera2 { Text("\(saved) (not available)").tag(coordinator.camera2UID) }
                    }
                    Text(StudioSettingsRules.camera2Caption(chosen: coordinator.effectiveCamera2UID != nil))
                        .font(.caption).foregroundStyle(.secondary)
                    if let notice = coordinator.cameraSlotNotice {
                        Text(notice).font(.caption).foregroundStyle(Brand.netText)
                    }
                }
            }

            // R36.2: what everyone in the meeting gets as your video: Camera 1 alone, or an arrangement of cameras.
            if showsMeetingCamera {
                Section("Meeting camera") {
                    Picker("Meeting camera", selection: $coordinator.meetingCameraID) {
                        Text(MeetingCameraRules.aloneTitle).tag("")
                        ForEach(MeetingCameraRules.eligible(coordinator.shotLibrary)) { Text($0.name).tag($0.id) }
                        if let gone = missingArrangement { Text("\(gone) (not available)").tag(coordinator.meetingCameraID) }
                    }
                    Text(MeetingCameraRules.caption).font(.caption).foregroundStyle(.secondary)
                    if let line = MeetingCameraRules.sentence(coordinator.meetingCamera.fallback) {
                        Text(line).font(.caption).foregroundStyle(Brand.netText)
                    }
                }
            }

            // R18.10: the camera's look moved here from Home's Camera pop-out; it only matters with share on.
            Section(StudioSettingsRules.cameraLookTitle) {
                Collapsible(hidden: !StudioSettingsRules.showsCameraLook(sharing: sharing)) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(StudioSettingsRules.cameraLookCaption).font(.caption).foregroundStyle(.secondary)
                        HomeCameraLookSection(
                            sharing: true,
                            shape: coordinator.webcamShape,
                            pickShape: { coordinator.webcamShape = $0 },
                            look: CameraLookModel(
                                background: $coordinator.cameraBackground,
                                backgroundImage: $coordinator.cameraBackgroundImage,
                                removal: $coordinator.backgroundRemoval,
                                mirror: $coordinator.cameraMirror,
                                chooseImage: { coordinator.chooseCameraBackgroundImage() }))
                        Toggle(CameraLookRules.mirrorTitle, isOn: $coordinator.cameraMirror)
                            .help(CameraLookRules.mirrorHelp)
                    }
                }
                Collapsible(hidden: StudioSettingsRules.showsCameraLook(sharing: sharing)) {
                    Text("Turn share on to choose how your camera looks in the recording. With share off it is the plain full frame.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Chat and reactions on the recording") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chat")
                    GreenroomSegmented("Chat on the recording",
                                       selection: Binding(get: { style }, set: { coordinator.overlaySettings.chatStyle = $0 }).animatedCollapse(),
                                       options: ChatOverlayStyle.allCases) { Text($0.title).font(.system(size: 12)) }
                        .fullWidth()
                }
                Collapsible(hidden: !StudioSettingsRules.showsChatPosition(style: style)) {
                    Picker("Chat position", selection: $coordinator.overlaySettings.chatCorner) {
                        ForEach(Corner.allCases, id: \.self) { Text(RecordingPanelRules.cornerName($0)).tag($0) }
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Reactions on the recording", isOn: Binding(get: { coordinator.overlaySettings.reactionsOn },
                                                                     set: { coordinator.overlaySettings.reactionsChosen = $0 }))
                    Text(RecordingPanelRules.overlayCaption).font(.caption).foregroundStyle(.secondary)
                }
                Collapsible(hidden: !StudioSettingsRules.showsModeration(style: style)) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Approve before showing", isOn: $coordinator.overlaySettings.approveFirst)
                            Text(RecordingPanelRules.approveCaption).font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Filter words", isOn: $coordinator.overlaySettings.filterOn.animatedCollapse())
                            Text(RecordingPanelRules.filterCaption).font(.caption).foregroundStyle(.secondary)
                        }
                        Collapsible(hidden: !StudioSettingsRules.showsWordList(style: style, filterOn: coordinator.overlaySettings.filterOn)) {
                            FilterWordsEditor(words: coordinator.overlaySettings.ownerWords) {
                                coordinator.overlaySettings.ownerWords = $0
                            }
                        }
                    }
                }
            }

            // R33: the shot editor. Collapsing: nothing in it folds on a toggle of this tab.
            Section("Shots") {
                ShotEditorView(library: coordinator.shotLibrary, live: coordinator.shot,
                               livePicture: editorLive.picture, emptyBoxes: editorLive.emptyBoxes,
                               selectRequest: coordinator.shotEditorRequest,
                               onSave: { coordinator.saveShotDesign($0) },
                               onDelete: { coordinator.deleteShotDesign($0) },
                               onReset: { coordinator.resetShotDesign($0) },
                               onDraftChanged: { editorLive.setDraft($0) },
                               onRequestHandled: { coordinator.shotEditorRequest = nil })
                    .meetingCamera(coordinator.meetingCameraID)
                    .id(Self.shotsAnchor)
                Text(StudioSettingsRules.shotsCaption).font(.caption).foregroundStyle(.secondary)
            }

            Section("Shot keys") {
                Text(StudioSettingsRules.keysLine).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section { EmptyView() } footer: {
                Text(StudioSettingsRules.footer)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

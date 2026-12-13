//
//  ShotEditorView.swift
//  Greenroom
//
//  The shot editor (docs/specs/studio-recording.md, R33.7): a strip of shot cards with "New shot" (the workspace
//  editor's card strip), the shot's name and actions (Duplicate, Delete, Reset to default, Revert, Save), a 16:9
//  canvas of draggable, resizable boxes, and an inspector for the selected box or the canvas. It edits a DRAFT;
//  nothing reaches the Studio panel or the recording until Save (R33.5). Plain values and closures only, so the
//  off-screen render can draw it with sample data; `StudioSettingsTab` is the coordinator adapter.
//
import SwiftUI

/// R38.5: the camera look the editor shows on a main-camera box: its shape, background, removal and mirror. One saved
/// look for every look of the studio, applied to the recording (R29).
struct EditorCameraLook {
    var shape: Binding<WebcamShape>
    var look: CameraLookModel
}

struct ShotEditorView: View {
    let library: ShotLibrary
    /// The program's shot (the card of a live shot says "Live on the recording").
    let live: Shot
    /// The real shot drawn at the preview rate while a meeting runs; nil shows sample placeholders.
    var livePicture: CGImage?
    /// Roles that have nothing right now, by box id of the draft, in a live meeting.
    var emptyBoxes: Set<String> = []
    /// A shot to select (the Studio panel's "Edit shots..." link); handled once.
    var selectRequest: String?
    var onSave: (ShotDesign) -> Void = { _ in }
    var onDelete: (String) -> Void = { _ in }
    var onReset: (String) -> Void = { _ in }
    /// The draft that is on the canvas, for the live feed (nil when there is none).
    var onDraftChanged: (ShotDesign?) -> Void = { _ in }
    var onRequestHandled: () -> Void = {}
    /// R36.2: the shot chosen as the meeting camera (its card says "Meeting camera"); empty is Camera 1 alone.
    var meetingCameraID: String = ""
    /// R38.5: the camera look controls on a main-camera box; nil hides them.
    var cameraLook: EditorCameraLook?
    /// R38.5: the Chat box's corner (the setting the old chat position row held); nil hides it.
    var chatCorner: Binding<Corner>?
    /// R38: in the Settings sheet the gallery on the page is the list, so the card strip is not shown.
    var showsStrip = true
    /// R38: open on a new look (the page's "+ New look").
    var startsNew = false
    /// R38: the sheet's Done button.
    var onClose: (() -> Void)?
    /// R41.5: shown inline on the Studio page: no strip, no Save footer; every edit is saved by itself after a short pause
    /// (so a drag is never half-saved), and the page's undo takes it back.
    var inline = false
    /// R41.5: the chat and reactions style (Off / Comments / Window) and the Moderate link, on the Chat box's inspector.
    var chatStyle: Binding<ChatOverlayStyle>?
    var moderate: (() -> Void)?

    /// R36.2: the shot chosen as the meeting camera.
    func meetingCamera(_ id: String) -> Self { var copy = self; copy.meetingCameraID = id; return copy }
    func cameraLook(_ look: EditorCameraLook?) -> Self { var copy = self; copy.cameraLook = look; return copy }
    func chatCorner(_ corner: Binding<Corner>?) -> Self { var copy = self; copy.chatCorner = corner; return copy }
    func noStrip() -> Self { var copy = self; copy.showsStrip = false; return copy }
    func onClose(_ close: @escaping () -> Void) -> Self { var copy = self; copy.onClose = close; return copy }
    func inline(_ on: Bool = true) -> Self { var copy = self; copy.inline = on; copy.showsStrip = !on; return copy }
    func chatStyle(_ style: Binding<ChatOverlayStyle>?, moderate: (() -> Void)?) -> Self {
        var copy = self; copy.chatStyle = style; copy.moderate = moderate; return copy
    }

    @State private var session: ShotEditorRules.Session
    @State private var selectedBox: String?
    @State private var confirmDelete = false
    @State private var confirmReset = false
    @State private var commitTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(library: ShotLibrary, live: Shot, livePicture: CGImage? = nil, emptyBoxes: Set<String> = [], selectRequest: String? = nil,
         initialSelection: String? = nil, initialBox: String? = nil, startsNew: Bool = false,
         onSave: @escaping (ShotDesign) -> Void = { _ in }, onDelete: @escaping (String) -> Void = { _ in },
         onReset: @escaping (String) -> Void = { _ in }, onDraftChanged: @escaping (ShotDesign?) -> Void = { _ in },
         onRequestHandled: @escaping () -> Void = {}) {
        self.library = library
        self.live = live
        self.livePicture = livePicture
        self.emptyBoxes = emptyBoxes
        self.selectRequest = selectRequest
        self.onSave = onSave; self.onDelete = onDelete; self.onReset = onReset
        self.onDraftChanged = onDraftChanged; self.onRequestHandled = onRequestHandled
        // The shot on air if it is one of the list, else the first.
        let start = initialSelection ?? selectRequest ?? {
            if case .design(let d) = live { return d.id }
            return ShotBuiltIns.activeSpeakerID
        }()
        let design = library.design(start) ?? library.all[0]
        self.startsNew = startsNew
        _session = State(initialValue: startsNew
            ? ShotEditorRules.Session(new: ShotEditorRules.newDraft(existingNames: library.all.map(\.name)))
            : ShotEditorRules.Session(editing: design))
        _selectedBox = State(initialValue: initialBox)
    }

    private var draft: Binding<ShotDesign> { Binding(get: { session.draft }, set: { session.draft = $0 }) }
    private var isBuiltIn: Bool { ShotBuiltIns.isBuiltIn(session.draft.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsStrip { strip }
            header
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    canvasToolbar
                    ShotEditorCanvas(draft: draft, selection: $selectedBox, picture: livePicture, emptyBoxes: emptyBoxes)
                        .frame(minWidth: 320)
                    if session.draft.boxes.isEmpty {
                        Text(ShotDesign.emptyHint).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                inspector.frame(width: 260)
            }
            if !inline { footer }
        }
        .onChange(of: session.draft) { _, now in
            onDraftChanged(now.boxes.isEmpty ? nil : now)
            if inline { scheduleCommit() }
        }
        .onChange(of: selectRequest) { _, id in handle(request: id) }
        .onAppear { handle(request: selectRequest); onDraftChanged(session.draft.boxes.isEmpty ? nil : session.draft) }
        .onDisappear {
            commitTask?.cancel()
            if inline { commitNow() }   // a pause that never came: keep the edit
            onDraftChanged(nil)
        }
        .onChange(of: library) { _, now in
            // A save (or reset, delete) elsewhere: show what is stored, unless the draft has unsaved changes.
            guard !session.isDirty else { return }
            if let d = now.design(session.draft.id) { session = .init(editing: d) } else if !session.isNew { choose(ShotBuiltIns.myStageID) }
        }
        .confirmationDialog("Delete \u{201C}\(session.draft.name)\u{201D}?", isPresented: $confirmDelete) {
            Button("Delete scene", role: .destructive) { delete() }
        } message: { Text("It leaves the Scenes panel. If it is on the recording, the recording goes back to My stage.") }
        .confirmationDialog("Reset \u{201C}\(session.draft.name)\u{201D} to its default?", isPresented: $confirmReset) {
            Button("Reset to default", role: .destructive) { reset() }
        } message: { Text("Your edits to this built-in scene are removed.") }
    }

    // MARK: The strip

    private var cardList: [ShotDesign] { library.all }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(cardList) { design in
                    let isThis = design.id == session.draft.id && !session.isNew
                    LayoutCard(title: isThis ? session.draft.name : design.name, selected: isThis, isRenaming: false, draft: .constant(""),
                               select: { choose(design.id) }, beginRename: nil, commitRename: {}, cancelRename: {},
                               selectedValue: "Editing", caption: ShotEditorRules.caption(design.id, library: library, live: live, meetingCameraID: meetingCameraID),
                               reserveCaption: true) {
                        ShotThumbnail(design: isThis ? session.draft : design).frame(height: 63)
                    }
                    .id(design.id)
                }
                if session.isNew {
                    LayoutCard(title: session.draft.name, selected: true, isRenaming: false, draft: .constant(""), select: {},
                               beginRename: nil, commitRename: {}, cancelRename: {}, selectedValue: "Editing",
                               caption: "Not saved", reserveCaption: true) {
                        ShotThumbnail(design: session.draft).frame(height: 63)
                    }
                } else {
                    LayoutCard(title: "New scene", selected: false, isRenaming: false, draft: .constant(""), select: newShot,
                               beginRename: nil, commitRename: {}, cancelRename: {}, reserveCaption: true) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            Image(systemName: "plus").font(.system(size: 18, weight: .light)).foregroundStyle(.secondary)
                        }
                        .frame(height: 63)
                    }
                    .help("Make a new scene from boxes that name roles, such as the active speaker or the shared screen.")
                }
            }
            .padding(3)
        }
        .scrollClipDisabled()
    }

    // MARK: Header: name and actions

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if isBuiltIn {
                    Text(session.draft.name).font(.headline)
                    Text("Built in").font(.caption).foregroundStyle(.secondary)
                } else {
                    TextField("Name", text: draft.name).labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.leading)
                        .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: 240, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))   // R43.3: leading, like Workspaces
                }
                Spacer(minLength: 0)
                if !session.isNew {
                    Button("Duplicate") { duplicate() }
                    if library.canDelete(session.draft.id) { Button("Delete\u{2026}", role: .destructive) { confirmDelete = true } }
                    if library.canReset(session.draft.id) { Button("Reset to default\u{2026}") { confirmReset = true } }
                } else {
                    Button("Discard", role: .destructive) { choose(ShotBuiltIns.activeSpeakerID) }
                }
            }
            Text(ShotEditorRules.keyLine(for: session.draft.id, library: library))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Canvas toolbar

    private var canvasToolbar: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(ShotRole.allCases, id: \.self) { role in
                    Button(role.title) { add(role) }
                }
            } label: { Label("Add box", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Add a box that shows a role: the active speaker, the shared screen, the chat and so on.")
            Spacer(minLength: 0)
            if let id = selectedBox {
                zButton("square.2.layers.3d.top.filled", "Bring to front", .toFront, id)
                zButton("arrow.up.square", "Bring forward", .forward, id)
                zButton("arrow.down.square", "Send back", .back, id)
                zButton("square.2.layers.3d.bottom.filled", "Send to back", .toBack, id)
                Button { removeBox(id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete the box (Backspace)")
            }
        }
        .controlSize(.small)
    }

    private func zButton(_ symbol: String, _ help: String, _ move: ShotEditorRules.ZMove, _ id: String) -> some View {
        Button { session.draft = ShotEditorRules.reordering(id, move, in: session.draft) } label: { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .disabled(!ShotEditorRules.canMove(move, id, in: session.draft))
            .help(help)
    }

    // MARK: Inspector

    @ViewBuilder private var inspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let id = selectedBox, let i = session.draft.boxes.firstIndex(where: { $0.id == id }) {
                boxInspector(i)
            } else {
                canvasInspector
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    @ViewBuilder private func boxInspector(_ i: Int) -> some View {
        let box = session.draft.boxes[i]
        Text("Box").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8).foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 4) {
            Text("Shows").font(.callout)
            Picker("Shows", selection: Binding(get: { box.role }, set: { setRole($0, at: i) })) {
                ForEach(ShotRole.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            Text(box.role.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // R38.5: the camera's own look (shape, background, mirror) lives on its box.
        if let cameraLook, box.role == .camera1 {
            cameraLookControls(cameraLook)
        }
        Collapsible(hidden: !ShotEditorRules.showsLook(box.role)) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text("Rounding").font(.callout); Spacer(); Text("\(ShotEditorRules.roundingPercent(box.radius))%").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                    Slider(value: Binding(get: { box.radius }, set: { session.draft.boxes[i].radius = $0 }), in: 0...1)
                }
                Toggle("Border", isOn: Binding(get: { box.border }, set: { session.draft.boxes[i].border = $0 }))
                Collapsible(hidden: !ShotEditorRules.showsFit(box.role)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Picture").font(.callout)
                        GreenroomSegmented("Picture", selection: Binding(get: { box.fit }, set: { session.draft.boxes[i].fit = $0 }).animatedCollapse(),
                                           options: ShotFit.allCases) { Text($0.title).font(.system(size: 12)) }
                            .fullWidth()
                        Text(box.fit == .fill ? "Covers the box, cropped to it." : "The whole picture shows inside the box.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Collapsible(hidden: !ShotEditorRules.showsFollowSpeaker(box.role)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(ShotEditorRules.followSpeakerTitle, isOn: Binding(get: { box.follows }, set: { session.draft.boxes[i].followSpeaker = $0 ? true : nil }))
                        Text(ShotEditorRules.followSpeakerCaption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Collapsible(hidden: !ShotEditorRules.showsNameChip(box.role)) {
                    Toggle("Name chip", isOn: Binding(get: { box.nameChip }, set: { session.draft.boxes[i].nameChip = $0 }))
                }
            }
        }
        Collapsible(hidden: ShotEditorRules.showsLook(box.role)) {
            VStack(alignment: .leading, spacing: 8) {
                Text(box.role == .chat ? "The chat shows in this box, in the style chosen here."
                                       : "Reactions float up inside this box.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if box.role == .chat, let style = chatStyle {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(StudioPageWords.chatTitle).font(.callout)
                        GreenroomSegmented(StudioPageWords.chatTitle, selection: style.animatedCollapse(), options: StudioPageWords.chatChoices) {
                            Text(StudioPageWords.chatSegment($0)).font(.system(size: 12))
                        }
                        .fullWidth()
                        HStack(spacing: 4) {
                            Text(StudioPageWords.chatDetail(style.wrappedValue)).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if StudioPageWords.showsModerate(style: style.wrappedValue), let moderate {
                                Button(StudioPageWords.moderate) { moderate() }
                                    .buttonStyle(.plain).font(.caption).foregroundStyle(Brand.link)
                            }
                        }
                    }
                }
                if box.role == .chat, let corner = chatCorner {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Messages sit").font(.callout)
                        Picker("Messages sit", selection: corner) {
                            ForEach(Corner.allCases, id: \.self) { Text(RecordingPanelRules.cornerName($0)).tag($0) }
                        }
                        .labelsHidden()
                        Text("Which corner of the Chat box the messages gather in.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private static let editorShapes: [WebcamShape] = [.square, .roundedRectangle, .circle, .cutout]

    @ViewBuilder private func cameraLookControls(_ c: EditorCameraLook) -> some View {
        let shape = c.shape.wrappedValue
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Camera look").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("Shape").font(.callout)
                Picker("Shape", selection: c.shape) {
                    ForEach(Self.editorShapes + (Self.editorShapes.contains(shape) ? [] : [shape]), id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
            }
            CameraLookContent(look: c.look, shape: shape)
            Text("The same camera look in every scene, on the recording. The meeting gets your plain camera.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var canvasInspector: some View {
        Text("Canvas").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8).foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 4) {
            Text("Background").font(.callout)
            GreenroomSegmented("Background",
                               selection: Binding(get: { session.draft.background.kind }, set: { session.draft.background.kind = $0 }).animatedCollapse(),
                               options: ShotBackground.Kind.allCases) { Text($0.title).font(.system(size: 12)) }
                .fullWidth()
        }
        Collapsible(hidden: !ShotEditorRules.showsColours(session.draft.background)) {
            HStack(spacing: 8) {
                ForEach(ShotColour.allCases, id: \.self) { c in
                    let on = session.draft.background.colour == c
                    Button { session.draft.background.colour = c } label: {
                        Circle().fill(Color(.sRGB, red: c.rgb.red, green: c.rgb.green, blue: c.rgb.blue))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(on ? Brand.green : Color(nsColor: .separatorColor), lineWidth: on ? 2 : 1))
                    }
                    .buttonStyle(.plain).help(c.title)
                    .accessibilityLabel(c.title).accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
        }
        Collapsible(hidden: ShotEditorRules.showsColours(session.draft.background)) {
            Text("A blurred copy of the shared screen fills the canvas. With nothing shared it is the colour.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Text("Select a box to change what it shows.").font(.caption).foregroundStyle(.secondary)
    }

    // MARK: Footer: Save

    private var footer: some View {
        HStack(spacing: 8) {
            if session.isDirty || session.isNew {
                Text(ShotEditorRules.notSavedLine).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let onClose { Button(session.isDirty || session.isNew ? "Cancel" : "Done", action: onClose).keyboardShortcut(.cancelAction) }
            if session.isDirty && !session.isNew { Button("Revert") { revert() } }
            Button("Save") { save() }
                .buttonStyle(.borderedProminent)
                .disabled(!session.canSave)
                .keyboardShortcut("s", modifiers: .command)
        }
        .controlSize(.regular)
    }

    // MARK: Actions

    private func handle(request id: String?) {
        guard let id else { return }
        choose(id)
        onRequestHandled()
    }

    private func choose(_ id: String) {
        guard let d = library.design(id) else { return }
        session = .init(editing: d)
        selectedBox = nil
    }

    private func newShot() {
        session = .init(new: ShotEditorRules.newDraft(existingNames: library.all.map(\.name)))
        selectedBox = nil
    }

    private func add(_ role: ShotRole) {
        let r = ShotEditorRules.adding(role, to: session.draft)
        session.draft = r.design
        selectedBox = r.boxID
    }

    private func removeBox(_ id: String) {
        let next = ShotEditorRules.selectionAfterRemoving(id, from: session.draft)
        session.draft = ShotEditorRules.removing(id, from: session.draft)
        selectedBox = next
    }

    private func setRole(_ role: ShotRole, at i: Int) {
        session.draft.boxes[i].role = role
        // A new role starts with the fit that suits it.
        session.draft.boxes[i].fit = role.defaultFit
    }

    /// R41.5: save after the last change has rested for half a second.
    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { commitNow() }
        }
    }

    private func commitNow() {
        guard session.isDirty, session.draft.canSave else { return }
        save()
    }

    private func save() {
        guard session.canSave else { return }
        var d = session.draft
        d.name = d.name.trimmingCharacters(in: .whitespaces)
        onSave(d)
        session = .init(editing: d)
    }

    private func revert() {
        if let o = session.original { session = .init(editing: o) }
        selectedBox = nil
    }

    private func duplicate() {
        var lib = library
        guard let copy = lib.duplicate(session.draft.id) else { return }
        // Saving the copy is an ordinary save: the coordinator stores it and the list follows.
        onSave(copy)
        session = .init(editing: copy)
        selectedBox = nil
    }

    private func delete() {
        let id = session.draft.id
        onDelete(id)
        choose(ShotBuiltIns.myStageID)
    }

    private func reset() {
        let id = session.draft.id
        onReset(id)
        if let d = ShotBuiltIns.design(id) { session = .init(editing: d) }
    }
}

// MARK: Thumbnail

/// A card's picture of a shot: the canvas colour with each box as a rounded rectangle, in neutral tokens.
struct ShotThumbnail: View {
    let design: ShotDesign

    var body: some View {
        GeometryReader { geo in
            let c = design.background.colour.rgb
            ZStack(alignment: .topLeading) {
                Color(.sRGB, red: c.red, green: c.green, blue: c.blue)
                if design.background.kind == .blurOfShare {
                    LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                ForEach(design.boxes) { box in
                    let r = box.clamped.rect
                    RoundedRectangle(cornerRadius: CGFloat(box.radius) * min(r.w, r.h) * min(geo.size.width, geo.size.height) / 2 + 1, style: .continuous)
                        .fill(.white.opacity(box.role.isOverlay ? 0.22 : 0.4))
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white.opacity(box.border ? 0.9 : 0.25), lineWidth: 0.75))
                        .frame(width: r.w * geo.size.width, height: r.h * geo.size.height)
                        .offset(x: r.x * geo.size.width, y: r.y * geo.size.height)
                }
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

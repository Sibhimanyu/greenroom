//
//  StudioPage.swift
//
//  Settings > Studio, built like Settings > Workspaces (docs/specs/studio-recording.md, R41; it supersedes R38's layout):
//  a grouped Form. "At start" (with Reset to defaults and the Scenes switch at its right) holds a strip of scene cards, one
//  per scene in the saved order, each with its number key; the chosen card is the scene recordings start on. With the
//  switch on, the chosen scene's editor shows inline in the next section and edits save by themselves. With it off the
//  strip and editor fold away and a line says the recording is My stage. A small last section holds "Start recording
//  with the meeting". Plain values and closures only, so the off-screen render draws it with sample data;
//  `StudioSettingsTab` is the coordinator adapter. What each card says and which menu items exist is decided by
//  `StudioPageRules` (`LookGalleryRules`, `StudioSwitchRules`, `SceneKeyRules`).
//
import SwiftUI

struct StudioPageContent: View {
    @Binding var studioOn: Bool
    @Binding var startWithMeeting: Bool
    /// R44.6: two plain, independent switches, and the Moderate link under the Chat one.
    @Binding var chatOn: Bool
    @Binding var reactionsOn: Bool
    /// R60.5: how your camera is drawn where it sits over your screen in the recording.
    var cameraShape: Binding<RecordingCameraShape> = .constant(.rounded)
    var moderate: () -> Void = {}
    let looks: [LookCard]
    let library: ShotLibrary
    /// The scene recordings start on: the selected card, and the one whose editor shows.
    var selectedID = ""
    /// What a reset costs, in words (`StudioSwitchRules.resetMessage`).
    var resetMessage = ""
    /// The picture on a scene card.
    var lookPicture: (ShotDesign) -> AnyView = { AnyView(SceneSchematic(design: $0)) }
    /// The inline editor for a scene id.
    var editor: (String) -> AnyView = { _ in AnyView(EmptyView()) }
    var select: (String) -> Void = { _ in }
    var newLook: () -> Void = {}
    var lookAction: (LookAction, String) -> Void = { _, _ in }
    var rename: (String, String) -> Void = { _, _ in }
    var resetAll: () -> Void = {}

    @State private var renamingID: String?
    @State private var renameDraft = ""
    @State private var deleteCandidate: String?
    @State private var resetCandidate: String?
    @State private var confirmResetAll = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var anim: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }

    var body: some View {
        Form {
            Section {
                Collapsible(hidden: !studioOn) {
                    VStack(alignment: .leading, spacing: 10) {
                        strip
                        Text(LookGalleryRules.hint).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }
                Collapsible(hidden: studioOn) {
                    Text(StudioSwitchRules.offCaption).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                }
            } header: {
                HStack {
                    Text(StudioSwitchRules.sectionHeader)
                    Spacer()
                    Button(StudioSwitchRules.resetTitle) { confirmResetAll = true }
                        .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
                        .help(StudioSwitchRules.resetHelp)
                        .padding(.trailing, 8)
                    Toggle(StudioSwitchRules.title, isOn: $studioOn.animatedCollapse())
                        .toggleStyle(.switch).controlSize(.small).font(.callout)
                        .help(StudioSwitchRules.switchHelp)
                }
            }

            if studioOn, library.design(selectedID) != nil {
                Section {
                    editor(selectedID).id(selectedID).padding(.vertical, 4)
                }
            }

            Section {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StudioPageWords.startTitle)
                        Text(StudioPageWords.startDetail).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Toggle(StudioPageWords.startTitle, isOn: $startWithMeeting).labelsHidden().toggleStyle(.switch)
                }
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StudioPageWords.chatTitle)
                        Text(StudioPageWords.chatDetail).font(.callout).foregroundStyle(.secondary)
                        Collapsible(hidden: !StudioPageWords.showsModerate(chatOn: chatOn)) {
                            Button(StudioPageWords.moderate) { moderate() }
                                .buttonStyle(.plain).font(.callout).foregroundStyle(Brand.link)
                        }
                    }
                    Spacer(minLength: 12)
                    Toggle(StudioPageWords.chatTitle, isOn: $chatOn.animatedCollapse()).labelsHidden().toggleStyle(.switch)
                }
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StudioPageWords.reactionsTitle)
                        Text(StudioPageWords.reactionsDetail).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Toggle(StudioPageWords.reactionsTitle, isOn: $reactionsOn).labelsHidden().toggleStyle(.switch)
                }
                CameraShapeRow(shape: cameraShape)
            } header: {
                Text(StudioSwitchRules.recordingHeader)
            }
        }
        .environment(\.recordingCameraShape, cameraShape.wrappedValue)
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onExitCommand { renamingID = nil }
        .confirmationDialog("Delete \u{201C}\(name(of: deleteCandidate))\u{201D}?",
                            isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }),
                            titleVisibility: .visible) {
            Button("Delete scene", role: .destructive) { if let id = deleteCandidate { withAnimation(anim) { lookAction(.delete, id) } }; deleteCandidate = nil }
        } message: { Text("It leaves the Recording panel. If it is on the recording, the recording goes back to Me.") }
        .confirmationDialog("Reset \u{201C}\(name(of: resetCandidate))\u{201D} to its default?",
                            isPresented: Binding(get: { resetCandidate != nil }, set: { if !$0 { resetCandidate = nil } }),
                            titleVisibility: .visible) {
            Button("Reset to default", role: .destructive) { if let id = resetCandidate { lookAction(.reset, id) }; resetCandidate = nil }
        } message: { Text("Your edits to this built-in scene are removed.") }
        .alert("Reset scenes to the defaults?", isPresented: $confirmResetAll) {
            Button("Reset", role: .destructive) { withAnimation(anim) { resetAll() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(resetMessage) }
    }

    private func name(of id: String?) -> String { id.flatMap { library.design($0)?.name } ?? "" }

    // MARK: The strip

    private var strip: some View {
        CardStrip(activeID: selectedID) {
            ForEach(looks) { card in lookCard(card) }
            LayoutCard(title: StudioSwitchRules.newScene, selected: false, isRenaming: false, draft: .constant(""),
                       select: newLook, beginRename: nil, commitRename: {}, cancelRename: {}) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    Image(systemName: "plus").font(.system(size: 18, weight: .light)).foregroundStyle(.secondary)
                }
                .frame(height: Self.pictureHeight)
            }
            .help("Make a new scene from boxes that name roles, such as the active speaker or the shared screen.")
            .contextMenu { Button(StudioSwitchRules.resetTitle) { confirmResetAll = true } }
        }
    }

    private static let pictureHeight: CGFloat = 63

    private func lookCard(_ card: LookCard) -> some View {
        let design = library.design(card.id)
        let caption = card.note   // R48: no "Meeting sees this" badge; scenes are for the recording
        return LayoutCard(title: card.name, selected: card.id == selectedID,
                          isRenaming: renamingID == card.id, draft: $renameDraft,
                          select: { select(card.id) },
                          beginRename: ShotBuiltIns.isBuiltIn(card.id) ? nil : { beginRename(card) },
                          commitRename: { commitRename() }, cancelRename: { renamingID = nil },
                          selectedValue: "Recordings start here", caption: caption,
                          reserveCaption: looks.contains { $0.note != nil },
                          captionColor: .secondary,
                          keyBadge: card.key, dimmed: card.note != nil) {
            Group {
                if let design { lookPicture(design) } else { Color.secondary.opacity(0.15) }
            }
            .frame(height: Self.pictureHeight)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        }
        .contextMenu {
            if let design {
                ForEach(LookGalleryRules.menu(for: design, library: library, startsHere: selectedID), id: \.title) { item in
                    Button(item.title) { act(item.action, card) }
                        .disabled(!item.enabled)
                        .help(item.reason ?? "")
                }
            }
        }
        .id(card.id)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private func act(_ action: LookAction, _ card: LookCard) {
        switch action {
        case .rename: beginRename(card)
        case .delete: deleteCandidate = card.id
        case .reset: resetCandidate = card.id
        default: withAnimation(anim) { lookAction(action, card.id) }
        }
    }

    private func beginRename(_ card: LookCard) {
        renameDraft = card.name
        renamingID = card.id
    }

    private func commitRename() {
        guard let id = renamingID else { return }
        renamingID = nil
        rename(id, renameDraft)
    }
}

// MARK: The chat moderation sheet

/// R38.4: the "Moderate..." sheet: approve first, filter words and the owner's words.
struct ChatModerationSheet: View {
    @Binding var approveFirst: Bool
    @Binding var filterOn: Bool
    let words: [String]
    var setWords: ([String]) -> Void = { _ in }
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(StudioPageWords.moderateTitle).font(.title3.weight(.semibold))
            Text(StudioPageWords.moderateNote).font(.system(size: 12)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Approve before showing", isOn: $approveFirst)
                Text(RecordingPanelRules.approveCaption).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Filter words", isOn: $filterOn.animatedCollapse())
                Text(RecordingPanelRules.filterCaption).font(.caption).foregroundStyle(.secondary)
            }
            Collapsible(hidden: !filterOn) {
                FilterWordsEditor(words: words, commit: setWords)
            }
            HStack { Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction) }
        }
        .padding(22).frame(width: 400)
    }
}

// MARK: Scene cards drawn like the Workspaces cards

/// A scene card's picture in the Workspaces style (owner, 2026-12-13): the frame as a faint rounded area, each box a
/// flat piece with one symbol saying what it shows. Your own cameras are green like the camera on a workspace card;
/// other people and the grid are dark like a meeting window; a screen and the chat are light like an app window.
/// No sample people, no colours from the design.
struct SceneSchematic: View {
    let design: ShotDesign
    @Environment(\.recordingCameraShape) private var cameraShape

    /// R60.5, R60.7, R115.6: a box that shows my camera over a box behind it shows the chosen shape, exactly where the
    /// recording draws it (`ShotOutlineRules`); any other box is the plain piece.
    private func shape(of box: ShotBox) -> RecordingCameraShape {
        guard let at = design.boxes.firstIndex(where: { $0.id == box.id }) else { return .rounded }
        return ShotOutlineRules.cardShape(boxAt: at, in: design, chosen: cameraShape)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(.sRGB, red: PictureLook.backdrop.red, green: PictureLook.backdrop.green, blue: PictureLook.backdrop.blue))
                ForEach(design.boxes) { box in
                    let r = box.clamped.rect
                    let frame = CGRect(x: r.x * geo.size.width, y: r.y * geo.size.height,
                                       width: r.w * geo.size.width, height: r.h * geo.size.height)
                    // R71: radius from the box's own size, border from the card's height; flush boxes square.
                    let look = PictureLookRules.boxLook(rect: r, canvas: geo.size, overlay: box.role.isOverlay)
                    piece(box.role, size: frame.size, shape: shape(of: box), look: look)
                        .frame(width: max(frame.width, 0), height: max(frame.height, 0))
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// A flat piece with the one look's rounding and border.
    private func plate(_ fill: Color, _ look: PictureLookRules.BoxLook) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: look.radius, style: .continuous).fill(fill)
            if look.borderWidth > 0 {
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .strokeBorder(.white.opacity(PictureLook.borderWhite), lineWidth: look.borderWidth)
            }
        }
    }

    private enum Tone { case mine, meeting, window }

    private static func tone(_ role: ShotRole) -> Tone {
        switch role {
        case .myCamera, .mainCamera, .secondCamera: return .mine
        case .activeSpeaker, .secondSpeaker, .sharer, .everyoneGrid: return .meeting
        case .myScreen, .share, .chat, .reactions: return .window
        }
    }

    static func symbol(_ role: ShotRole) -> String {
        switch role {
        case .myCamera, .mainCamera, .secondCamera: return "video.fill"
        case .activeSpeaker: return "person.wave.2.fill"
        case .secondSpeaker, .sharer: return "person.fill"
        case .everyoneGrid: return "square.grid.3x2.fill"
        case .myScreen: return "display"
        case .share: return "rectangle.on.rectangle"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .reactions: return "heart.fill"
        }
    }

    @ViewBuilder private func piece(_ role: ShotRole, size: CGSize, shape: RecordingCameraShape = .rounded, look: PictureLookRules.BoxLook) -> some View {
        let side = min(size.width, size.height)
        let tone = Self.tone(role)
        // R115.6: the Sharer's camera can be yours (when you share), so its card wears the chosen shape too, in the
        // meeting's dark rather than your green (whose camera it is is not known here).
        let sharerWears = role == .sharer && shape != .rounded
        ZStack {
            switch tone {
            case .meeting where sharerWears && shape == .circle:
                Circle().fill(Color.white.opacity(0.16)).frame(width: side, height: side)
            case .meeting where sharerWears && shape == .cutout:
                Image(systemName: "person.fill").resizable().scaledToFit().frame(width: side * 0.8, height: side * 0.8)
                    .foregroundStyle(Color.white.opacity(0.85)).shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
            case .mine where shape == .circle:
                Circle().fill(Brand.green.opacity(0.55)).frame(width: side, height: side)
                Circle().strokeBorder(Brand.green, lineWidth: 0.75).frame(width: side, height: side)
            case .mine where shape == .cutout:
                // Just the person: no plate, a soft shadow.
                Image(systemName: "person.fill").resizable().scaledToFit().frame(width: side * 0.8, height: side * 0.8)
                    .foregroundStyle(Brand.green).shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
            case .mine:
                plate(Brand.green.opacity(0.55), look)
            case .meeting:
                plate(Color.white.opacity(0.16), look)
            case .window:
                plate(Color(nsColor: .controlBackgroundColor), look)
            }
            if side > 12, !((tone == .mine || sharerWears) && shape == .cutout) {
                Image(systemName: Self.symbol(role))
                    .resizable().scaledToFit()
                    .frame(width: min(side * 0.42, 22), height: min(side * 0.42, 22))
                    .foregroundStyle(tone == .window ? Color.secondary : Color.white.opacity(0.85))
            }
        }
    }
}

// MARK: Sample pictures (no real frames, ever)

/// A look drawn as the boxes it names, filled with flat sample pictures: a person for a camera role, a slide for a
/// screen, a grid of people, chat lines. Sample art only; in the app the same shapes stand in for the real picture.
struct LookSamplePicture: View {
    let design: ShotDesign

    var body: some View {
        GeometryReader { geo in
            let c = design.background.colour.rgb
            ZStack(alignment: .topLeading) {
                Color(.sRGB, red: c.red, green: c.green, blue: c.blue)
                ForEach(design.boxes) { box in
                    let r = box.clamped.rect
                    let w = r.w * geo.size.width, h = r.h * geo.size.height
                    SampleRoleArt(role: box.role, variant: abs(box.id.hashValue) % 3)
                        .frame(width: w, height: h)
                        .clipShape(RoundedRectangle(cornerRadius: CGFloat(box.radius) * min(w, h) / 2, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: CGFloat(box.radius) * min(w, h) / 2, style: .continuous)
                            .strokeBorder(.white.opacity(box.border ? 0.85 : 0), lineWidth: 1))
                        .offset(x: r.x * geo.size.width, y: r.y * geo.size.height)
                }
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct SampleRoleArt: View {
    let role: ShotRole
    var variant = 0

    private static let rooms: [Color] = [
        Color(.sRGB, red: 0.74, green: 0.70, blue: 0.62), Color(.sRGB, red: 0.66, green: 0.72, blue: 0.64),
        Color(.sRGB, red: 0.62, green: 0.66, blue: 0.74),
    ]
    private static let tops: [Color] = [
        Color(.sRGB, red: 0.24, green: 0.38, blue: 0.56), Color(.sRGB, red: 0.34, green: 0.28, blue: 0.52),
        Color(.sRGB, red: 0.58, green: 0.24, blue: 0.30),
    ]

    var body: some View {
        switch role {
        case .myCamera, .mainCamera, .secondCamera:
            // A camera role carries a small camera glyph, so it reads apart from a person on the people shots.
            person(variant: 0).overlay(alignment: .topLeading) { cameraGlyph }
        case .activeSpeaker, .secondSpeaker, .sharer:
            person(variant: variant)
        case .myScreen, .share:
            slide
        case .everyoneGrid:
            GeometryReader { g in
                let w = g.size.width / 3, h = g.size.height / 2
                ForEach(0..<6, id: \.self) { i in
                    person(variant: i % 3).frame(width: w, height: h).offset(x: CGFloat(i % 3) * w, y: CGFloat(i / 3) * h)
                }
            }
        case .chat:
            ZStack(alignment: .topLeading) {
                Color.white.opacity(0.85)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule().fill(Color.black.opacity(0.35)).frame(width: CGFloat(34 - i * 6), height: 3)
                    }
                }.padding(5)
            }
        case .reactions:
            ZStack { Color.clear; Circle().fill(Color.yellow.opacity(0.85)).frame(width: 10, height: 10) }
        }
    }

    private var cameraGlyph: some View {
        GeometryReader { g in
            let side = min(max(min(g.size.width, g.size.height) * 0.2, 9), 18)
            // A little camera drawn from shapes (a body and a lens), so it needs no symbol name.
            HStack(spacing: side * 0.06) {
                RoundedRectangle(cornerRadius: side * 0.12, style: .continuous).frame(width: side * 0.5, height: side * 0.36)
                Triangle().frame(width: side * 0.2, height: side * 0.3)
            }
            .foregroundStyle(.white)
            .frame(width: side * 1.5, height: side)
            .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(max(3, side * 0.3))
                .frame(width: g.size.width, height: g.size.height, alignment: .topTrailing)   // R43.2: top right, clear of the key badge at the card's top left
        }
    }

    private func person(variant: Int) -> some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height * 1.4)
            ZStack {
                Self.rooms[variant % 3]
                Ellipse().fill(Self.tops[variant % 3]).frame(width: side * 0.78, height: side * 0.62).offset(y: g.size.height * 0.46)
                Circle().fill(Color(.sRGB, red: 0.52, green: 0.38, blue: 0.30)).frame(width: side * 0.3, height: side * 0.3)
                    .offset(y: -g.size.height * 0.1)
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
        }
    }

    private var slide: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color(.sRGB, red: 0.95, green: 0.96, blue: 0.97)
                Rectangle().fill(Color(.sRGB, red: 0.84, green: 0.86, blue: 0.89)).frame(height: g.size.height * 0.08)
                VStack(alignment: .leading, spacing: g.size.height * 0.04) {
                    Capsule().fill(Color(.sRGB, red: 0.09, green: 0.12, blue: 0.2)).frame(width: g.size.width * 0.4, height: g.size.height * 0.07)
                    Capsule().fill(Color(.sRGB, red: 0.6, green: 0.64, blue: 0.7)).frame(width: g.size.width * 0.6, height: g.size.height * 0.035)
                    Capsule().fill(Color(.sRGB, red: 0.6, green: 0.64, blue: 0.7)).frame(width: g.size.width * 0.5, height: g.size.height * 0.035)
                }
                .padding(.leading, g.size.width * 0.1).padding(.top, g.size.height * 0.22)
            }
        }
    }
}

/// Points left: the lens of the sample camera glyph.
private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.closeSubpath(); return p
    }
}


// MARK: Your camera in the recording (R60.5)

private struct RecordingCameraShapeKey: EnvironmentKey { static let defaultValue = RecordingCameraShape.rounded }
extension EnvironmentValues {
    /// The shape the scene pictures show for my camera over something (sample art only).
    var recordingCameraShape: RecordingCameraShape {
        get { self[RecordingCameraShapeKey.self] }
        set { self[RecordingCameraShapeKey.self] = newValue }
    }
}

/// "Your camera in the recording": three small choice tiles, each a flat sample (a slide with a person over its corner,
/// never a real picture), and one caption.
struct CameraShapeRow: View {
    @Binding var shape: RecordingCameraShape

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CameraShapeRules.rowTitle)
            HStack(spacing: 10) {
                ForEach(RecordingCameraShape.allCases) { option in
                    Button { shape = option } label: { tile(option) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityHint(option.detail)
                        .accessibilityAddTraits(shape == option ? [.isSelected, .isButton] : .isButton)
                }
                Spacer(minLength: 0)
            }
            Text(CameraShapeRules.rowCaption).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func tile(_ option: RecordingCameraShape) -> some View {
        let selected = shape == option
        return VStack(spacing: 4) {
            CameraShapeSample(shape: option)
                .frame(width: 88, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? Brand.green : Color.secondary.opacity(0.3), lineWidth: selected ? 2 : 0.5))
            Text(option.title).font(.caption).foregroundStyle(selected ? Color.primary : Color.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// A slide with a flat sample person in the bottom right corner, drawn in `shape`.
struct CameraShapeSample: View {
    let shape: RecordingCameraShape

    var body: some View {
        GeometryReader { g in
            let side = g.size.height * 0.56
            ZStack(alignment: .bottomTrailing) {
                SampleRoleArt(role: .share).frame(width: g.size.width, height: g.size.height)
                person(side: side).padding(g.size.height * 0.07)
            }
        }
    }

    @ViewBuilder private func person(side: CGFloat) -> some View {
        switch shape {
        case .rounded:
            SampleRoleArt(role: .activeSpeaker, variant: 0).frame(width: side * 1.5, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.2, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: side * 0.2, style: .continuous).strokeBorder(.white.opacity(0.85), lineWidth: 1))
        case .circle:
            SampleRoleArt(role: .activeSpeaker, variant: 0).frame(width: side, height: side)
                .clipShape(Circle()).overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
        case .cutout:
            SampleCutoutPerson().frame(width: side * 1.1, height: side * 1.1)
        }
    }
}

/// Head and shoulders with no room behind: the flat sample of a cutout.
struct SampleCutoutPerson: View {
    var body: some View {
        GeometryReader { g in
            ZStack {
                Ellipse().fill(Color(.sRGB, red: 0.24, green: 0.38, blue: 0.56)).frame(width: g.size.width * 0.95, height: g.size.height * 0.7)
                    .offset(y: g.size.height * 0.42)
                Circle().fill(Color(.sRGB, red: 0.52, green: 0.38, blue: 0.30)).frame(width: g.size.width * 0.38, height: g.size.width * 0.38)
                    .offset(y: -g.size.height * 0.08)
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
        }
    }
}

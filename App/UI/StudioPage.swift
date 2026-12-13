//
//  StudioPage.swift
//
//  Settings > Studio as ONE CALM PAGE (docs/specs/studio-recording.md, R38): a title, Cameras (one live card per
//  connected camera, up to two in use), Looks (a gallery of look cards; a click opens the editor) and On the
//  recording (chat and reactions, start recording with the meeting). Plain values and closures only, so the
//  off-screen render draws it with sample data; `StudioSettingsTab` is the coordinator adapter. What each card
//  says and which menu items exist is decided by `StudioPageRules`.
//
import SwiftUI

struct StudioPageContent: View {
    let cards: [StudioCameraCard]
    let slots: CameraSlots
    let looks: [LookCard]
    let library: ShotLibrary
    @Binding var chatStyle: ChatOverlayStyle
    @Binding var startWithMeeting: Bool
    /// The picture on a camera card: live in the app, a flat sample in the render.
    var cameraPicture: (StudioCameraCard) -> AnyView
    /// The picture on a look card.
    var lookPicture: (ShotDesign) -> AnyView = { AnyView(LookSamplePicture(design: $0)) }
    var applySlots: (CameraSlots) -> Void = { _ in }
    /// R39.3: the "+ Add a phone" card opens the pairing sheet; nil hides the card.
    var addPhone: (() -> Void)? = nil
    var disconnectPhone: () -> Void = {}
    var openLook: (String) -> Void = { _ in }
    var newLook: () -> Void = {}
    var lookAction: (LookAction, String) -> Void = { _, _ in }
    var moderate: () -> Void = {}
    var startsHereID = ""
    var meetingSeesID: String?

    @State private var replacing: String?

    private static let gap: CGFloat = 12

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(StudioPageWords.title).font(.system(size: 22, weight: .semibold))
                    Text(StudioPageWords.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                camerasSection
                looksSection
                recordingSection
            }
            .padding(.horizontal, 28).padding(.vertical, 24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Section header

    private func header(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Cameras

    private var camerasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(StudioPageWords.camerasHeader)
            if CameraCardRules.showsCards(connected: cards.count) || addPhone != nil {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: Self.gap, alignment: .top)],
                          alignment: .leading, spacing: Self.gap) {
                    ForEach(cards) { cameraCard($0) }
                    if let addPhone { addPhoneCard(addPhone) }
                }
            }
            if let line = CameraCardRules.footnote(connected: cards.count) {
                Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    /// R39.3: a small dashed card, same 16:9 shape as a camera, last in the row.
    private func addPhoneCard(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    Image(systemName: "plus").font(.system(size: 22, weight: .light)).foregroundStyle(.secondary)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                Text(CameraCardRules.addPhoneTitle).font(.system(size: 13)).foregroundStyle(Brand.link)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(CameraCardRules.addPhoneHelp)
        .accessibilityLabel(CameraCardRules.addPhoneTitle)
        .accessibilityHint(CameraCardRules.addPhoneHelp)
    }

    private func cameraCard(_ card: StudioCameraCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            cameraPicture(card)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(card.isInUse ? Brand.green : Color(nsColor: .separatorColor), lineWidth: card.isInUse ? 2 : 1))
            HStack(spacing: 6) {
                Text(card.name).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 4)
                if let badge = card.badge {
                    StudioBadge(text: badge, tint: true)
                } else {
                    Button("Use") { use(card.id) }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                        .accessibilityLabel("Use \(card.name)")
                        .greenroomPopover(isPresented: Binding(get: { replacing == card.id }, set: { if !$0 { replacing = nil } })) {
                            replacePopover(for: card)
                        }
                }
            }
        }
        .contextMenu {
            if CameraCardRules.canMakeMain(card.id, slots: slots) {
                Button("Make main") { applySlots(CameraCardRules.makingMain(card.id, slots: slots)) }
            }
            if CameraCardRules.canStopUsing(card.id, slots: slots) {
                Button("Stop using") { applySlots(CameraCardRules.stoppingUse(of: card.id, slots: slots)) }
            }
            if card.showsUseLink { Button("Use") { use(card.id) } }
            if card.kind == .phoneOverWiFi { Button(CameraCardRules.disconnectPhoneTitle) { disconnectPhone() } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.name)\(card.badge.map { ", \($0)" } ?? "")")
    }

    private func use(_ id: String) {
        let plan = CameraCardRules.use(id, slots: slots)
        if case .askReplace = plan { replacing = id } else { applySlots(CameraCardRules.applying(plan, id: id, slots: slots)) }
    }

    /// R38.2: with two in use, a third asks which of the two to replace.
    private func replacePopover(for card: StudioCameraCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(CameraCardRules.replaceTitle(newName: card.name)).font(.system(size: 12, weight: .semibold)).padding(.bottom, 2)
            ForEach([slots.main, slots.second].compactMap { $0 }, id: \.self) { old in
                let name = cards.first { $0.id == old }?.name ?? "Camera"
                Button {
                    replacing = nil
                    applySlots(CameraCardRules.replacing(old, with: card.id, slots: slots))
                } label: {
                    HStack {
                        Text(name).font(.system(size: 13))
                        Spacer(minLength: 12)
                        Text(CameraCardRules.replaceRowRole(isMain: old == slots.main)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12).frame(width: 260)
    }

    // MARK: Looks

    private var looksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                header(StudioPageWords.looksHeader)
                Spacer()
                Button { newLook() } label: { Text("+ \(StudioPageWords.newLook)") }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: Self.gap, alignment: .top)],
                      alignment: .leading, spacing: 16) {
                ForEach(looks) { lookCard($0) }
            }
            Text(LookGalleryRules.hint).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func lookCard(_ card: LookCard) -> some View {
        let design = library.design(card.id)
        let starts = card.badges.contains(.startsHere)
        return Button { openLook(card.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let design { lookPicture(design) } else { Color.secondary.opacity(0.15) }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .opacity(card.note == nil ? 1 : 0.55)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(starts ? Brand.green : Color(nsColor: .separatorColor), lineWidth: starts ? 2 : 1))
                VStack(alignment: .leading, spacing: 4) {
                    // Name and badges on one line when they fit, else the badges drop under the name.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(card.name).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 4)
                            badges(card)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(card.name).font(.system(size: 13)).lineLimit(1)
                            HStack(spacing: 4) { badges(card) }
                        }
                    }
                    if let note = card.note { Text(note).font(.system(size: 11)).foregroundStyle(.tertiary) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let design {
                ForEach(LookGalleryRules.menu(for: design, library: library, startsHere: startsHereID, meetingSees: meetingSeesID), id: \.title) { item in
                    Button(item.title) { lookAction(item.action, card.id) }
                        .disabled(!item.enabled)
                        .help(item.reason ?? "")
                }
            }
        }
        .accessibilityLabel("\(card.name)\(card.badges.isEmpty ? "" : ", " + card.badges.map(\.title).joined(separator: ", "))")
        .accessibilityHint("Opens the look to edit it.")
    }

    @ViewBuilder private func badges(_ card: LookCard) -> some View {
        ForEach(card.badges, id: \.title) { StudioBadge(text: $0.title, tint: $0 == .startsHere) }
    }

    // MARK: On the recording

    private var recordingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(StudioPageWords.recordingHeader)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StudioPageWords.chatTitle).font(.system(size: 13))
                        HStack(spacing: 4) {
                            Text(StudioPageWords.chatDetail(chatStyle)).font(.system(size: 12)).foregroundStyle(.secondary)
                            if StudioPageWords.showsModerate(style: chatStyle) {
                                Button(StudioPageWords.moderate) { moderate() }
                                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Brand.link)
                            }
                        }
                    }
                    Spacer(minLength: 12)
                    GreenroomSegmented(StudioPageWords.chatTitle, selection: $chatStyle.animatedCollapse(), options: StudioPageWords.chatChoices) {
                        Text(StudioPageWords.chatSegment($0)).font(.system(size: 12))
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StudioPageWords.startTitle).font(.system(size: 13))
                        Text(StudioPageWords.startDetail).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Toggle(StudioPageWords.startTitle, isOn: $startWithMeeting).labelsHidden().toggleStyle(.switch)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .background(.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5))
        }
    }
}

/// A small capsule: "In use", "Main", "Starts here", "Meeting sees this". Tinted green for what is in use or starts the
/// recording (text `Brand.link`, never the lime), neutral for the rest.
struct StudioBadge: View {
    let text: String
    var tint = false

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint ? Brand.link : Color.secondary)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint ? Brand.green.opacity(0.16) : Color.secondary.opacity(0.14), in: Capsule())
            .fixedSize()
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
        case .camera1, .camera2:
            // A camera role carries a small camera glyph, so "Two cameras" reads apart from "Side by side" (two people).
            person(variant: role == .camera2 ? 1 : 0).overlay(alignment: .topLeading) { cameraGlyph }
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

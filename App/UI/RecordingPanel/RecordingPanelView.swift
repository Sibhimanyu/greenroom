//
//  RecordingPanelView.swift
//  Greenroom
//
//  The Recording panel as a list (docs/specs/studio-recording.md, R53; the switcher rules are R35), drawn from
//  plain values so the off-screen render (scripts/render/recording-panel.sh) can fill it with sample data:
//  Recording now (one live picture of the program), the Scenes list (click lines up, double-click cuts), Next
//  (the lined-up scene's one picture) with the transport (Cut, Fade, Auto, Back), a collapsible "On the
//  recording" section with the chat queue, and the key map overlay. Only two pictures are ever drawn. One view
//  for the Meeting window's column, the popped-out window and the Bar's floating panel (glass); text uses
//  semantic styles.
//
import SwiftUI
import AppKit

struct RecordingPanelState: Equatable {
    var shot: Shot = .myStage
    var choices = ShotChoices()
    /// Everyone else in the meeting, in roster order.
    var people: [PanelPerson] = []
    /// R20.2: the tiles, in order.
    var tiles: [ShotTile] = []
    /// R53.2: the scenes (their names and order), for the rows of scenes that cannot show right now.
    var library = ShotLibrary()
    /// R35: the owner's name, Auto, the line that shows for a while, whether Back has somewhere to go, who shares
    /// (another person) and their Share + camera shot, and the take's clock.
    var ownerName = "You"
    var auto: AutoMode = .off
    var notice: SwitcherNotice?
    var canGoBack = false
    var sharerID: UInt32?
    var sharerShot: Shot?
    var elapsed: TimeInterval?
    /// Who Active speaker is showing right now.
    var speakerName: String?
    var recording = false
    var paused = false
    var saving = false
    /// R29.7: the sentence after Zoom refused the share (nothing is shared with the meeting), else nil.
    var shareRefusal: String?
    /// R69.4: "On air to everyone" while a meeting carries the program as its video (In my video); its cuts are live for everyone.
    var onAir: String?
    var fades = true
    /// R21: chat and reactions on the recording.
    var overlays = OverlaySettings()
    /// R22.2: the Chat strip's lists (waiting, on the recording, held by the filter).
    var chat = ChatStrip()
    /// The program exists (a meeting's picture is being made); until then the preview waits.
    var hasProgram = true
    /// R41.2: Settings > Studio's switch. Off: no tiles, one line saying the recording is My stage.
    var studioOn = true
    /// R36.3: a take with no meeting: no Auto, no chat section, no gear.
    var mode: SessionMode = .meeting
    /// R16.2, R16.4, R16.5: why the other people are not in the picture; nil when nothing is wrong.
    var permissionSentence: String?
    /// R16.4: show Ask again (refused, and a minute since the last ask).
    var offersAskAgain = false
    var canAskAgain = false
}

struct RecordingPanelActions {
    /// A tile (by id) or its number key was pressed: cut to it (R20.3).
    var pickTile: (String) -> Void = { _ in }
    /// R35.6: S: line the sharer up (again: cut). The green banner's click: cut when Next holds the share, else line it up.
    var cutToShare: () -> Void = {}
    var noticeTap: () -> Void = {}
    /// Settings > Studio, from the section's link.
    var openStudioSettings: () -> Void = {}
    /// R35: double-click (hot cut), Cut, Fade, Back, Auto, Resume, the key map, the hover pencil.
    var hotCutTile: (String) -> Void = { _ in }
    var cut: () -> Void = {}
    var fade: () -> Void = {}
    var back: () -> Void = {}
    var toggleAuto: () -> Void = {}
    var resumeAuto: () -> Void = {}
    var toggleKeyMap: () -> Void = {}
    var editShot: (String) -> Void = { _ in }
    /// R20.3: the corner of Share + camera, from a tile's menu.
    var setCorner: (Corner) -> Void = { _ in }
    var setFades: (Bool) -> Void = { _ in }
    /// R21.1, R21.3: the overlay choices.
    var setChat: (Bool) -> Void = { _ in }
    var setReactions: (Bool) -> Void = { _ in }
    /// R22: moderating the chat overlay. Show, Skip, Show all, Hide, Show anyway, and the gear's switches.
    var chatShow: (String) -> Void = { _ in }
    var chatSkip: (String) -> Void = { _ in }
    var chatShowAll: () -> Void = {}
    var chatHide: (String) -> Void = { _ in }
    var chatShowAnyway: (String) -> Void = { _ in }
    var setApprove: (Bool) -> Void = { _ in }
    var setFilter: (Bool) -> Void = { _ in }
    var setFilterWords: ([String]) -> Void = { _ in }
    var askAgain: () -> Void = {}
    var close: () -> Void = {}
    /// R33.6: "Edit shots..." opens Settings > Studio > Shots.
    var editShots: () -> Void = {}
}

/// The newest picture of the program. Its own object so a frame redraws only the picture.
final class RecordingPreviewFeed: ObservableObject {
    @Published var picture: NSImage?
}

final class RecordingPanelModel: ObservableObject {
    @Published var state = RecordingPanelState()
    /// R35.2: the key map overlay (opened by "?" from any host).
    @Published var keyMapOpen = false
    var actions = RecordingPanelActions()
}

/// The two hosts of the one view (R14.6): the floating glass panel beside the Bar, and the
/// Meeting window's side panel, which sits on the window's own frost with its own header.
enum RecordingPanelStyle { case floating, side }

struct RecordingPanelView: View {
    @ObservedObject var model: RecordingPanelModel
    @ObservedObject var feed: RecordingPreviewFeed
    let previews: ShotPreviewStore
    var style: RecordingPanelStyle = .floating
    /// The held-by-the-filter list starts open (the off-screen render shows it so).
    var heldStartsOpen = false
    /// The side style's column width: the Meeting window's, or the popped-out window's own (side-panels R4).
    var sideWidth: CGFloat = RecordingPanelRules.sideColumnWidth

    @AppStorage("studio.onRecordingOpen") private var onRecordingOpen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var rings
    @State private var gearOpen = false
    @State private var hoveredRow: String?
    @State private var heldOpen = false
    @State private var flash = false
    /// The wide layout's height, so its two pictures fit it (R53.5).
    @State private var windowHeight: CGFloat?
    /// The floating panel's own width: 440 until a workspace gives it a bigger or smaller box (layouts-builder R51.4).
    @State private var floatingWidth: CGFloat = RecordingPanelView.width

    static let width: CGFloat = 440
    /// The gear popover's outer width (14 pt padding each side); every row fits the rest (R24.9).
    static let gearWidth: CGFloat = 300
    private static let pad: CGFloat = 16
    private static let columnGap: CGFloat = 20
    /// The compact Next block (side panel): the picture's width; the controls take the rest.
    private static let compactNextWidth: CGFloat = 196
    private typealias R = RecordingPanelRules
    private typealias L = PanelListRules

    private var side: Bool { style == .side }
    private var s: RecordingPanelState { model.state }
    private var panelWidth: CGFloat { side ? sideWidth : floatingWidth }
    private var contentWidth: CGFloat { panelWidth - 2 * Self.pad }
    private var layout: L.Layout { L.layout(width: panelWidth, height: windowHeight, rows: rows.count, padding: Self.pad, columnGap: Self.columnGap) }
    private var beside: Bool { layout == .beside }
    /// R53.1: the pictures' width: the whole content width, or in a wide window what the list column leaves.
    private var pictureWidth: CGFloat { beside ? L.pictureWidth(contentWidth: contentWidth, columnGap: Self.columnGap, height: windowHeight) : contentWidth }
    private var monitor: SwitcherRules.MonitorLabel { SwitcherRules.monitorLabel(recording: s.recording, paused: s.paused, saving: s.saving) }
    private var queued: ShotTile? { s.tiles.first(where: \.isQueued) }
    private var live: ShotTile? { s.tiles.first(where: \.isLive) }
    private var rows: [PanelListRow] { L.rows(tiles: s.tiles, library: s.library, mode: s.mode) }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78) }

    var body: some View {
        Group {
            if side {
                // The height on offer is measured first (not the content's own), so the wide layout's pictures fit it.
                GeometryReader { g in
                    content.frame(width: g.size.width, height: g.size.height, alignment: .top).clipped()
                        .onAppear { windowHeight = g.size.height }
                        .onChange(of: g.size.height) { _, h in windowHeight = h }
                }
            } else {
                // The Bar's panel: a window of a fixed, screen-capped height (R30.17); the shots give way first.
                // A workspace may size it (R51.4), so it takes the window's width and height.
                GeometryReader { g in
                    content
                        .frame(width: g.size.width)
                        // R87.3: the window behind is the meeting windows' dark frost (RecordingPanelController); only a hairline here.
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .onAppear { floatingWidth = g.size.width; windowHeight = g.size.height }
                        .onChange(of: g.size) { _, size in floatingWidth = size.width; windowHeight = size.height }
                }
            }
        }
        .overlay { keyMapOverlay }
        .onAppear { heldOpen = heldStartsOpen }
    }

    private var content: some View {
        VStack(spacing: 12) {
            if !inlineButtons { header }
            if beside {
                HStack(alignment: .top, spacing: Self.columnGap) {
                    VStack(spacing: 12) {
                        permissionLine
                        noticeView
                        recordingNow
                        if s.studioOn { nextBlock(compact: false) } else { studioOffNote }
                        Spacer(minLength: 0)
                    }
                    .frame(width: pictureWidth)
                    VStack(spacing: 12) {
                        if s.studioOn { scenesList }
                        if showsOnRecording { onRecordingSection.fixedSize(horizontal: false, vertical: true).layoutPriority(2) }
                        if !s.studioOn { Spacer(minLength: 0) }
                    }
                    .frame(minWidth: L.listColumn, maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // Everything under the header scrolls as one if the window is shorter than it (the Next controls
                // sit well above the chat section, so they stay in view first).
                ScrollView {
                    VStack(spacing: 12) {
                        permissionLine
                        noticeView
                        recordingNow
                        if s.studioOn {
                            scenesList
                            nextBlock(compact: true)
                        } else {
                            studioOffNote
                        }
                        if showsOnRecording { onRecordingSection.fixedSize(horizontal: false, vertical: true) }
                    }
                    .frame(width: contentWidth)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.automatic)
            }
        }
        .padding(Self.pad)
    }

    /// R41.2: Scenes off: one line instead of the list and Next.
    private var studioOffNote: some View {
        Text(L.studioOffNote)
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
    }

    // MARK: Header (R35.1)

    /// In the side column (the Meeting window has its own title) the help and gear sit on the Recording now label row.
    private var inlineButtons: Bool { side && !beside }

    private var header: some View {
        HStack(spacing: 8) {
            if !side { Text("Recording").font(.system(size: 14, weight: .semibold)) }
            Spacer(minLength: 0)
            buttonCluster
        }
        .frame(height: 24)
    }

    private var buttonCluster: some View {
        HStack(spacing: 8) {
            roundButton("questionmark", help: "Keyboard shortcuts (?)", label: "Keyboard shortcuts") { model.actions.toggleKeyMap() }
            if RecordModeRules.showsGear(mode: s.mode) { gearButton }
            if !side { roundButton("xmark", help: "Close Recording (Esc)", label: "Close Recording") { model.actions.close() } }
        }
    }

    /// Red dot and the clock while recording, amber and frozen when paused, "Not recording" otherwise.
    private var timerChip: some View {
        HStack(spacing: 6) {
            switch monitor {
            case .recording:
                Circle().fill(MeetingTheme.red).frame(width: 8, height: 8)
                Text("REC").font(.system(size: 11, weight: .bold)).tracking(0.4).foregroundStyle(MeetingTheme.red)
                Text(SwitcherRules.timer(seconds: s.elapsed ?? 0)).font(.system(size: 12, weight: .semibold).monospacedDigit())
            case .paused:
                Circle().fill(Brand.net).frame(width: 8, height: 8)
                Text("Paused \(SwitcherRules.timer(seconds: s.elapsed ?? 0))").font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Brand.netText)
            case .saving:
                Text("Saving\u{2026}").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            case .startsOn:
                Text("Not recording").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(monitor == .recording ? "Recording, \(SwitcherRules.timer(seconds: s.elapsed ?? 0))"
                            : monitor == .paused ? "Recording paused" : monitor == .saving ? "Saving the recording" : "Not recording")
    }

    private func roundButton(_ symbol: String, help: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.primary.opacity(0.85))
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.10), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .help(help)
        .accessibilityLabel(label)
        .background(PointerCursor())
    }

    /// R20.6: chat moderation and fades (R29.4: the send-to-the-meeting switches are gone).
    private var gearButton: some View {
        roundButton("gearshape.fill", help: "Chat moderation and fades", label: "Recording settings") { gearOpen.toggle() }
            .popover(isPresented: $gearOpen, arrowEdge: .bottom) {
                switches.padding(14).frame(width: Self.gearWidth)
            }
    }

    // MARK: Notice (R35.6, R35.7, R35.9)

    @ViewBuilder private var noticeView: some View {
        Group {
            if let n = s.notice {
                switch n.kind {
                case .sharing:
                    Button { model.actions.noticeTap() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.inset.bottomtrailing.filled").font(.system(size: 13, weight: .semibold))
                            Text(n.text).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.labelFill))
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .background(PointerCursor())
                    .help("Press Return to cut to it, or click here")
                    .accessibilityLabel(n.text)
                case .info:
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        Text(n.text).font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
        .animation(spring, value: s.notice)
        .onChange(of: s.notice?.text) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }

    // MARK: Recording now (R53.1)

    private func monitorLabel(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(color)
            .frame(height: 14)
    }

    /// One big live picture of the program, with the state and the live scene's name.
    private var recordingNow: some View {
        let ring: Color = monitor == .recording ? MeetingTheme.red : monitor == .paused ? Brand.net : Color.primary.opacity(0.35)
        let height = (pictureWidth * 9 / 16).rounded()
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                monitorLabel(monitor == .startsOn ? "RECORDING STARTS ON" : "RECORDING NOW", color: .secondary)
                timerChip
                if let onAir = s.onAir {
                    Text(onAir).font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.link).lineLimit(1)
                        .help("Your screen is in your video, so every cut here is live for everyone in the meeting.")
                }
                Spacer(minLength: 0)
                if inlineButtons { buttonCluster }
            }
            .frame(height: inlineButtons ? 24 : 16)
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07))
                if let picture = feed.picture, s.hasProgram {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Text(R.noPreview).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                }
                if let live { monitorName(live.label) }
            }
            .frame(width: pictureWidth, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ring, lineWidth: monitor == .startsOn ? 1 : 2.5))
            // R35.8: a cut flashes the ring for 150 ms.
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white, lineWidth: 4).opacity(flash ? 0.9 : 0))
            .onChange(of: live?.id) { _, _ in
                guard !reduceMotion else { return }
                flash = true
                withAnimation(.easeOut(duration: 0.15)) { flash = false }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(live.map { "Recording \(monitor == .startsOn ? "starts on" : "now"): \($0.label)" } ?? "Recording preview")
    }

    private func monitorName(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(5)
    }

    // MARK: Next (R53.3)

    /// The lined-up scene's one picture and the controls. Compact (the side panel): the picture on the left, Cut, Fade,
    /// Auto and Back on the right; otherwise the picture full width with the controls row under it.
    private func nextBlock(compact: Bool) -> some View {
        let width = compact ? Self.compactNextWidth : pictureWidth
        let height = (width * 9 / 16).rounded()
        return VStack(alignment: .leading, spacing: 5) {
            monitorLabel("NEXT", color: Brand.link)
            if compact {
                HStack(alignment: .top, spacing: 10) {
                    nextPicture(width: width, height: height)
                    transport(compact: true).frame(height: height)
                }
            } else {
                nextPicture(width: width, height: height)
                transport(compact: false).padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nextPicture(width: CGFloat, height: CGFloat) -> some View {
        let tile = queued
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07))
            if let tile {
                PreviewImage(picture: previews.box(for: tile.id))
                monitorName(tile.label)
            } else {
                Text(L.nextEmpty).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 12)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(tile != nil ? AnyShapeStyle(Brand.green) : AnyShapeStyle(Color.primary.opacity(0.14)),
                          style: StrokeStyle(lineWidth: tile != nil ? 2.5 : 1, dash: tile != nil ? [] : [4, 3])))
        .animation(spring, value: tile?.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.map { "Next: \($0.label)" } ?? "Next: nothing lined up")
    }

    // MARK: Transport (R35.2, R35.4, R35.5)

    private func transport(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 8) {
            if compact {
                cutButton
                HStack(spacing: 6) {
                    fadeButton
                    if RecordModeRules.showsAuto(mode: s.mode) { autoButton }
                    backButton
                }
                .frame(height: 30)
            } else {
                HStack(spacing: 8) {
                    cutButton
                    fadeButton.frame(width: 70)
                    if RecordModeRules.showsAuto(mode: s.mode) { autoButton.frame(width: 70) }
                    backButton
                }
                .frame(height: 34)
            }
            autoPausedLine
        }
        .animation(spring, value: s.auto)
    }

    private var fadeButton: some View {
        secondaryButton("Fade", key: "F", enabled: queued != nil, help: "Cross-fade to the lined-up scene over half a second (F)",
                        label: queued.map { "Fade to \($0.label)" } ?? "Fade, line up a scene first") { model.actions.fade() }
    }

    private var backButton: some View {
        iconButton("arrow.uturn.backward", enabled: s.canGoBack, help: "Back to the scene before (B)", label: "Back to the previous scene") { model.actions.back() }
    }

    @ViewBuilder private var autoPausedLine: some View {
        if s.auto == .paused {
            HStack(spacing: 6) {
                Text("Auto paused").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Text("\u{00B7}").foregroundStyle(.secondary)
                Button { model.actions.resumeAuto() } label: {
                    Text("Resume").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Brand.link)
                }
                .buttonStyle(.plain).background(PointerCursor())
                .help("Auto follows the active speaker again")
                .accessibilityLabel("Resume Auto")
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
        }
    }

    private var cutButton: some View {
        let on = queued != nil
        return Button { model.actions.cut() } label: {
            HStack(spacing: 6) {
                Text("Cut").font(.system(size: 14, weight: .semibold))
                Text("\u{23CE}").font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(on ? Color.white : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? AnyShapeStyle(Brand.labelFill) : AnyShapeStyle(Color.primary.opacity(0.08))))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(HoverPressStyle(enabled: on))
        .disabled(!on)
        .help(on ? "Cut to the lined-up scene (Return)" : "Line a scene up first")
        .accessibilityLabel(SwitcherRules.cutHint(nextLabel: queued?.label))
        .background(on ? PointerCursor() : nil)
    }

    private func secondaryButton(_ title: String, key: String, enabled: Bool, help: String, label: String,
                                 _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(key).font(.system(size: 10, weight: .semibold, design: .monospaced)).opacity(0.6)
            }
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(enabled ? 0.12 : 0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(HoverPressStyle(enabled: enabled))
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(label)
        .background(enabled ? PointerCursor() : nil)
    }

    private func iconButton(_ symbol: String, enabled: Bool, help: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.7))
                .frame(width: 36).frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(enabled ? 0.12 : 0.06)))
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(HoverPressStyle(enabled: enabled))
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(label)
        .background(enabled ? PointerCursor() : nil)
    }

    /// Auto follows the active speaker: filled brand green when on, neutral when off or paused.
    private var autoButton: some View {
        let on = s.auto == .on
        return Button { model.actions.toggleAuto() } label: {
            HStack(spacing: 5) {
                Text("Auto").font(.system(size: 13, weight: .medium))
                Text("A").font(.system(size: 10, weight: .semibold, design: .monospaced)).opacity(on ? 0.8 : 0.6)
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? AnyShapeStyle(Brand.labelFill) : AnyShapeStyle(Color.primary.opacity(0.12))))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(HoverPressStyle(enabled: true))
        .help("Follow the active speaker on its own (A). A manual cut pauses it.")
        .accessibilityLabel("Auto, follows the active speaker")
        .accessibilityValue(s.auto == .on ? "On" : s.auto == .paused ? "Paused" : "Off")
        .accessibilityAddTraits(.isToggle)
        .background(PointerCursor())
    }

    // MARK: The scenes (R53.2)

    private var scenesList: some View {
        VStack(spacing: 6) {
            HStack {
                Text("SCENES").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                Text("\u{00B7} " + L.listHint).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button { model.actions.editShots() } label: {
                    Text("Edit scenes\u{2026}").font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.link)
                }
                .buttonStyle(.plain).background(PointerCursor())
                .help("Make your own scenes, or change the built-in ones, in Settings > Recording")
                .accessibilityLabel("Edit scenes")
            }
            .frame(height: 16)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(rows) { row in
                        listRow(row)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
                    }
                }
                .animation(spring, value: rows.map(\.id))
                .animation(spring, value: live?.id)
                .animation(spring, value: queued?.id)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: L.listHeight(rows: rows.count, layout: layout).min, maxHeight: L.listHeight(rows: rows.count, layout: layout).max)
        }
    }

    /// One scene: its key, name and a small state; a red or neutral outline on the live one, a green one on the
    /// lined-up one; a pencil on hover. One click lines it up, two cut. A scene that cannot show is dimmed and says why.
    private func listRow(_ row: PanelListRow) -> some View {
        let hovered = hoveredRow == row.id
        let onAir = row.state == .onAir, next = row.state == .next
        let liveColor: Color = monitor == .recording ? MeetingTheme.red : monitor == .paused ? Brand.net : Color.primary.opacity(0.6)
        let subtitle = row.tileID == "activeSpeaker" ? s.speakerName : nil
        let stateText = L.stateText(row.state, monitor: monitor)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return ZStack {
            HStack(spacing: 8) {
                Text(row.key.map(String.init) ?? "")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(row.key == nil ? Color.clear : Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text(row.name).font(.system(size: 13, weight: onAir || next ? .semibold : .regular)).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 4)
                if let stateText { stateView(row.state, stateText) }
            }
            .padding(.leading, 6).padding(.trailing, hovered && row.isEnabled ? 32 : 8)
            .opacity(row.isEnabled ? 1 : 0.45)
            if row.isEnabled {
                ClickCatcher { count in
                    guard let id = row.tileID else { return }
                    if count >= 2 { model.actions.hotCutTile(id) } else { model.actions.pickTile(id) }
                }
            }
            if hovered, let id = row.tileID {
                Button { model.actions.editShot(id) } label: {
                    Image(systemName: "pencil").font(.system(size: 9, weight: .bold)).foregroundStyle(.primary.opacity(0.8))
                        .frame(width: 20, height: 20)
                        .background(Color.primary.opacity(0.10), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.9))
                .help("Edit scene")
                .accessibilityLabel("Edit scene \(row.name)")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, 6)
                .transition(.opacity)
            }
        }
        .frame(height: L.rowHeight)
        .background(shape.fill(rowFill(onAir: onAir, next: next, hovered: hovered && row.isEnabled, liveColor: liveColor)))
        .overlay(shape.strokeBorder(onAir ? liveColor : next ? Brand.green : Color.clear, lineWidth: onAir || next ? 1.5 : 0))
        .contentShape(shape)
        .onHover { inside in
            if inside { hoveredRow = row.id } else if hoveredRow == row.id { hoveredRow = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.spoken(row, monitor: monitor))
        .accessibilityHint(row.isEnabled ? "Lines it up next. Cut with Return." : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(onAir ? .isSelected : [])
        .accessibilityAction { if let id = row.tileID { model.actions.pickTile(id) } }
        .accessibilityAction(named: "Cut to this scene") { if let id = row.tileID { model.actions.hotCutTile(id) } }
        .accessibilityAction(named: "Edit scene") { if let id = row.tileID { model.actions.editShot(id) } }
        .contextMenu {
            if hasCorner(row) {
                ForEach(Corner.allCases, id: \.self) { corner in
                    Button { model.actions.setCorner(corner) } label: {
                        if s.choices.corner == corner { Label(R.cornerName(corner), systemImage: "checkmark") }
                        else { Text(R.cornerName(corner)) }
                    }
                }
            }
        }
        .help(row.key.map { "\(row.name) (\($0))" } ?? row.name)
    }

    private func hasCorner(_ row: PanelListRow) -> Bool {
        guard let id = row.tileID, let tile = s.tiles.first(where: { $0.id == id }) else { return false }
        return tile.hasCorner
    }

    private func rowFill(onAir: Bool, next: Bool, hovered: Bool, liveColor: Color) -> Color {
        if onAir { return liveColor.opacity(0.12) }
        if hovered { return Color.primary.opacity(0.07) }
        return Color.primary.opacity(next ? 0.05 : 0)
    }

    /// "On air" (red while a take rolls, amber paused, neutral before), "Next" (green), or a dimmed row's reason.
    @ViewBuilder private func stateView(_ state: PanelListRow.State, _ text: String) -> some View {
        switch state {
        case .onAir:
            HStack(spacing: 4) {
                if monitor == .recording { Circle().fill(MeetingTheme.red).frame(width: 6, height: 6) }
                if monitor == .paused { Circle().fill(Brand.net).frame(width: 6, height: 6) }
                Text(text).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(monitor == .recording ? MeetingTheme.red : monitor == .paused ? Brand.netText : Color.secondary)
            }
        case .next:
            Text(text).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Brand.labelFill))
        case .unavailable:
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        case .idle:
            EmptyView()
        }
    }

    // MARK: On the recording (R35.14)

    private var waitingCount: Int { s.chat.waiting.count }
    /// How many rows the section lists before it says "and N more" (more fit in the wide window).
    private var waitingCap: Int { beside ? 8 : 3 }
    private var shownCap: Int { beside ? 6 : 2 }
    private var overlaysOff: Bool { !s.overlays.chatOn && !s.overlays.reactionsOn }

    /// R36.3: the chat and reactions section is a meeting thing.
    private var showsOnRecording: Bool { RecordModeRules.showsOnTheRecording(mode: s.mode) }

    private var onRecordingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { onRecordingOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("ON THE RECORDING").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                    if !onRecordingOpen, waitingCount > 0 {
                        Text("\(waitingCount) waiting").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Brand.labelFill))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: onRecordingOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(PointerCursor())
            .accessibilityLabel("On the recording")
            .accessibilityValue(onRecordingOpen ? "Expanded" : "Collapsed")
            .accessibilityHint("Chat and reactions added to the recording")
            Collapsible(hidden: !onRecordingOpen) { sectionBody }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    private var sectionBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                chatChip
                chip("Reactions", on: s.overlays.reactionsOn, help: R.overlayCaption) { model.actions.setReactions(!s.overlays.reactionsOn) }
                Spacer(minLength: 0)
                Button { model.actions.openStudioSettings() } label: {
                    Text("Settings\u{2026}").font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.link)
                }
                .buttonStyle(.plain).background(PointerCursor())
                .help("Choose what is added to every recording, in Settings > Recording")
                .accessibilityLabel("Recording settings")
            }
            if overlaysOff {
                Text("Nothing is added to the recording").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            if s.overlays.chatOn { queue }
        }
    }

    private func chipFace(_ title: String, on: Bool, menu: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 11.5, weight: .medium))
            if menu { Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.7) }
        }
        .foregroundStyle(on ? Color.white : Color.primary)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(on ? AnyShapeStyle(Brand.labelFill) : AnyShapeStyle(Color.primary.opacity(0.10))))
        .contentShape(Capsule())
    }

    private func chip(_ title: String, on: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { chipFace(title, on: on) }
            .buttonStyle(HoverPressStyle(enabled: true))
            .help(help)
            .accessibilityLabel(title)
            .accessibilityValue(on ? "On" : "Off")
            .accessibilityAddTraits(.isToggle)
            .background(PointerCursor())
    }

    /// R44.6: Chat and Reactions are two plain chips.
    private var chatChip: some View {
        chip("Chat", on: s.overlays.chatOn, help: R.overlayCaption) { model.actions.setChat(!s.overlays.chatOn) }
    }

    /// The waiting queue: messages slide in at the bottom, each with Show and Skip; shown ones carry Hide.
    private var queue: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(s.chat.title).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if s.chat.offersShowAll {
                    Button("Show all") { model.actions.chatShowAll() }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.link).background(PointerCursor())
                        .help("Put every waiting message on the recording")
                }
            }
            if s.chat.waiting.isEmpty {
                Text(s.overlays.approveFirst ? "Nothing waiting" : "Chat shows on the recording as it arrives")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            // Oldest first, so a new message slides in at the bottom; the rest wait behind "Show all".
            ForEach(Array(s.chat.waiting.prefix(waitingCap).reversed()), id: \.id) { row in
                waitingRow(row)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
            if s.chat.waiting.count > waitingCap {
                Text("and \(s.chat.waiting.count - waitingCap) more waiting").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if !s.chat.shown.isEmpty {
                Text("Shown").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
                ForEach(s.chat.shown.prefix(shownCap)) { row in
                    shownRow(row).transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
            if let line = s.chat.heldLine { heldSection(line) }
        }
        .animation(spring, value: s.chat)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(s.chat.title)
    }

    // MARK: Key map (R35.2)

    @ViewBuilder private var keyMapOverlay: some View {
        if model.keyMapOpen {
            ZStack {
                Color.black.opacity(0.5)
                    .onTapGesture { model.keyMapOpen = false }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Keyboard shortcuts").font(.system(size: 14, weight: .semibold))
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(R.keyMap.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 12) {
                                Text(row.keys).font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .frame(width: 92, alignment: .leading)
                                Text(row.does).font(.system(size: 12)).foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    Text("Esc closes this").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .padding(18)
                .frame(maxWidth: 360, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
                .padding(16)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Keyboard shortcuts")
            }
            .clipShape(RoundedRectangle(cornerRadius: side ? 0 : 14, style: .continuous))
            .transition(.opacity)
        }
    }

    // MARK: Permission (R16)

    /// The sentence about asking the host, and Ask again when the host said no.
    @ViewBuilder private var permissionLine: some View {
        if let sentence = s.permissionSentence {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sentence).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if s.offersAskAgain {
                    Button("Ask again") { model.actions.askAgain() }
                        .controlSize(.small)
                        .disabled(!s.canAskAgain)
                        .help("Ask the host to allow recording again. Once a minute at most.")
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Switches

    var switches: some View {
        VStack(alignment: .leading, spacing: 8) {
            overlayChoices
            moderationChoices
            Divider()
            // R29.7: only when Zoom refused the share; otherwise nothing to say.
            if let refusal = s.shareRefusal {
                Text(refusal).font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HomeTileToggleRow(title: "Fade between speakers",
                              isOn: Binding(get: { s.fades }, set: { model.actions.setFades($0) }),
                              help: "Active speaker fades for 0.3 s when the person changes. Cut and Fade always do what they say.")
        }
    }
}

/// A newest preview picture of one tile, as the Next monitor shows it.
private struct PreviewImage: View {
    @ObservedObject var picture: TilePicture
    var body: some View {
        if let image = picture.image {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
        }
    }
}

/// A button's hover and press feel: a lift on hover, a small squash on press; flat when disabled.
private struct HoverPressStyle: ButtonStyle {
    let enabled: Bool
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(Color.white.opacity(enabled && hover ? 0.10 : 0).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).allowsHitTesting(false))
            .scaleEffect(enabled && configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hover = $0 }
    }
}

/// The pointer becomes a hand over this view (a cursor rect: nothing to push or pop), and clicks pass through.
private struct PointerCursor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { CursorView() }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class CursorView: NSView {
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// A tile's click: the first click lines up at once (no waiting out a double-click gap), the second of a double
/// click cuts (R35.2). The pointer is a hand over it.
private struct ClickCatcher: NSViewRepresentable {
    let onClick: (Int) -> Void
    func makeNSView(context: Context) -> ClickView { let v = ClickView(); v.onClick = onClick; return v }
    func updateNSView(_ view: ClickView, context: Context) { view.onClick = onClick }
    final class ClickView: NSView {
        var onClick: ((Int) -> Void)?
        override func mouseDown(with event: NSEvent) { onClick?(event.clickCount) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

extension RecordingPanelView {
    /// R21.1, R21.3: chat and reactions on the recording. The corner folds away with the chat Off.
    fileprivate var overlayChoices: some View {
        VStack(alignment: .leading, spacing: 8) {
            HomeTileToggleRow(title: "Chat on the recording",
                              isOn: Binding(get: { s.overlays.chatOn }, set: { model.actions.setChat($0) }),
                              help: RecordingPanelRules.overlayCaption)
            HomeTileToggleRow(title: "Reactions on the recording",
                              isOn: Binding(get: { s.overlays.reactionsOn }, set: { model.actions.setReactions($0) }),
                              help: RecordingPanelRules.overlayCaption)
            Text(RecordingPanelRules.overlayCaption).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Moderation rows (R22) and the gear's switches

extension RecordingPanelView {
    private func nameAndText(_ row: ChatRow) -> some View {
        (Text(row.sender + "  ").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            + Text(row.text).font(.system(size: 12)))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func smallButton(_ title: String, key: String? = nil, filled: Bool = false, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title).font(.system(size: 11, weight: .semibold))
                if let key { Text(key).font(.system(size: 10, design: .monospaced)).opacity(0.8) }
            }
            .foregroundStyle(filled ? Color.white : Color.primary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(filled ? AnyShapeStyle(Brand.labelFill) : AnyShapeStyle(Color.primary.opacity(0.1))))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .help(help)
    }

    private func waitingRow(_ row: ChatRow) -> some View {
        HStack(alignment: .top, spacing: 6) {
            nameAndText(row)
            smallButton("Show", filled: true, help: "Put it on the recording") { model.actions.chatShow(row.id) }
                .accessibilityLabel("Show \(row.sender)'s message")
            smallButton("Skip", help: "Leave it off the recording") { model.actions.chatSkip(row.id) }
                .accessibilityLabel("Skip \(row.sender)'s message")
        }
    }

    private func shownRow(_ row: ChatRow) -> some View {
        HStack(alignment: .top, spacing: 6) {
            nameAndText(row)
            smallButton("Hide", help: "Take it off the recording for good") { model.actions.chatHide(row.id) }
                .accessibilityLabel("Hide \(row.sender)'s message")
        }
    }

    private func heldSection(_ line: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.easeOut(duration: 0.15)) { heldOpen.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: heldOpen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                    Text(line).font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Messages with a filtered word are never offered. Open to review them.")
            .accessibilityLabel(line)
            if heldOpen {
                ForEach(s.chat.held) { row in
                    HStack(alignment: .top, spacing: 6) {
                        nameAndText(row)
                        smallButton("Show anyway", help: "Put it on the recording although a filtered word is in it") {
                            model.actions.chatShowAnyway(row.id)
                        }
                        .accessibilityLabel("Show \(row.sender)'s held message anyway")
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    /// R22.1, R22.4: in the gear, under the chat choice; they fold away with the chat Off.
    fileprivate var moderationChoices: some View {
        Collapsible(hidden: !s.overlays.chatOn) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HomeTileToggleRow(title: "Approve before showing",
                                      isOn: Binding(get: { s.overlays.approveFirst }, set: { model.actions.setApprove($0) }),
                                      help: RecordingPanelRules.approveCaption)
                    Text(RecordingPanelRules.approveCaption).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HomeTileToggleRow(title: "Filter words",
                                      isOn: Binding(get: { s.overlays.filterOn }, set: { model.actions.setFilter($0) }),
                                      help: RecordingPanelRules.filterCaption)
                    Text(RecordingPanelRules.filterCaption).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Collapsible(hidden: !s.overlays.filterOn) {
                    FilterWordsEditor(words: s.overlays.ownerWords) { model.actions.setFilterWords($0) }
                }
            }
        }
    }
}

/// R22.4: the owner's own words: a small list, each with a remove button, and a field to add one.
struct FilterWordsEditor: View {
    let words: [String]
    let commit: ([String]) -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your words").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(words, id: \.self) { word in
                HStack(spacing: 6) {
                    Text(word).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { commit(words.filter { $0 != word }) } label: {
                        Image(systemName: "minus.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove \"\(word)\"")
                    .accessibilityLabel("Remove \(word)")
                }
            }
            if words.count < ChatModerationRules.maxOwnerWords {
                TextField("Add a word", text: $draft)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
                    .onSubmit(add)
                    .accessibilityLabel("Add a filter word")
            }
        }
    }

    private func add() {
        let next = ChatModerationRules.tidy(words + [draft])
        draft = ""
        commit(next)
    }
}

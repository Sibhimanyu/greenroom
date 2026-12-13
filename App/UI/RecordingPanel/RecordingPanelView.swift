//
//  RecordingPanelView.swift
//  Greenroom
//
//  The Studio panel as a switcher (docs/specs/studio-recording.md, R35; R20 for the tiles), drawn from
//  plain values so the off-screen render (scripts/render/recording-panel.sh) can fill it with sample data:
//  two monitors (Next, and the Recording as it records), the transport (Cut, Fade, Auto, Back), the grid of
//  live shot tiles (click lines up, double-click cuts), a collapsible "On the recording" section with the
//  chat queue, and the key map overlay. One view for the Meeting window's column, the popped-out window and
//  the Bar's floating panel (glass); text uses semantic styles.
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
    var recordMode = false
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
    /// R20.5: the tiles in the scroll range, so only they are drawn.
    var setVisible: (Set<String>) -> Void = { _ in }
    var setFades: (Bool) -> Void = { _ in }
    /// R21.1, R21.3: the overlay choices.
    var setChatStyle: (ChatOverlayStyle) -> Void = { _ in }
    var setChatCorner: (Corner) -> Void = { _ in }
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
    @State private var scrollOffset: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var hoveredTile: String?
    @State private var heldOpen = false
    @State private var flash = false

    static let width: CGFloat = 440
    /// The gear popover's outer width (14 pt padding each side); every row fits the rest (R24.9).
    static let gearWidth: CGFloat = 300
    private static let pad: CGFloat = 16
    private static let gap: CGFloat = 8
    /// The popped-out window's "On the recording" column, when it sits beside the shots (R35.13).
    private static let sectionColumn: CGFloat = 320
    private static let columnGap: CGFloat = 20
    private typealias R = RecordingPanelRules

    private var side: Bool { style == .side }
    private var s: RecordingPanelState { model.state }
    private var panelWidth: CGFloat { side ? sideWidth : Self.width }
    private var contentWidth: CGFloat { panelWidth - 2 * Self.pad }
    private var wide: Bool { side && showsOnRecording && SwitcherRules.sectionBeside(width: panelWidth) }
    private var mainWidth: CGFloat { wide ? contentWidth - Self.sectionColumn - Self.columnGap : contentWidth }
    private var stacked: Bool { SwitcherRules.monitorsStack(width: panelWidth) }
    private var columns: Int { SwitcherRules.gridColumns(width: panelWidth) }
    private var tileWidth: CGFloat { ((mainWidth - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down) }
    private var tileHeight: CGFloat { (tileWidth * 9 / 16).rounded() }
    private var monitor: SwitcherRules.MonitorLabel { SwitcherRules.monitorLabel(recording: s.recording, paused: s.paused, saving: s.saving) }
    private var queued: ShotTile? { s.tiles.first(where: \.isQueued) }
    private var live: ShotTile? { s.tiles.first(where: \.isLive) }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78) }

    /// R20.5: the tiles whose rows touch the grid's viewport.
    private var visibleIDs: [String] {
        let range = ShotTileRules.visible(count: s.tiles.count, columns: columns, rowHeight: tileHeight, spacing: Self.gap,
                                          scrollOffset: scrollOffset, viewportHeight: viewport)
        return range.map { s.tiles[$0].id }
    }

    var body: some View {
        Group {
            if side {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                // The Bar's panel: a window of a fixed, screen-capped height (R30.17); the shots give way first.
                content
                    .frame(width: Self.width)
                    .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .overlay { keyMapOverlay }
        .onAppear { heldOpen = heldStartsOpen }
    }

    private var content: some View {
        VStack(spacing: 12) {
            header
            if wide && showsOnRecording {
                HStack(alignment: .top, spacing: Self.columnGap) {
                    mainColumn
                    ScrollView { onRecordingSection }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: Self.sectionColumn)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                mainColumn
            }
        }
        .padding(Self.pad)
    }

    /// Everything the switcher shows, top to bottom: the monitors and the transport stay put; the shots and the
    /// section under them scroll.
    private var mainColumn: some View {
        VStack(spacing: 12) {
            permissionLine
            noticeView
            monitors
            transport
            shotsRegion
            if !wide && showsOnRecording { onRecordingSection.fixedSize(horizontal: false, vertical: true) }
        }
        .frame(width: mainWidth)
    }

    // MARK: Header (R35.1)

    private var header: some View {
        HStack(spacing: 8) {
            if !side { Text("Scenes").font(.system(size: 14, weight: .semibold)) }
            timerChip
            Spacer(minLength: 0)
            roundButton("questionmark", help: "Keyboard shortcuts (?)", label: "Keyboard shortcuts") { model.actions.toggleKeyMap() }
            if RecordModeRules.showsGear(recordMode: s.recordMode) { gearButton }
            if !side { roundButton("xmark", help: "Close Scenes (Esc)", label: "Close Scenes") { model.actions.close() } }
        }
        .frame(height: 24)
    }

    /// Red dot and the clock while recording, amber and frozen when paused, "Not recording" otherwise.
    private var timerChip: some View {
        HStack(spacing: 6) {
            switch monitor {
            case .recording:
                Circle().fill(MeetingTheme.red).frame(width: 8, height: 8)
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
        roundButton("gearshape.fill", help: "Chat moderation and fades", label: "Scene settings") { gearOpen.toggle() }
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

    // MARK: The two monitors (R35.1)

    private var monitorWidth: CGFloat {
        stacked ? min(mainWidth, 300) : min(((mainWidth - 12) / 2).rounded(.down), columns >= 3 ? 320 : 380)
    }

    private var monitorHeight: CGFloat { (monitorWidth * 9 / 16).rounded() }

    private var monitors: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 10) { recordingMonitor; nextMonitor }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 12) { nextMonitor; recordingMonitor }
                    .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
            }
        }
    }

    private func monitorLabel(_ text: String, color: Color, dot: Color? = nil) -> some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(color)
        }
        .frame(height: 14)
    }

    private var nextMonitor: some View {
        let tile = queued
        return VStack(alignment: .leading, spacing: 5) {
            monitorLabel("NEXT", color: Brand.link)
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07))
                if let tile {
                    PreviewImage(picture: previews.box(for: tile.id))
                    monitorName(tile.label)
                } else {
                    Text("Click a scene to line it up").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                }
            }
            .frame(width: monitorWidth, height: monitorHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tile != nil ? AnyShapeStyle(Brand.green) : AnyShapeStyle(Color.primary.opacity(0.14)),
                              style: StrokeStyle(lineWidth: tile != nil ? 2.5 : 1, dash: tile != nil ? [] : [4, 3])))
            .animation(spring, value: tile?.id)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.map { "Next: \($0.label)" } ?? "Next: nothing lined up")
    }

    private var recordingMonitor: some View {
        let ring: Color = monitor == .recording ? MeetingTheme.red : monitor == .paused ? Brand.net : Color.primary.opacity(0.35)
        return VStack(alignment: .leading, spacing: 5) {
            switch monitor {
            case .recording: monitorLabel("RECORDING", color: MeetingTheme.red, dot: MeetingTheme.red)
            case .paused: monitorLabel("PAUSED", color: Brand.netText, dot: Brand.net)
            case .saving: monitorLabel("SAVING", color: .secondary)
            case .startsOn: monitorLabel("RECORDING STARTS ON", color: .secondary)
            }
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
            .frame(width: monitorWidth, height: monitorHeight)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live.map { "Recording \(monitor == .startsOn ? "starts on" : "now"): \($0.label)" } ?? "Recording preview")
    }

    private func monitorName(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(5)
    }

    // MARK: Transport (R35.2, R35.4, R35.5)

    private var transport: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                cutButton
                secondaryButton("Fade", key: "F", enabled: queued != nil, help: "Cross-fade to the lined-up scene over half a second (F)",
                                label: queued.map { "Fade to \($0.label)" } ?? "Fade, line up a scene first") { model.actions.fade() }
                    .frame(width: 70)
                if RecordModeRules.showsAuto(recordMode: s.recordMode) { autoButton.frame(width: 70) }
                iconButton("arrow.uturn.backward", enabled: s.canGoBack, help: "Back to the scene before (B)", label: "Back to the previous scene") { model.actions.back() }
            }
            .frame(height: 34)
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
        .animation(spring, value: s.auto)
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

    // MARK: The shots (R35.3)

    private var shotsRegion: some View {
        VStack(spacing: 6) {
            HStack {
                Text("SCENES").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                Text("\u{00B7} click to line up, double-click to cut").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button { model.actions.editShots() } label: {
                    Text("Edit scenes\u{2026}").font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.link)
                }
                .buttonStyle(.plain).background(PointerCursor())
                .help("Make your own scenes, or change the built-in ones, in Settings")
                .accessibilityLabel("Edit scenes")
            }
            .frame(height: 16)
            if s.studioOn {
                grid
            } else {
                Text(StudioSwitchRules.panelOffNote)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var grid: some View {
        GeometryReader { geo in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: Self.gap), count: columns), spacing: Self.gap) {
                    ForEach(s.tiles) { tile in
                        cell(tile)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                    }
                }
                .frame(width: mainWidth, alignment: .leading)
                .animation(spring, value: s.tiles.map(\.id))
                .animation(spring, value: live?.id)
                .animation(spring, value: queued?.id)
                .background(GeometryReader { g in
                    Color.clear.preference(key: GridOffsetKey.self, value: -g.frame(in: .named("shotGrid")).minY)
                })
            }
            .scrollBounceBehavior(.basedOnSize)
            .coordinateSpace(name: "shotGrid")
            .onPreferenceChange(GridOffsetKey.self) { scrollOffset = $0 }
            .onAppear { viewport = geo.size.height }
            .onChange(of: geo.size.height) { _, h in viewport = h }
        }
        .frame(minHeight: side && columns < 3 ? R.sideGridMinHeight(tileHeight: tileHeight, gap: Self.gap) : tileHeight, maxHeight: .infinity)
        .layoutPriority(1)
        .onChange(of: visibleIDs) { _, ids in model.actions.setVisible(Set(ids)) }
        .onAppear { model.actions.setVisible(Set(visibleIDs)) }
    }

    /// One shot: the picture, its key and name; the red or neutral ring and the REC / Starts here tag on the live one,
    /// the green ring and NEXT on the lined-up one; a pencil on hover. One click lines it up, two cut.
    private func cell(_ tile: ShotTile) -> some View {
        let hovered = hoveredTile == tile.id
        let ring: Color = monitor == .recording ? MeetingTheme.red : monitor == .paused ? Brand.net : Color.primary.opacity(0.8)
        return ZStack {
            ShotTileFace(tile: tile, picture: previews.box(for: tile.id),
                         subtitle: tile.shot == .activeSpeaker ? s.speakerName : nil, width: tileWidth, height: tileHeight)
            if tile.isLive {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ring, lineWidth: 2.5)
                    .matchedGeometryEffect(id: "ring-live", in: rings)
                    .allowsHitTesting(false)
            } else if tile.isQueued {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Brand.green, lineWidth: 2.5)
                    .matchedGeometryEffect(id: "ring-next", in: rings)
                    .allowsHitTesting(false)
            }
            tag(for: tile)
            ClickCatcher { count in
                if count >= 2 { model.actions.hotCutTile(tile.id) } else { model.actions.pickTile(tile.id) }
            }
            if hovered {
                Button { model.actions.editShot(tile.id) } label: {
                    Image(systemName: "pencil").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.9))
                .help("Edit scene")
                .accessibilityLabel("Edit scene \(tile.label)")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(4)
                .transition(.opacity)
            }
        }
        .frame(width: tileWidth, height: tileHeight)
        .scaleEffect(hovered && !reduceMotion ? 1.025 : 1)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { inside in
            if inside { hoveredTile = tile.id } else if hoveredTile == tile.id { hoveredTile = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SwitcherRules.tileSpoken(label: tile.label, key: tile.key, isLive: tile.isLive, isQueued: tile.isQueued, monitor: monitor))
        .accessibilityHint("Lines it up next. Cut with Return.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(tile.isLive ? .isSelected : [])
        .accessibilityAction { model.actions.pickTile(tile.id) }
        .accessibilityAction(named: "Cut to this scene") { model.actions.hotCutTile(tile.id) }
        .accessibilityAction(named: "Edit scene") { model.actions.editShot(tile.id) }
        .contextMenu {
            if tile.hasCorner {
                ForEach(Corner.allCases, id: \.self) { corner in
                    Button { model.actions.setCorner(corner) } label: {
                        if s.choices.corner == corner { Label(R.cornerName(corner), systemImage: "checkmark") }
                        else { Text(R.cornerName(corner)) }
                    }
                }
            }
        }
        .help(tile.key.map { "\(tile.label) (\($0))" } ?? tile.label)
    }

    /// REC (red), Paused (amber), Starts here (neutral) on the live tile; NEXT on the lined-up one.
    @ViewBuilder private func tag(for tile: ShotTile) -> some View {
        if tile.isLive || tile.isQueued {
            let text = tile.isLive ? SwitcherRules.liveTag(monitor) : "NEXT"
            let fill: Color = tile.isLive ? (monitor == .recording ? MeetingTheme.red : Color.black.opacity(0.65)) : Brand.labelFill
            HStack(spacing: 4) {
                if tile.isLive, monitor == .paused { Circle().fill(Brand.net).frame(width: 5, height: 5) }
                Text(text).font(.system(size: 8.5, weight: .bold)).tracking(0.3).foregroundStyle(.white)
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(fill, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 5).padding(.trailing, hoveredTile == tile.id ? 30 : 5)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    // MARK: On the recording (R35.14)

    private var waitingCount: Int { s.chat.waiting.count }
    /// How many rows the section lists before it says "and N more" (more fit in the wide window).
    private var waitingCap: Int { wide ? 8 : 3 }
    private var shownCap: Int { wide ? 6 : 2 }
    private var overlaysOff: Bool { s.overlays.chatStyle == .off && !s.overlays.reactionsOn }

    /// R36.3: the chat and reactions section is a meeting thing.
    private var showsOnRecording: Bool { RecordModeRules.showsOnTheRecording(recordMode: s.recordMode) }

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
                .help("Choose what is added to every recording, in Settings > Scenes")
                .accessibilityLabel("Scene settings")
            }
            if overlaysOff {
                Text("Nothing is added to the recording").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            if s.overlays.chatStyle != .off { queue }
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

    private var chatChipTitle: String {
        switch s.overlays.chatStyle {
        case .off: return "Chat: Off"
        case .window: return "Chat: Window"
        case .liveComments: return "Chat: Live comments"
        }
    }

    private var chatChip: some View {
        Menu {
            ForEach(ChatOverlayStyle.allCases, id: \.self) { style in
                Button { model.actions.setChatStyle(style) } label: {
                    if s.overlays.chatStyle == style { Label(style.title, systemImage: "checkmark") } else { Text(style.title) }
                }
            }
        } label: {
            chipFace(chatChipTitle, on: s.overlays.chatStyle != .off, menu: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Show the meeting's chat on the recording")
        .accessibilityLabel("Chat on the recording")
        .accessibilityValue(s.overlays.chatStyle.title)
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
            Text("Chat on the recording").font(.system(size: 13))
            // The house switcher, filling the popover's width: the native segmented Picker gave every segment the
            // widest label's width (3 x "Live comments") and ran past both edges of the 300 pt popover (R24.9).
            GreenroomSegmented("Chat on the recording", selection: Binding(get: { s.overlays.chatStyle }, set: { model.actions.setChatStyle($0) }),
                               options: ChatOverlayStyle.allCases) { Text($0.title).font(.system(size: 11)) }
                .fullWidth()
            Collapsible(hidden: s.overlays.chatStyle == .off) {
                Picker("Chat corner", selection: Binding(get: { s.overlays.chatCorner }, set: { model.actions.setChatCorner($0) })) {
                    ForEach(Corner.allCases, id: \.self) { Text(RecordingPanelRules.cornerName($0)).tag($0) }
                }
                .pickerStyle(.menu)
                .font(.system(size: 13))
            }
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
        Collapsible(hidden: s.overlays.chatStyle == .off) {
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

private struct GridOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// One tile's picture with its label and key (the rings, tags and pencil are the cell's, R35.3).
struct ShotTileFace: View {
    let tile: ShotTile
    @ObservedObject var picture: TilePicture
    var subtitle: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.1))
            if let image = picture.image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: tile.cornerCamera.map { ShotTileRules.labelOnLeading(corner: $0.corner) } ?? true ? .bottomLeading : .bottomTrailing) {
            // R32.3: the label stays on the side away from the corner camera and never reaches under it.
            VStack(alignment: .leading, spacing: 0) {
                Text(tile.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 9)).lineLimit(1).opacity(0.8) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .frame(maxWidth: ShotTileRules.labelMaxWidth(tileWidth: width, widthFraction: tile.cornerCamera?.widthFraction),
                   alignment: .leading)
            .padding(4)
        }
        .overlay(alignment: .topLeading) {
            // R32.3: whose face is in the corner, on the camera itself (this preview only, never the recording).
            if let camera = tile.cornerCamera, let name = tile.cameraName {
                let r = ShotTileRules.cornerCamera(in: CGSize(width: width, height: height), corner: camera.corner,
                                                   widthFraction: camera.widthFraction)
                let chip = ShotTileRules.cameraChip(camera: r, tile: CGSize(width: width, height: height))
                Text(name).font(.system(size: 7, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .frame(maxWidth: chip.maxWidth, alignment: chip.trailing ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(name)
                    .offset(x: chip.trailing ? r.maxX - 2 - chip.maxWidth : r.minX + 2, y: r.maxY - 12)
            }
        }
        .overlay(alignment: .topLeading) {
            if let key = tile.key {
                Text("\(key)").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(4)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

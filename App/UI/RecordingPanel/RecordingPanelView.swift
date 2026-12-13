//
//  RecordingPanelView.swift
//  Greenroom
//
//  The Studio panel as a control room (docs/specs/studio-recording.md, R20), drawn from
//  plain values so the off-screen render (scripts/render/recording-panel.sh) can fill it
//  with sample data: the program large on top (red border and REC during a take, LIVE
//  otherwise), a "<Name> is sharing" button when someone else shares (R20.8), the grid of
//  live shot tiles (click or number key cuts; live tile outlined in red; right-click on a
//  Share + camera tile for its corner; 0.5 s hover enlarges), and a gear for the switches
//  (R20.6). Only the tiles in the scroll range ask for a picture (R20.5). It floats over
//  content, so it is glass (DESIGN.md, Glass); text uses semantic styles.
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
    /// R20.8 (superseded by `notice`, R34.6)
    var banner: ShotTileRules.Banner?
    /// R34: the owner's name, Auto, the line that shows for a while, whether Back has somewhere to go, who shares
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
    /// R16.2, R16.4, R16.5: why the other people are not in the picture; nil when nothing is wrong.
    var permissionSentence: String?
    /// R16.4: show Ask again (refused, and a minute since the last ask).
    var offersAskAgain = false
    var canAskAgain = false
}

struct RecordingPanelActions {
    /// A tile (by id) or its number key was pressed: cut to it (R20.3).
    var pickTile: (String) -> Void = { _ in }
    /// R34.6: S, and the banner's button: line the sharer up (again: cut).
    var cutToShare: () -> Void = {}
    /// R34: double-click (hot cut), Cut, Fade, Back, Auto, Resume, the key map, the hover pencil.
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
    /// R34.2: the key map overlay (opened by "?" from any host).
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
    /// The floating panel's own height is capped to the screen (R30.17): its content then scrolls. The probes that
    /// measure the full height leave it off.
    var scrolls = false
    /// The held-by-the-filter list starts open (the off-screen render shows it so).
    var heldStartsOpen = false
    @State private var gearOpen = false
    @State private var heldBanner: ShotTileRules.Banner?
    @State private var scrollOffset: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var hoverTask: Task<Void, Never>?
    @State private var enlarged: String?
    @State private var heldOpen = false

    static let width: CGFloat = 440
    /// The gear popover's outer width (14 pt padding each side); every row fits the rest (R24.9).
    static let gearWidth: CGFloat = 300
    /// The floating panel's grid is a fixed window onto the tiles (3 rows of the 3 columns).
    static let floatingGridHeight: CGFloat = 262
    private static let pad: CGFloat = 16
    private static let gap: CGFloat = 8
    /// What the side panel's column gives the content: its width less the padding both sides.
    static let sideContentWidth: CGFloat = MeetingTheme.sidePanelWidth - 2 * pad
    /// The side style's column width: the Meeting window's, or the popped-out window's own (side-panels R4).
    var sideWidth: CGFloat = MeetingTheme.sidePanelWidth
    private var contentWidth: CGFloat { (style == .side ? sideWidth - 2 * Self.pad : Self.width - 2 * Self.pad) }
    private var side: Bool { style == .side }
    private typealias R = RecordingPanelRules

    private var s: RecordingPanelState { model.state }
    private var columns: Int { ShotTileRules.columns(width: contentWidth) }
    private var tileWidth: CGFloat { (contentWidth - Self.gap * CGFloat(columns - 1)) / CGFloat(columns) }
    private var tileHeight: CGFloat { (tileWidth * 9 / 16).rounded() }

    /// R20.5: the tiles whose rows touch the grid's viewport.
    private var visibleIDs: [String] {
        let range = ShotTileRules.visible(count: s.tiles.count, columns: columns, rowHeight: tileHeight, spacing: Self.gap,
                                          scrollOffset: scrollOffset, viewportHeight: viewport)
        return range.map { s.tiles[$0].id }
    }

    var body: some View {
        if side {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if scrolls {
            ScrollView(.vertical) { content.frame(width: Self.width) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: Self.width)
                .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxHeight: .infinity, alignment: .top)
        } else {
            content
                .frame(width: Self.width)
                .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var content: some View {
        VStack(spacing: 12) {
            program
            permissionLine
            Collapsible(hidden: s.banner == nil) {
                if let b = s.banner ?? heldBanner { bannerButton(b) }
            }
            grid
            editShotsLink
            chatStrip
        }
        .padding(Self.pad)
        .onChange(of: s.banner) { _, now in if now != nil { heldBanner = now } }
        .onAppear { heldBanner = s.banner; heldOpen = heldStartsOpen }
    }

    /// R33.6: opens Settings > Studio > Shots with the shot on air selected.
    private var editShotsLink: some View {
        Button { model.actions.editShots() } label: {
            Text("Edit shots\u{2026}").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Brand.link)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Make your own shots, or change the built-in ones, in Settings")
        .accessibilityLabel("Edit shots")
    }

    // MARK: The program (R20.1)

    private var tagInfo: (text: String, live: Bool) { R.tag(recording: s.recording, paused: s.paused, saving: s.saving) }

    private var program: some View {
        let onTake = tagInfo.live
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08))
            if let picture = feed.picture, s.hasProgram {
                Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else {
                Text(R.noPreview).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topLeading) { tag.padding(8) }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                gearButton
                if !side { closeButton }
            }
            .padding(8)
        }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(onTake ? MeetingTheme.red : Color.primary.opacity(0.12), lineWidth: onTake ? 3 : 0.5))
        .accessibilityLabel("Program preview, \(tagInfo.text)")
    }

    private func chip(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Color.black.opacity(0.6), in: Circle())
            .contentShape(Circle())
    }

    private var closeButton: some View {
        Button { model.actions.close() } label: { chip("xmark") }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .help("Close Studio (Esc)")
            .accessibilityLabel("Close Studio")
    }

    /// R20.6: chat, reactions and Fades (R29.4: the send-to-the-meeting switches are gone).
    private var gearButton: some View {
        Button { gearOpen.toggle() } label: { chip("gearshape.fill") }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .help("Chat and reactions on the recording, and fades")
            .accessibilityLabel("Studio settings")
            .popover(isPresented: $gearOpen, arrowEdge: .bottom) {
                switches.padding(14).frame(width: Self.gearWidth)
            }
    }

    private var tag: some View {
        let t = tagInfo
        return HStack(spacing: 5) {
            Circle().fill(t.live ? MeetingTheme.red : Color.white.opacity(0.5)).frame(width: 7, height: 7)
            Text(t.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.black.opacity(0.6), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    // MARK: Someone is sharing (R20.8)

    private func bannerButton(_ b: ShotTileRules.Banner) -> some View {
        Button { model.actions.cutToShare() } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.inset.bottomtrailing.filled").font(.system(size: 13, weight: .semibold))
                Text(b.text).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text("S").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.labelFill))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .help("Cut to their share, with their camera on top (S)")
        .accessibilityLabel(b.text)
        .accessibilityValue("Key S")
    }

    // MARK: The tiles (R20.2, R20.7)

    private var grid: some View {
        GeometryReader { geo in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: Self.gap), count: columns), spacing: Self.gap) {
                    ForEach(s.tiles) { tile in tileButton(tile) }
                }
                .frame(width: contentWidth, alignment: .leading)
                .background(GeometryReader { g in
                    Color.clear.preference(key: GridOffsetKey.self, value: -g.frame(in: .named("shotGrid")).minY)
                })
            }
            .coordinateSpace(name: "shotGrid")
            .onPreferenceChange(GridOffsetKey.self) { scrollOffset = $0 }
            .onAppear { viewport = geo.size.height }
            .onChange(of: geo.size.height) { _, h in viewport = h }
            .overlay { enlargedPreview }
        }
        .frame(height: side ? nil : Self.floatingGridHeight)
        // R30.17: in the side panel the grid keeps at least two rows and takes what the chat list does not need.
        .frame(minHeight: side ? R.sideGridMinHeight(tileHeight: tileHeight, gap: Self.gap) : nil,
               maxHeight: side ? .infinity : nil)
        .layoutPriority(side ? 1 : 0)
        .onChange(of: visibleIDs) { _, ids in model.actions.setVisible(Set(ids)) }
        .onAppear { model.actions.setVisible(Set(visibleIDs)) }
    }

    private func tileButton(_ tile: ShotTile) -> some View {
        Button {
            hoverTask?.cancel(); enlarged = nil
            model.actions.pickTile(tile.id)
        } label: {
            ShotTileFace(tile: tile, picture: previews.box(for: tile.id),
                         subtitle: tile.shot == .activeSpeaker ? s.speakerName : nil,
                         width: tileWidth, height: tileHeight, recording: tagInfo.live)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .onHover { inside in hover(tile.id, inside) }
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
        .accessibilityLabel(tile.label)
        .accessibilityValue(tile.key.map { "Key \($0)" } ?? "")
        .accessibilityAddTraits(tile.isLive ? .isSelected : [])
    }

    /// R20.4: after 0.5 s on a tile, a larger copy of it over the grid.
    private func hover(_ id: String, _ inside: Bool) {
        hoverTask?.cancel()
        if inside {
            hoverTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(ShotTileRules.hoverDelay * 1_000_000_000))
                if !Task.isCancelled { enlarged = id }
            }
        } else if enlarged == id {
            enlarged = nil
        }
    }

    @ViewBuilder private var enlargedPreview: some View {
        if let id = enlarged, let tile = s.tiles.first(where: { $0.id == id }) {
            let w = min(contentWidth, ShotTileRules.previewSize.width)
            ShotTileFace(tile: tile, picture: previews.box(for: id),
                         subtitle: tile.shot == .activeSpeaker ? s.speakerName : nil,
                         width: w, height: (w * 9 / 16).rounded(), large: true, recording: tagInfo.live)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                .allowsHitTesting(false)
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
            HomeTileToggleRow(title: "Fades",
                              isOn: Binding(get: { s.fades }, set: { model.actions.setFades($0) }),
                              help: "A short cross-fade when the shot changes.")
        }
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


// MARK: The Chat strip (R22.2) and moderation switches (R22.1, R22.4)

extension RecordingPanelView {
    /// The strip's list is a fixed window, so the panel's size depends only on whether the strip is there.
    static let chatListHeight: CGFloat = 250

    /// Under the grid: what waits for Show, what is on the recording (Hide), what the filter holds. It folds
    /// away when the chat overlay is Off (the same rule as the gear's corner menu).
    fileprivate var chatStrip: some View {
        Collapsible(hidden: s.overlays.chatStyle == .off) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(s.chat.title).font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                    if s.chat.offersShowAll {
                        Button("Show all") { model.actions.chatShowAll() }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Brand.link)
                            .help("Put every waiting message on the recording")
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if s.chat.waiting.isEmpty && s.chat.shown.isEmpty && s.chat.held.isEmpty {
                            Text(s.overlays.approveFirst ? "Nothing waiting. New chat appears here for you to show."
                                                         : "Chat shows on the recording as it arrives.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        ForEach(Array(s.chat.waiting.enumerated()), id: \.element.id) { i, row in
                            waitingRow(row, isTop: i == 0)
                        }
                        if !s.chat.shown.isEmpty {
                            Text("On the recording").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.top, s.chat.waiting.isEmpty ? 0 : 4)
                            ForEach(s.chat.shown) { row in shownRow(row) }
                        }
                        if let line = s.chat.heldLine {
                            heldSection(line)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Floating: a fixed window, so the panel's height depends only on whether the strip is there.
                // Side: flexible, so a short column keeps its tile grid (R30.17).
                .frame(minHeight: side ? R.chatListMinHeight : Self.chatListHeight,
                       maxHeight: Self.chatListHeight)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(s.chat.title)
        }
    }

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

    private func waitingRow(_ row: ChatRow, isTop: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            nameAndText(row)
            smallButton("Show", key: isTop ? "\u{21A9}" : nil, filled: true,
                        help: isTop ? "Put it on the recording (Return)" : "Put it on the recording") { model.actions.chatShow(row.id) }
                .accessibilityLabel("Show \(row.sender)'s message")
            smallButton("Skip", key: isTop ? "\u{232B}" : nil,
                        help: isTop ? "Leave it off the recording (Delete)" : "Leave it off the recording") { model.actions.chatSkip(row.id) }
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

/// One tile's picture with its label and key; the live one has a red outline (R20.3).
struct ShotTileFace: View {
    let tile: ShotTile
    @ObservedObject var picture: TilePicture
    var subtitle: String?
    let width: CGFloat
    let height: CGFloat
    var large = false
    /// A take is rolling: only then is the live tile outlined in red (R30.18); otherwise it is outlined in the brand green.
    var recording = false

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
                Text(tile.label).font(.system(size: large ? 12 : 10, weight: .semibold)).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: large ? 11 : 9)).lineLimit(1).opacity(0.8) }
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
                Text(name).font(.system(size: large ? 9 : 7, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .frame(maxWidth: chip.maxWidth, alignment: chip.trailing ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(name)
                    .offset(x: chip.trailing ? r.maxX - 2 - chip.maxWidth : r.minX + 2, y: r.maxY - (large ? 16 : 12))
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
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(tile.isLive ? (recording ? MeetingTheme.red : Brand.green) : Color.primary.opacity(0.12),
                          lineWidth: tile.isLive ? 2.5 : 0.5))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

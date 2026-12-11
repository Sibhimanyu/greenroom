//
//  RecordingPanelView.swift
//  Greenroom
//
//  The recording panel's picture (docs/specs/studio-recording.md, R14), drawn from
//  plain values so the off-screen render (scripts/render/recording-panel.sh) can
//  fill it with sample data: the live program preview with its take tag, one
//  button per shot with its number key, the choices the selected shot needs
//  (folded away when it needs none), and the two switches. It floats over
//  content, so it is glass (DESIGN.md, Glass); text uses semantic styles.
//
import SwiftUI
import AppKit

struct RecordingPanelState: Equatable {
    var shot: Shot = .myStage
    var choices = ShotChoices()
    /// Everyone else in the meeting, in roster order.
    var people: [PanelPerson] = []
    /// Who Active speaker is showing right now.
    var speakerName: String?
    var recording = false
    var paused = false
    var saving = false
    var sendToMeeting = false
    /// R19: camera and screen go to the meeting as two pictures; whether "Send to the meeting too" is
    /// offered with them (it is not), the one line why, and the sentence after Zoom refused the share.
    var separateChannels = false
    var offersSend = true
    var sendHiddenReason: String?
    var channelFallback: String?
    var fades = true
    /// The program exists (a meeting's picture is being made); until then the preview waits.
    var hasProgram = true
    /// R16.2, R16.4, R16.5: why the other people are not in the picture; nil when nothing is wrong.
    var permissionSentence: String?
    /// R16.4: show Ask again (refused, and a minute since the last ask).
    var offersAskAgain = false
    var canAskAgain = false
}

struct RecordingPanelActions {
    var pickShot: (Int) -> Void = { _ in }
    var setPerson: (UInt32?) -> Void = { _ in }
    var setSecond: (UInt32?) -> Void = { _ in }
    var setCorner: (Corner) -> Void = { _ in }
    var setSend: (Bool) -> Void = { _ in }
    var setSeparate: (Bool) -> Void = { _ in }
    var setFades: (Bool) -> Void = { _ in }
    var askAgain: () -> Void = {}
    var close: () -> Void = {}
}

/// The newest preview picture. Its own object so a frame redraws only the picture.
final class RecordingPreviewFeed: ObservableObject {
    @Published var picture: NSImage?
}

final class RecordingPanelModel: ObservableObject {
    @Published var state = RecordingPanelState()
    var actions = RecordingPanelActions()
}

/// The two hosts of the one view (R14.6): the floating glass panel beside the Bar, and the
/// Meeting window's side panel, which sits on the window's own frost with its own header.
enum RecordingPanelStyle { case floating, side }

struct RecordingPanelView: View {
    @ObservedObject var model: RecordingPanelModel
    @ObservedObject var feed: RecordingPreviewFeed
    var style: RecordingPanelStyle = .floating
    /// The choices row keeps its last content while it folds away.
    @State private var heldRow = RecordingPanelRules.ChoiceRow()

    static let width: CGFloat = 440
    private static let pad: CGFloat = 16
    /// What the side panel's column gives the content: its width less the padding both sides.
    static let sideContentWidth: CGFloat = MeetingTheme.sidePanelWidth - 2 * pad
    private var contentWidth: CGFloat { (style == .side ? Self.sideContentWidth : Self.width - 2 * Self.pad) }
    private var side: Bool { style == .side }
    private typealias R = RecordingPanelRules

    private var s: RecordingPanelState { model.state }
    private var row: R.ChoiceRow { R.choiceRow(for: s.shot) }

    var body: some View {
        if side {
            ScrollView { content.frame(width: Self.sideContentWidth) }
                .scrollIndicators(.automatic)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            content
                .frame(width: Self.width)
                .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var content: some View {
        VStack(spacing: 12) {
            preview
            shotRow
            speakerLine
            permissionLine
            Collapsible(hidden: row.isEmpty) {
                choices(row.isEmpty ? heldRow : row)
                    .padding(.top, 2)
            }
            Divider().opacity(0.5)
            switches
        }
        .padding(Self.pad)
        .onChange(of: row) { _, now in if !now.isEmpty { heldRow = now } }
        .onAppear { if !row.isEmpty { heldRow = row } }
    }

    // MARK: Preview

    private var preview: some View {
        ZStack {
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
        .overlay(alignment: .topTrailing) { if !side { closeButton.padding(8) } }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityLabel("Program preview")
    }

    private var closeButton: some View {
        Button { model.actions.close() } label: {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.black.opacity(0.6), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .help("Close the recording panel (Esc)")
        .accessibilityLabel("Close the recording panel")
    }

    private var tag: some View {
        let t = R.tag(recording: s.recording, paused: s.paused, saving: s.saving)
        return HStack(spacing: 5) {
            Circle().fill(t.live ? Color.red : Color.white.opacity(0.5)).frame(width: 7, height: 7)
            Text(t.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.black.opacity(0.6), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    // MARK: Shots

    private var shotRow: some View {
        let columns = R.shotColumns(width: contentWidth)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
            ForEach(R.buttons, id: \.key) { shot in shotButton(shot) }
        }
    }

    private func shotButton(_ shot: Shot) -> some View {
        let live = s.shot.key == shot.key
        let available = R.isAvailable(key: shot.key, people: s.people)
        return Button { model.actions.pickShot(shot.key) } label: {
            VStack(spacing: 3) {
                Image(systemName: R.symbol(for: shot)).font(.system(size: 15, weight: .semibold))
                    .frame(height: 20)
                Text(shot.label).font(.system(size: 11, weight: live ? .semibold : .regular))
                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(height: 28, alignment: .top)
                Text("\(shot.key)").font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(live ? Color.white.opacity(0.85) : Color.secondary)
            }
            .foregroundStyle(live ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(live ? Brand.green : Color.primary.opacity(0.07)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .disabled(!available)
        .opacity(available ? 1 : 0.4)
        .help(available ? "\(shot.label) (\(shot.key))" : (R.unavailableReason(key: shot.key) ?? shot.label))
        .accessibilityLabel(shot.label)
        .accessibilityValue("Key \(shot.key)")
        .accessibilityAddTraits(live ? .isSelected : [])
    }

    /// Under Active speaker: who it shows. The line is always there, so nothing jumps.
    private var speakerLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform").font(.system(size: 10, weight: .semibold))
            Text(s.speakerName ?? "Nobody speaking yet").font(.system(size: 11)).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, -6)
        .accessibilityLabel("Active speaker: \(s.speakerName ?? "nobody yet")")
    }

    // MARK: Choices

    @ViewBuilder private func choices(_ row: R.ChoiceRow) -> some View {
        if side {
            // 288 pt cannot hold two pickers and a corner side by side: one under the other.
            VStack(alignment: .leading, spacing: 8) { choiceItems(row) }
        } else {
            HStack(spacing: 8) { choiceItems(row) }.frame(height: 34)
        }
    }

    @ViewBuilder private func choiceItems(_ row: R.ChoiceRow) -> some View {
        Group {
            if row.firstPerson {
                personPicker(title: row.secondPerson ? "First" : (row.corner ? "Camera" : "Who"),
                             selected: s.choices.person, allowsNone: row.corner) { model.actions.setPerson($0) }
            }
            if row.secondPerson {
                personPicker(title: "Second", selected: s.choices.second, allowsNone: false) { model.actions.setSecond($0) }
            }
            if row.corner {
                if !side { Spacer(minLength: 0) }
                cornerPicker
            }
            if !row.corner && !side { Spacer(minLength: 0) }
        }
    }

    private func personPicker(title: String, selected: UInt32?, allowsNone: Bool,
                              pick: @escaping (UInt32?) -> Void) -> some View {
        let name = s.people.first { $0.id == selected }?.name ?? (allowsNone ? "No camera" : "Choose")
        return HStack(spacing: 6) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(name).font(.system(size: 12)).lineLimit(1)
                if side { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .frame(maxWidth: side ? .infinity : 150, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay {
                MenuPopUpOverlay(label: "\(title): \(name)", below: true) {
                    var entries: [MenuEntry] = []
                    if allowsNone { entries.append(.item("No camera", checked: selected == nil) { pick(nil) }) }
                    entries += s.people.map { p in .item(p.name, checked: p.id == selected) { pick(p.id) } }
                    return entries
                }
            }
        }
    }

    /// Four corners as a tiny screen; the chosen corner is filled.
    private var cornerPicker: some View {
        HStack(spacing: 6) {
            Text("Corner").font(.system(size: 11)).foregroundStyle(.secondary)
            VStack(spacing: 2) {
                HStack(spacing: 2) { cornerCell(.topLeft); cornerCell(.topRight) }
                HStack(spacing: 2) { cornerCell(.bottomLeft); cornerCell(.bottomRight) }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
    }

    private func cornerCell(_ corner: Corner) -> some View {
        let on = s.choices.corner == corner
        return Button { model.actions.setCorner(corner) } label: {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(on ? Brand.green : Color.primary.opacity(0.18))
                .frame(width: 20, height: 9)
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(R.cornerName(corner))
        .accessibilityLabel(R.cornerName(corner))
        .accessibilityAddTraits(on ? .isSelected : [])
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

    private var switches: some View {
        VStack(alignment: .leading, spacing: 8) {
            // R19.5: with separate channels on, the single-picture switch is hidden, with one line why.
            VStack(alignment: .leading, spacing: 2) {
                if s.offersSend {
                    HomeTileToggleRow(title: "Send to the meeting too",
                                      isOn: Binding(get: { s.sendToMeeting }, set: { model.actions.setSend($0) }),
                                      help: R.sendCaption)
                    Text(R.sendCaption).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let why = s.sendHiddenReason {
                    Text(why).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HomeTileToggleRow(title: "Send my camera and screen separately",
                                  isOn: Binding(get: { s.separateChannels }, set: { model.actions.setSeparate($0) }),
                                  help: R.separateCaption)
                Text(s.channelFallback ?? R.separateCaption).font(.system(size: 11))
                    .foregroundStyle(s.channelFallback == nil ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HomeTileToggleRow(title: "Fades",
                              isOn: Binding(get: { s.fades }, set: { model.actions.setFades($0) }),
                              help: "A short cross-fade when the shot changes.")
        }
    }
}

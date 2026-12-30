//
//  HomeTilePanels.swift
//
//  The shared shell for the popovers that open from Home's tiles (Look,
//  Camera, and the tiles to come): a compact header (title, current value,
//  one line saying what the tile does, optional art), sections, rows of choice
//  tiles, list rows for devices, toggle rows whose dependents collapse when
//  off, and a footer link into the right Settings tab.
//
//  The popover itself is the system's (it is already glass, and takes no
//  focus from anything but Home). This is only its content. Pure rules:
//  HomeTilePanelRules.swift.
//
import SwiftUI

// MARK: - Shell

struct HomeTilePanel<Content: View>: View {
    /// Shown uppercase, as the section label ("LOOK").
    let title: String
    /// The tile's one line, from its old hover card ("Which camera you appear on.").
    var summary: String?
    /// The current value, trailing on the title line.
    var value: String?
    /// An optional extra line under the summary, with an SF Symbol.
    var note: (symbol: String, text: String)?
    /// Where this setting's value lives ("Saved to Raj San Mode", "For this meeting": MeetingSetupLine). nil hides it.
    var setupLine: String?
    /// Small art at the header's leading edge (the old hover card's schematic).
    var art: AnyView?
    /// Space between the header, the sections and the footer; the More panel packs tighter.
    var spacing: CGFloat = HomeTileMetrics.sectionSpacing
    /// Footer link ("More look settings…"); nil hides the footer.
    var moreTitle: String?
    var onMore: (() -> Void)?
    /// The panel's outer width: one for every Home pop-out. nil lets the content decide (Look's five
    /// shape tiles are wider than the others).
    var width: CGFloat? = HomeTileMetrics.width
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()   // crash hunt 2026-12-15 (Greenroom-body-changes.log); remove when found
        #endif
        VStack(alignment: .leading, spacing: spacing) {
            header
            content()
            if let moreTitle, let onMore {
                Button(moreTitle, action: onMore)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Brand.link)
            }
        }
        .padding(HomeTileMetrics.padding)
        .frame(width: width)
    }

    @ViewBuilder private var header: some View {
        if let art {
            HStack(alignment: .center, spacing: 10) {
                // The hover card's 248x104 drawing, at half size.
                art.frame(width: 248, height: 104)
                    .scaleEffect(0.5)
                    .frame(width: 124, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                titleLines
            }
        } else {
            titleLines
        }
    }

    private func valueText(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private var titleLines: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Title and value share a line when both fit whole; beside the art the line is
            // narrow ("SCREEN · AT START" wrapped and cut "Whole screen" to "Whole scre..."), so
            // then the value takes its own line under the title.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    HomeTileLabel(text: title).fixedSize()
                    if let value {
                        Spacer(minLength: 8)
                        valueText(value).fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HomeTileLabel(text: title)
                    if let value { valueText(value).lineLimit(1) }
                }
            }
            if let summary {
                Text(summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note {
                Label(note.text, systemImage: note.symbol)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let setupLine {
                Text(setupLine)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Where this is kept: \(setupLine)")
            }
        }
    }
}

/// An uppercase section label.
struct HomeTileLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold)).tracking(0.5)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A labelled group inside a panel.
struct HomeTileSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HomeTileLabel(text: title)
            content()
        }
    }
}

/// "Saved in Documents/Greenroom · Show in Finder": the recordings folder (the Recording pop-outs, R24.7, R58.2).
struct HomeSavedInSection: View {
    let show: () -> Void
    var body: some View {
        HomeTileSection(title: "Saved in") {
            HStack(spacing: 8) {
                Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(.secondary)
                Text("Documents/\(AppIdentity.recordingsFolderName)").font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 8)
                Button("Show in Finder", action: show)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Brand.link)
                    .help("Open the recordings folder")
            }
        }
    }
}

// MARK: - Choice tiles

struct HomeTileChoice: Identifiable {
    var id: String
    var title: String
    var symbol: String
    var selected: Bool
    /// Why the tile is faded (`.unavailable(because:)`); nil: it can be picked.
    var reason: String? = nil
    /// A small second symbol on the corner (Only me wears the struck eye).
    var badge: String? = nil
    /// Tooltip (default: the title) and VoiceOver hint, e.g. "Click again to stop sharing" on the selected tile (R46.2).
    var help: String? = nil
    var hint: String? = nil
}

/// A row of choice tiles: arrows move, Return picks, Esc closes the popover. A row that may hold more than fits
/// `scrolls` (R134): the shared `CardStrip`, kept on the key-focused tile, else on the selected one.
struct HomeTileChoiceRow: View {
    let choices: [HomeTileChoice]
    var tileWidth: CGFloat = HomeTileMetrics.tileWidth(count: 4)
    /// Lines a label may take. One keeps every tile the same height; a row of long names asks for two.
    var labelLines = 1
    var autofocus = false
    var scrolls = false
    /// A drawn picture in place of a choice's symbol (a scene's boxes); nil keeps the symbol.
    var picture: (HomeTileChoice) -> AnyView? = { _ in nil }
    let pick: (Int) -> Void

    @State private var index = 0
    @State private var keyed = false

    /// The tile a scrolling row keeps in view.
    private var inView: String? {
        keyed && choices.indices.contains(index) ? choices[index].id : choices.first { $0.selected }?.id
    }

    var body: some View {
        Group {
            if scrolls { CardStrip(activeID: inView) { tiles } }
            else { HStack(spacing: HomeTileMetrics.tileGap) { tiles } }
        }
        .homeTileKeys(axis: .horizontal, count: choices.count, index: $index, keyed: $keyed,
                      selected: choices.firstIndex { $0.selected }, autofocus: autofocus, pick: pick)
    }

    private var tiles: some View {
        ForEach(Array(choices.enumerated()), id: \.element.id) { offset, choice in
            Button { pick(offset) } label: {
                VStack(spacing: 6) {
                    Group {
                        if let drawn = picture(choice) {
                            drawn
                        } else {
                            Image(systemName: choice.symbol)
                                .font(.system(size: 22, weight: .regular))
                                .symbolBadge(choice.badge, size: 13)
                        }
                    }
                        .frame(width: min(58, tileWidth - 6), height: 40)
                    Text(choice.title)
                        .font(.system(size: 11, weight: choice.selected ? .semibold : .regular))
                        .foregroundStyle(choice.selected ? .primary : .secondary)
                        // One line, always: the selected label's bolder
                        // weight wrapped "Whole screen" to two lines and
                        // made that tile taller than the rest (owner, 2026-11-24).
                        .lineLimit(labelLines, reservesSpace: true)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(labelLines == 1 ? 0.75 : 1)
                        // A width to scale into, or the label never shrinks.
                        .frame(maxWidth: tileWidth - 8)
                }
                .padding(.vertical, 6)
                .frame(width: tileWidth)
            }
            .greenroomTile(role: .choice(selected: choice.selected), radius: 10)
            .unavailable(because: choice.reason)
            .overlay { HomeTileKeyRing(show: keyed && index == offset, radius: 10) }
            .help(choice.help ?? choice.title)
            .accessibilityLabel(choice.title)
            .accessibilityHint(choice.hint ?? "")
            .accessibilityAddTraits(choice.selected ? .isSelected : [])
        }
    }
}

// MARK: - Device list

/// One device in a list: icon (or thumbnail), name, optional trailing detail,
/// a check when selected.
struct HomeTileListRow: View {
    var symbol: String
    var title: String
    var detail: String?
    var selected: Bool
    /// Why the row is faded (`.unavailable(because:)`); nil: it can be picked.
    var reason: String? = nil
    var keyFocused = false
    /// A quiet note after the title (secondary, regular), unlike `detail`'s green badge text.
    var note: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(selected ? Brand.link : Color.secondary)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                if let note {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.link)
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.link)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 14)
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(HomeTileRowStyle())
        .overlay { HomeTileKeyRing(show: keyFocused, radius: 8) }
        .unavailable(because: reason)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct HomeTileRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration)
    }
    private struct RowBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(configuration.isPressed ? 1 : hovering && enabled ? 0.7 : 0))
                )
                .onHover { hovering = $0 }
        }
    }
}

/// A vertical list of rows with the same keys as the choice row.
struct HomeTileList<Row: Identifiable, RowContent: View>: View {
    let rows: [Row]
    let selected: (Row) -> Bool
    var autofocus = false
    let pick: (Int) -> Void
    @ViewBuilder let row: (Row, Bool) -> RowContent

    @State private var index = 0
    @State private var keyed = false

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { offset, item in
                row(item, keyed && index == offset)
            }
        }
        .homeTileKeys(axis: .vertical, count: rows.count, index: $index, keyed: $keyed,
                      selected: rows.firstIndex(where: selected), autofocus: autofocus, pick: pick)
    }
}

// MARK: - Toggle row

/// A switch row. Put its dependents in `HomeTileDependents` so they fold away
/// when it is off (DESIGN.md, settings: collapse, not grey).
struct HomeTileToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var help: String?

    var body: some View {
        // The label on the left and the switch at the trailing edge, like the rest of the app.
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn.animatedCollapse())
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .help(help ?? title)
    }
}

/// Dependents of a toggle (or of a rule): removed and animated when `hidden`.
struct HomeTileDependents<Content: View>: View {
    let hidden: Bool
    @ViewBuilder var content: () -> Content
    var body: some View {
        Collapsible(hidden: hidden) {
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(.top, 2)
        }
    }
}

// MARK: - Keyboard

/// Faint ring on the key-focused choice (the chosen one keeps its own ring).
struct HomeTileKeyRing: View {
    let show: Bool
    let radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.45), lineWidth: 1.5)
            .opacity(show ? 1 : 0)
            .allowsHitTesting(false)
    }
}

private struct HomeTileKeys: ViewModifier {
    let axis: Axis
    let count: Int
    @Binding var index: Int
    @Binding var keyed: Bool
    let selected: Int?
    let autofocus: Bool
    let pick: (Int) -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear {
                index = HomeTileKeyRules.startIndex(selected: selected, count: count)
                if autofocus { focused = true }
            }
            .onKeyPress { press in
                let back: KeyEquivalent = axis == .horizontal ? .leftArrow : .upArrow
                let forward: KeyEquivalent = axis == .horizontal ? .rightArrow : .downArrow
                switch press.key {
                case back: step(-1); return .handled
                case forward: step(1); return .handled
                case .return where keyed && count > 0: pick(index); return .handled
                default: return .ignored   // Esc falls through and closes the popover
                }
            }
    }

    private func step(_ delta: Int) {
        // First press shows where the keyboard is; the next ones move it.
        if keyed { index = HomeTileKeyRules.moved(from: index, by: delta, count: count) }
        keyed = true
    }
}

extension View {
    func homeTileKeys(axis: Axis, count: Int, index: Binding<Int>, keyed: Binding<Bool>,
                      selected: Int?, autofocus: Bool, pick: @escaping (Int) -> Void) -> some View {
        modifier(HomeTileKeys(axis: axis, count: count, index: index, keyed: keyed,
                              selected: selected, autofocus: autofocus, pick: pick))
    }
}

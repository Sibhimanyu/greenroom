//
//  RoomsControls.swift
//  Greenroom Rooms
//
//  The shared pieces one presses or reads: main and quiet buttons, the title bar's button, the bar's square
//  button, tag, switch row, choice row, box and field. Each has a VoiceOver label. A button that cannot be used
//  takes `unavailable:` (App/ButtonReasons.swift's rule): it fades and says why when pressed.
//

import SwiftUI

enum RoomsButtonSize {
    case small, regular, big
    var height: CGFloat { self == .small ? 36 : (self == .big ? 50 : 44) }
    var padding: CGFloat { self == .small ? 15 : (self == .big ? 28 : 21) }
    var text: RoomsTextSize { self == .small ? .small : (self == .big ? .heading : .body) }
}

private struct RoomsOnCardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set on a panel and on a sand or honey card: quiet buttons, fields, choice rows and boxes turn white there.
    var roomsOnCard: Bool {
        get { self[RoomsOnCardKey.self] }
        set { self[RoomsOnCardKey.self] = newValue }
    }
}

extension View {
    func roomsOnCard() -> some View { environment(\.roomsOnCard, true) }
}

/// A pill's width. Short words are never cut to make room for a neighbour; long ones, such as a person's name,
/// give way down to `short` and take a second line.
struct RoomsPillWidth: Layout {
    var fills: Bool
    static let short: CGFloat = 240

    static func width(ideal: CGFloat, offered: CGFloat?) -> CGFloat {
        guard ideal > short, let offered else { return ideal }
        return min(ideal, max(short, offered))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let pill = subviews.first else { return .zero }
        if fills { return pill.sizeThatFits(proposal) }
        let ideal = pill.sizeThatFits(.unspecified)
        let width = Self.width(ideal: ideal.width, offered: proposal.width)
        return width == ideal.width ? ideal : pill.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The pill behind MainButton and QuietButton; also usable on a `Menu` or a link-like button.
struct RoomsPillStyle: ButtonStyle {
    var filled: Bool
    var size: RoomsButtonSize = .regular
    var destructive = false
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(style: self, configuration: configuration)
    }

    private struct Pill: View {
        let style: RoomsPillStyle
        let configuration: ButtonStyleConfiguration
        @Environment(\.roomsOnCard) private var onCard
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            RoomsPillWidth(fills: style.fillsWidth) {
                configuration.label
                    .font(.rooms(style.size.text, .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, style.size.padding)
                    .padding(.vertical, 4)
                    .frame(maxWidth: style.fillsWidth ? .infinity : nil, minHeight: style.size.height)
                    .fixedSize(horizontal: false, vertical: true)
            }
                .foregroundStyle(style.filled ? Brand.onAct : (style.destructive ? Brand.red : Brand.ink))
                .background(style.filled ? (style.destructive ? Brand.red : Brand.act)
                                         : (onCard ? Brand.surface : Brand.quiet), in: Capsule())
                .contentShape(Capsule())
                .opacity(configuration.isPressed ? 0.85 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
        }
    }
}

private struct RoomsButtonLabel: View {
    let title: String
    let icon: String?
    var beta = false
    var body: some View {
        HStack(spacing: RoomsSpace.x2) {
            if let icon { RoomsIcon(icon, small: true) }
            Text(title)
            if beta { RoomsBetaTag() }
        }
    }
}

/// The one filled button. At most one on a screen, apart from Record. `destructive` fills it red: for deleting only.
struct MainButton: View {
    let title: String
    var icon: String? = nil
    var size: RoomsButtonSize = .regular
    var destructive = false
    var fillsWidth = false
    var unavailable: String? = nil
    var spoken: String? = nil
    let action: () -> Void

    init(_ title: String, icon: String? = nil, size: RoomsButtonSize = .regular, destructive: Bool = false,
         fillsWidth: Bool = false, unavailable: String? = nil, spoken: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.size = size
        self.destructive = destructive
        self.fillsWidth = fillsWidth
        self.unavailable = unavailable
        self.spoken = spoken
        self.action = action
    }

    var body: some View {
        Button(action: action) { RoomsButtonLabel(title: title, icon: icon) }
            .buttonStyle(RoomsPillStyle(filled: true, size: size, destructive: destructive, fillsWidth: fillsWidth))
            .accessibilityLabel(spoken ?? title)
            .unavailable(because: unavailable)
    }
}

/// A button that waits: sand, or white on a card.
struct QuietButton: View {
    let title: String
    var icon: String? = nil
    var size: RoomsButtonSize = .regular
    var destructive = false
    var fillsWidth = false
    var unavailable: String? = nil
    var spoken: String? = nil
    var beta = false
    let action: () -> Void

    init(_ title: String, icon: String? = nil, size: RoomsButtonSize = .regular, destructive: Bool = false,
         fillsWidth: Bool = false, unavailable: String? = nil, spoken: String? = nil, beta: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.size = size
        self.destructive = destructive
        self.fillsWidth = fillsWidth
        self.unavailable = unavailable
        self.spoken = spoken
        self.beta = beta
        self.action = action
    }

    var body: some View {
        Button(action: action) { RoomsButtonLabel(title: title, icon: icon, beta: beta) }
            .buttonStyle(RoomsPillStyle(filled: false, size: size, destructive: destructive, fillsWidth: fillsWidth))
            .accessibilityLabel((spoken ?? title) + (beta ? ", beta" : ""))
            .unavailable(because: unavailable)
    }
}

/// A small quiet button that opens a rooms menu.
struct QuietMenuButton: View {
    let title: String
    let rows: () -> [RoomsMenuRow]
    @Environment(\.roomsOnCard) private var onCard

    init(_ title: String, rows: @escaping () -> [RoomsMenuRow]) {
        self.title = title
        self.rows = rows
    }

    var body: some View {
        RoomsMenuButton(name: title, rows: rows) {
            HStack(spacing: RoomsSpace.x2) {
                Text(title)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(Brand.muted)
            }
            .font(.rooms(RoomsButtonSize.small.text, .semibold))
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, RoomsButtonSize.small.padding)
            .frame(minHeight: RoomsButtonSize.small.height)
            .background(onCard ? Brand.surface : Brand.quiet, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel(title)
    }
}

/// The label as it is, also when the page it is on takes no press (`.roomsBehind`).
struct RoomsAsDrawnStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// At least 28 by 28 to press, drawn as before.
struct RoomsTargetShape: Shape {
    static let smallest: CGFloat = 28

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: min(0, (rect.width - Self.smallest) / 2), dy: min(0, (rect.height - Self.smallest) / 2)))
    }
}

extension View {
    /// On a button's label that is smaller than a target should be.
    func roomsTarget() -> some View { contentShape(RoomsTargetShape()) }
}

/// Words in green that act: "Put it in a room".
struct RoomsLinkButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(action: action) { Text(title).roomsTarget() }
            .buttonStyle(.plain)
            .font(.rooms(.small, .semibold))
            .foregroundStyle(Brand.liveText)
            .lineLimit(1)
            .fixedSize()
    }
}

/// A quiet fill under the pointer, for rows and title bar buttons.
struct RoomsHoverStyle: ButtonStyle {
    var corner: CGFloat = RoomsCorner.smallTile
    var fill = Brand.quiet

    func makeBody(configuration: Configuration) -> some View {
        Hover(configuration: configuration, corner: corner, fill: fill)
    }

    private struct Hover: View {
        let configuration: ButtonStyleConfiguration
        let corner: CGFloat
        let fill: Color
        @State private var inside = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            configuration.label
                .background(inside || configuration.isPressed ? fill : Color.clear, in: shape)
                .contentShape(shape)
                .onHover { inside = $0 }
        }
    }
}

/// The title bar's button: an icon, words, or both.
struct TitleButton: View {
    var title: String? = nil
    var icon: String? = nil
    let spoken: String
    var unavailable: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { RoomsIcon(icon, small: title != nil) }
                if let title { Text(title).font(.rooms(.small, .semibold)) }
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 34)
        }
        .buttonStyle(RoomsHoverStyle())
        .accessibilityLabel(spoken)
        .roomsTip(title == nil ? spoken : "")
        .unavailable(because: unavailable)
    }
}

/// The bar's small square button, such as Save a clip and Pause.
struct RoomsBarIconButton: View {
    let icon: String
    let label: String
    var isOn = false
    var unavailable: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoomsIcon(icon).frame(width: 44, height: 48)
                .background(isOn ? Brand.liveSoft : Color.clear,
                            in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
        }
        .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.control))
        .accessibilityLabel(label)
        .roomsTip(label, above: true)
        .unavailable(because: unavailable)
    }
}

/// The switch itself, 42 by 25. It draws only; put it in a button or use SwitchRow.
struct RoomsSwitchKnob: View {
    var isOn: Bool
    var body: some View {
        Capsule()
            .fill(isOn ? Brand.act : Brand.quietDeep)
            .frame(width: 42, height: 25)
            .overlay { if !isOn { Capsule().strokeBorder(Brand.controlLine, lineWidth: 1) } }
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(isOn ? Brand.onAct : Brand.paper).frame(width: 19, height: 19).padding(3)
            }
            .roomsAnimation(isOn)
            .accessibilityHidden(true)
    }
}

/// A title, an optional second line and a switch; the whole row is the press.
struct SwitchRow: View {
    let title: String
    var detail: String? = nil
    let isOn: Bool
    var unavailable: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: RoomsSpace.x4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.rooms(.body, .semibold))
                    if let detail { Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                RoomsSwitchKnob(isOn: isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "on" : "off")
        .accessibilityHint(detail ?? "")
        .accessibilityAddTraits(.isToggle)
        .unavailable(because: unavailable)
    }
}

/// One choice of a short list: a title over its meaning, on the quiet fill, outlined when chosen.
struct RoomsChoiceRow: View {
    let title: String
    let detail: String
    var isChosen = false
    var unavailable: String? = nil
    let action: () -> Void
    @Environment(\.roomsOnCard) private var onCard

    var body: some View {
        Button { if unavailable == nil { action() } } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.rooms(.body, .semibold)).foregroundStyle(unavailable == nil ? Brand.ink : Brand.muted)
                Text(unavailable ?? detail).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onCard ? Brand.surface : Brand.quiet,
                        in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous)
                .strokeBorder(isChosen ? Brand.act : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(unavailable ?? detail)")
        .accessibilityAddTraits(unavailable != nil ? .isStaticText : (isChosen ? [.isButton, .isSelected] : .isButton))
        // The reason is in the row, once: no popover and no tooltip.
        .allowsHitTesting(unavailable == nil)
    }
}

/// The quiet card in a panel: a bold line, a sentence, then whatever acts on it.
struct RoomsBox<Actions: View>: View {
    var title: String? = nil
    var text: String? = nil
    @ViewBuilder var actions: Actions
    @Environment(\.roomsOnCard) private var onCard

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title { Text(title).font(.rooms(.body, .semibold)) }
            if let text {
                Text(text).font(.rooms(.small)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
            }
            actions.padding(.top, 7)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(onCard ? Brand.surface : Brand.quiet,
                    in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        // On the white one, quiet buttons stay sand.
        .environment(\.roomsOnCard, !onCard)
    }
}

extension RoomsBox where Actions == EmptyView {
    init(title: String? = nil, text: String? = nil) {
        self.init(title: title, text: text) { EmptyView() }
    }
}

/// A one-line field, 44 high. `onSubmit` runs on Return.
struct RoomsField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    @Environment(\.roomsOnCard) private var onCard

    var body: some View {
        // The placeholder is drawn here so a render shows it; a plain field draws none off screen.
        ZStack(alignment: .leading) {
            if text.isEmpty { Text(placeholder).foregroundStyle(Brand.placeholder).accessibilityHidden(true) }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .onSubmit(onSubmit)
                .accessibilityLabel(placeholder)
        }
        .font(.rooms(.body))
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(onCard ? Brand.surface : Brand.quiet, in: Capsule())
    }
}

extension View {
    /// There once it can be used; its place is kept either way, so nothing jumps.
    @ViewBuilder func shown(_ there: Bool) -> some View {
        if there { self } else { self.hidden() }
    }
}

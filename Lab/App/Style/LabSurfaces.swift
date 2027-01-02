//
//  LabSurfaces.swift
//
//  Cards and panels, the clickable card, the floating bar, the dialog a sheet is drawn as, the toast, and small tags.
//

import SwiftUI

extension View {
    /// A sand card.
    func labCard(corner: CGFloat = LabRadius.card, fill: Color = LabColor.quiet) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    /// A white thing floating over a page or a picture, with the warm soft shadow.
    func labFloating(corner: CGFloat = 40) -> some View {
        background(LabColor.surface, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(color: LabColor.shadow.opacity(0.6), radius: 14, y: 7)
    }

    /// A popover's inside: the type and ink of the page, on white.
    func labPopover() -> some View {
        labBase().background(LabColor.surface)
    }

    /// Wrap a card's label in a `Button` and call this on the button.
    func labCardButton(chosen: Bool = false, corner: CGFloat = LabRadius.card, fill: Color = LabColor.quiet) -> some View {
        buttonStyle(LabCardStyle(chosen: chosen, corner: corner, fill: fill))
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A clickable card: lifts a point under the pointer (not with Reduce Motion) and rings deep green when chosen.
struct LabCardStyle: ButtonStyle {
    var chosen = false
    var corner: CGFloat = LabRadius.card
    var fill: Color = LabColor.quiet

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, chosen: chosen, corner: corner, fill: fill)
    }

    private struct Look: View {
        let configuration: ButtonStyle.Configuration
        let chosen: Bool
        let corner: CGFloat
        let fill: Color
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            let lifted = hovering && enabled && !configuration.isPressed
            configuration.label
                .background(hovering && enabled && !chosen ? LabColor.quietDeep.opacity(0.7) : fill, in: shape)
                .overlay { if chosen { shape.strokeBorder(LabColor.act, lineWidth: 2.5) } }
                .contentShape(shape)
                .offset(y: lifted && !reduceMotion ? -1 : 0)
                .shadow(color: LabColor.shadow.opacity(lifted && !reduceMotion ? 0.6 : 0), radius: 8, y: 4)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// The inside of every sheet: a white card with a heading, what it says, and its buttons at the foot.
struct LabDialog<Content: View, Buttons: View>: View {
    var title: String? = nil
    var message: String? = nil
    var width: CGFloat = 430
    /// A \u{2715} beside the heading, for the dialogs that have one on the website.
    var close: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title).labHeading(.sheet).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    if let close {
                        Spacer(minLength: 0)
                        Button(action: close) { Image(systemName: "xmark").labIcon(11, .semibold) }
                            .buttonStyle(.labPill(.quiet, .mini, round: true)).accessibilityLabel("Close")
                    }
                }
            }
            if let message {
                Text(message).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            content
            HStack(spacing: 10) { buttons }.padding(.top, 4)
        }
        .padding(28)
        .frame(width: width, alignment: .leading)
        .labPopover()
    }
}

/// A short word after something was done, floating at the foot.
struct LabToastCapsule<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.lab(.small, .semibold))
            .foregroundStyle(LabColor.onAct)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(LabColor.night, in: Capsule())
            .shadow(color: LabColor.shadow, radius: 14, y: 6)
    }
}

/// A small tag: a word in a rounded box.
struct LabTagChip: View {
    let text: String
    var fill: Color = LabColor.surface
    var ink: Color = LabColor.ink

    var body: some View {
        Text(text)
            .font(.lab(.caption, .medium))
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(fill, in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
    }
}

/// "Are you sure": the words, Cancel (Escape) and the one action.
struct LabAskDialog: View {
    let title: String
    var message: String? = nil
    let confirm: String
    var destructive = false
    var width: CGFloat = 430
    let cancel: () -> Void
    let action: () -> Void

    var body: some View {
        LabDialog(title: title, message: message, width: width) {
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(confirm, action: action).buttonStyle(.labPill(destructive ? .stop : .main))
        }
    }
}

/// Words to read and one OK (Return or Escape).
struct LabMessageDialog: View {
    let title: String
    let message: String
    let done: () -> Void

    var body: some View {
        LabDialog(title: title, message: message) {
        } buttons: {
            Spacer()
            Button("OK", action: done).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
                .background { Button("", action: done).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        }
    }
}

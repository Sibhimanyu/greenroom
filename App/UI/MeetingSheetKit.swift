//
//  MeetingSheetKit.swift
//  Greenroom
//
//  The pieces the two edit sheets share so they read as one design (spec
//  docs/specs/meeting-edit-sheets.md): a titled section holding settings-style
//  rows on a `.quinary` card at the `md` radius, a toggle row, a segmented row
//  at full width, a copy button that says "Copied" for a moment, a scroll area
//  that is only as tall as its content up to a cap, and the footer buttons
//  (Cancel is a plain secondary button, the action is the brand-filled
//  primary).
//
import AppKit
import SwiftUI

/// A group of rows under a small heading, on one rounded card.
struct SheetSection<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quinary))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5))
            if let footer {
                Text(footer)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// The line between two rows of a card.
struct SheetDivider: View {
    var body: some View { Divider().padding(.leading, 12) }
}

/// A row with a label (and an optional caption) on the left and a control on the right.
struct SheetRow<Trailing: View>: View {
    let label: String
    var caption: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(minHeight: 38)
    }
}

/// A switch with its words.
struct SheetToggleRow: View {
    let label: String
    var caption: String?
    @Binding var isOn: Bool
    var enabled = true

    var body: some View {
        SheetRow(label: label, caption: caption) {
            Toggle(label, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }
}

/// A full-width segmented control with a note under it, padded as a row.
struct SheetSegmentedRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let name: (Value) -> String
    var note: String?
    var noteIsWarning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GreenroomSegmented(title, selection: $selection, options: options) { Text(name($0)) }
                .fullWidth()
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(noteIsWarning ? AnyShapeStyle(Brand.netText) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// A small bordered button that copies and then says "Copied" for 1.5 seconds.
struct CopyButton: View {
    let title: String
    /// Show only the glyph (the title is the tooltip and the VoiceOver label).
    var iconOnly = false
    let action: () -> Void
    @State private var copied: Bool

    init(_ title: String, iconOnly: Bool = false, copied: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.iconOnly = iconOnly
        self.action = action
        _copied = State(initialValue: copied)
    }

    var body: some View {
        Button {
            action()
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                copied = false
            }
        } label: {
            if iconOnly {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            } else {
                Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .foregroundStyle(.primary)
        .help(copied ? "Copied" : title)
        .accessibilityLabel(title)
    }
}

/// Scrolls, but is exactly as tall as its content up to `maxHeight`. A bare ScrollView has no
/// height of its own, so in a sheet it collapsed to a sliver with everything behind a scroll
/// (owner, 2026-11-29). The content is measured and the scroll area takes that height.
struct FittingScroll<Content: View>: View {
    var maxHeight: CGFloat = 520
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content()
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: FittingScrollHeight.self, value: proxy.size.height)
                })
        }
        .onPreferenceChange(FittingScrollHeight.self) { contentHeight = $0 }
        .frame(height: contentHeight > 0 ? min(contentHeight, maxHeight) : maxHeight)
    }

    /// The tallest a sheet's scroll area may be on this screen: the visible height less the
    /// sheet's header, footer and the window's title bar, never under 320.
    static func screenCap(reserved: CGFloat = 240) -> CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 800
        return max(320, visible - reserved)
    }
}

private struct FittingScrollHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Cancel and the action. Cancel is a plain bordered button in primary text
/// (never the accent); the action is the brand-filled prominent button and is
/// dimmed by the system while disabled.
struct SheetFooterButtons: View {
    let primaryTitle: String
    let saving: Bool
    let canSave: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if saving { ProgressView().controlSize(.small) }
            Button("Cancel", action: onCancel)
                .buttonStyle(.bordered)
                .tint(nil)
                .foregroundStyle(.primary)
                .keyboardShortcut(.cancelAction)
                .disabled(saving)
            Button(primaryTitle, action: onSave)
                .buttonStyle(.borderedProminent)
                .tint(Brand.buttonFill)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
        .controlSize(.large)
    }
}

/// Keeps a sheet centred top-to-bottom on the screen: the window it hangs from moves so the sheet
/// is in the middle, follows the sheet as it grows (the scroll area measures its content after
/// loading), and goes back where it was when the sheet closes. Before this a tall sheet ran down
/// past the Dock (owner, 2026-11-29). Spec: meeting-edit-sheets R1.5.
struct CentresSheetOnScreen: NSViewRepresentable {
    func makeNSView(context: Context) -> SheetCentringView { SheetCentringView() }
    func updateNSView(_ nsView: SheetCentringView, context: Context) {}
    static func dismantleNSView(_ nsView: SheetCentringView, coordinator: ()) { nsView.restore() }
}

final class SheetCentringView: NSView {
    private weak var parent: NSWindow?
    private var originalFrame: NSRect?
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let sheet = window else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
                                                          object: sheet, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.centre() }
        }
        DispatchQueue.main.async { [weak self] in self?.centre() }
    }

    func centre() {
        guard let sheet = window, let parent = sheet.sheetParent,
              let visible = (parent.screen ?? NSScreen.main)?.visibleFrame else { return }
        if originalFrame == nil { self.parent = parent; originalFrame = parent.frame }
        let target = WindowFrameRules.parentFrameCentringSheet(parent: parent.frame, sheet: sheet.frame,
                                                                visible: visible)
        if abs(target.minY - parent.frame.minY) >= 1 { parent.setFrame(target, display: true, animate: false) }
    }

    func restore() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let parent, let originalFrame else { return }
        parent.setFrame(originalFrame, display: true, animate: true)
        self.originalFrame = nil
    }
}

extension View {
    /// Centres this sheet on the screen by moving the window it hangs from (R1.5).
    func centresSheetOnScreen() -> some View {
        background(CentresSheetOnScreen().frame(width: 0, height: 0))
    }
}

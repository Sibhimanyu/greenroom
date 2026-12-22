//
//  LabUXComponents.swift
//
//  Small views the redesigned host shares (docs/specs/lab-ux.md): the status dot and chip of a device, the mono field with a
//  Copy button, the container for rows, the numbered steps. System fonts; mono only for machine facts; brand colour only
//  through `Brand`; amber text uses `Brand.netText`-equivalent (`Color.labAmberText`) under 14 pt (DESIGN.md).
//
import AppKit
import SwiftUI

extension Color {
    /// Amber for a problem, drawn as a glyph or a stroke: `--net` #B9770E.
    static let labAmber = Color(nsColor: NSColor(srgbRed: 0xB9 / 255, green: 0x77 / 255, blue: 0x0E / 255, alpha: 1))
    /// Amber for text under 14 pt: `--net-text` #96600A on light, `--net` on dark (the same rule as Greenroom's `Brand.netText`).
    static let labAmberText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0xF0 / 255, green: 0xB2 / 255, blue: 0x4A / 255, alpha: 1)
            : NSColor(srgbRed: 0x96 / 255, green: 0x60 / 255, blue: 0x0A / 255, alpha: 1)
    })
}

/// The dot before a status word: filled green (connected), filled grey (ready), hollow (not connected), amber (a problem).
struct LabStatusDot: View {
    enum Kind { case connected, ready, hollow, problem, waiting }
    let kind: Kind
    var size: CGFloat = 8

    var body: some View {
        Group {
            switch kind {
            case .connected: Circle().fill(Brand.green)
            case .ready: Circle().fill(Color.secondary.opacity(0.75))
            case .hollow: Circle().strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1.25)
            case .problem: Circle().fill(Color.labAmber)
            case .waiting: Circle().fill(Color.secondary.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension LabStatusDot.Kind {
    init(_ dot: LabDeviceViewRules.Chip.Dot) {
        switch dot { case .connected: self = .connected; case .ready: self = .ready; case .hollow: self = .hollow }
    }
}

/// "● Connected", "○ Not connected · last seen 2 h ago".
struct LabChipView: View {
    let chip: LabDeviceViewRules.Chip
    var body: some View {
        HStack(spacing: 5) {
            LabStatusDot(kind: LabStatusDot.Kind(chip.dot), size: 7)
            Text(chip.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            if let detail = chip.detail {
                Text("\u{00B7} \(detail)").font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chip.title + (chip.detail.map { ", " + $0 } ?? ""))
    }
}

/// Greenroom's list container (DevicesCameraContent): `secondary 6%` fill, hairline, 10pt radius.
struct LabListBox<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0, content: content)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

/// A command (or any machine fact) in mono on a quiet field, with a Copy button that says "Copied" for two seconds.
struct LabMonoField: View {
    let text: String
    var copyHelp = "Copy"
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                // One line, always: a command that wraps mid-URL reads as two commands. It shrinks to fit; hover shows it whole.
                .lineLimit(1).minimumScaleFactor(0.6).truncationMode(.middle)
                .help(text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { copied = true }
                Task { try? await Task.sleep(nanoseconds: 2_000_000_000); withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { copied = false } }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").font(.system(size: 12))
            }
            .controlSize(.small)
            .help(copyHelp)
            .accessibilityHint("Copies \(text) to the clipboard")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
    }
}

/// The small word that goes with everything gaze (R44): in the control, over the picture. Neutral, not amber (amber means "leaves this Mac").
struct ExperimentalTag: View {
    var body: some View {
        Text("Experimental")
            .font(.system(size: 9, weight: .bold)).textCase(.uppercase).tracking(0.4)
            .foregroundStyle(.primary)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.10)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
            .accessibilityLabel("Experimental")
    }
}

/// The one-line, glass bar that floats over a page for something a person may want to undo ("Moved to the Trash. Undo").
struct LabFloatingBar: View {
    let text: String
    var symbol: String = "trash"
    var actionTitle: String?
    var action: () -> Void = {}
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).font(.system(size: 13)).lineLimit(1)
            if let actionTitle {
                Button(actionTitle, action: action).buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Brand.link)
            }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .greenroomGlass(in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

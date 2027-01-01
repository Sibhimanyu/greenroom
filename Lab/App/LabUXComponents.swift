//
//  LabUXComponents.swift
//
//  Small views the redesigned host shares (docs/specs/lab-ux.md): the status dot and chip of a device, the mono field with a
//  Copy button, the container for rows, the numbered steps. Type and colour from the kit (Style/); mono only for machine
//  facts.
//
import AppKit
import SwiftUI

/// The dot before a status word: filled green (connected), filled grey (ready), hollow (not connected), amber (a problem).
struct LabStatusDot: View {
    enum Kind { case connected, ready, hollow, problem, waiting }
    let kind: Kind
    var size: CGFloat = 8

    var body: some View {
        Group {
            switch kind {
            case .connected: Circle().fill(LabColor.live)
            case .ready: Circle().fill(LabColor.muted.opacity(0.75))
            case .hollow: Circle().strokeBorder(LabColor.muted, lineWidth: 1.25)
            case .problem: Circle().fill(LabColor.amber)
            case .waiting: Circle().fill(LabColor.muted.opacity(0.5))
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
            Text(chip.title).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
            if let detail = chip.detail {
                Text("\u{00B7} \(detail)").font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chip.title + (chip.detail.map { ", " + $0 } ?? ""))
    }
}

/// A list of rows on one sand card.
struct LabListBox<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0, content: content).labCard(corner: LabRadius.field)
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
                .font(.system(size: 13, design: .monospaced))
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
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.labPill(.white, .mini))
            .help(copyHelp)
            .accessibilityHint("Copies \(text) to the clipboard")
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .labCard(corner: LabRadius.note)
    }
}

/// The small word that goes with everything gaze (R44), in the control and over the picture, and "Beta" with Newbie (R53). Neutral, not amber (amber means "leaves this Mac").
struct ExperimentalTag: View {
    var word = "Experimental"

    var body: some View {
        Text(word)
            .font(.lab(.tiny, .semibold))
            .foregroundStyle(LabColor.ink2)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule(style: .circular).fill(LabColor.surface))   // continuous grows ears on a short capsule
            .overlay(Capsule(style: .circular).strokeBorder(LabColor.controlLine, lineWidth: 1))
            .accessibilityLabel(word)
    }
}

/// The one-line, floating bar that floats over a page for something a person may want to undo ("Moved to the Trash. Undo").
struct LabFloatingBar: View {
    let text: String
    var symbol: String = "trash"
    var actionTitle: String?
    var action: () -> Void = {}
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(LabColor.muted)
            Text(text).lineLimit(1)
            if let actionTitle {
                Button(actionTitle, action: action).buttonStyle(.labPill(.quiet, .mini))
            }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").labIcon(11, .semibold) }
                    .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Dismiss")
            }
        }
        .labPill(trailing: LabPill.inset)
        .accessibilityElement(children: .contain)
    }
}

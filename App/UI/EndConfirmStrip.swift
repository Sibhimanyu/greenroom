//
//  EndConfirmStrip.swift
//  Greenroom
//
//  The one view for every end / stop / quit / close question (owner 2026-12-15: "all confirmation end sequences have the
//  draining countdown"; docs/specs/stage-mode.md S14.8, studio-recording R101a). The question, an optional third answer
//  (Shrink to bar), Keep, and the red confirm button whose fill drains over the wait. Meeting bar, Meeting toolbar,
//  Record's bar, the Stage console's bottom bar and the floating ExitAskCard all draw it; nothing else draws an ask
//  (EndAskRulesTests scans for that).
//
import SwiftUI

/// The red fill that drains over the confirm wait, so the bar never silently
/// goes back to End. Starts from what is left, not from full, on a redraw.
struct EndCountdownFill: View {
    var startedAt: Date?
    var timeout: TimeInterval
    var cornerRadius: CGFloat = 10
    @State private var drained = false

    var body: some View {
        GeometryReader { geo in
            let left = max(0, timeout - Date().timeIntervalSince(startedAt ?? Date()))
            let full = left / max(timeout, 0.1)
            Rectangle().fill(Color.red)
                .frame(width: geo.size.width * (drained ? 0 : full))
                .onAppear { withAnimation(.linear(duration: left)) { drained = true } }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// The whole row while an end is armed: the question (wraps, never cut at the start), then the answers.
struct EndConfirmStrip: View {
    var title: String
    var keep: String
    var confirm: String
    var detail: String
    var startedAt: Date?
    var timeout: TimeInterval
    /// An optional third answer before Keep (the close-window ask's "Shrink to bar").
    var alternative: String?
    var alternativeHelp: String = ""
    var height: CGFloat = 28
    var leadingPad: CGFloat = 12
    var trailingPad: CGFloat = MeetingBarLayout.trailingPad
    var onKeep: () -> Void
    var onConfirm: () -> Void
    var onAlternative: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, leadingPad)
                .layoutPriority(1)
                .help(detail)
            Spacer(minLength: 8)
            EndConfirmButtons(keep: keep, confirm: confirm, detail: detail,
                              startedAt: startedAt, timeout: timeout, height: height,
                              alternative: alternative, alternativeHelp: alternativeHelp,
                              onKeep: onKeep, onConfirm: onConfirm, onAlternative: onAlternative)
        }
        .padding(.trailing, trailingPad)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// The armed End on every surface: the cancel button and the red confirm button with the draining fill. The one visual definition.
struct EndConfirmButtons: View {
    var keep: String
    var confirm: String
    var detail: String
    var startedAt: Date?
    var timeout: TimeInterval
    var height: CGFloat = 28
    var alternative: String?
    var alternativeHelp: String = ""
    var onKeep: () -> Void
    var onConfirm: () -> Void
    var onAlternative: () -> Void = {}

    var body: some View {
        HStack(spacing: MeetingToolbarLayout.endArmedGap) {
            if let alternative {
                Button(action: onAlternative) { quiet(alternative, weight: .medium) }
                    .buttonStyle(.plain)
                    .help(alternativeHelp)
            }
            Button(action: onKeep) { quiet(keep, weight: .medium) }
                .buttonStyle(.plain)
                .help("\(keep). Esc does the same.")
            Button(action: onConfirm) {
                Text(confirm)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: height)
                    .background {
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.45))
                            EndCountdownFill(startedAt: startedAt, timeout: timeout)
                        }
                    }
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5) }
                    .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .help(detail)
            .accessibilityLabel("Confirm: \(confirm)")
        }
        .fixedSize()
    }

    private func quiet(_ text: String, weight: Font.Weight) -> some View {
        Text(text)
            .font(.system(size: 12, weight: weight))
            .lineLimit(1)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .frame(height: height)
            .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

//
//  LabAppUpdateCard.swift
//
//  The update, as a small card in Lab's window (LW13): what is new, Update and restart, Later. No macOS dialog.
//
import SwiftUI

struct LabAppUpdateCard: View {
    let content: LabAppUpdateCardContent
    var primary: () -> Void = {}
    var secondary: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(content.title).font(.lab(.body, .semibold)).foregroundStyle(LabColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let text = content.text {
                Text(text).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !content.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(content.notes.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.lab(.small)).foregroundStyle(LabColor.ink2).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let progress = content.progress {
                bar(progress)
            }
            if content.primary != nil || content.secondary != nil {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if let title = content.secondary { Button(title, action: secondary).buttonStyle(.labPill(.quiet, .small)) }
                    if let title = content.primary { Button(title, action: primary).buttonStyle(.labPill(.main, .small)) }
                }
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .labFloating(corner: LabRadius.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Update")
    }

    /// A quarter bar stands for a length not known: nothing in Lab spins for ever.
    private func bar(_ part: Double?) -> some View {
        GeometryReader { space in
            Capsule().fill(LabColor.quiet)
                .overlay(alignment: .leading) {
                    Capsule().fill(LabColor.act).frame(width: space.size.width * min(max(part ?? 0.25, 0), 1))
                }
        }
        .frame(height: 6)
        .accessibilityLabel(part.map { "\(Int($0 * 100)) percent" } ?? "Working")
    }
}

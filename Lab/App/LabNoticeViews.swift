//
//  LabNoticeViews.swift
//
//  The one-line notice over a picture, and the close button every notice carries (`LabNoticeRules`).
//
import SwiftUI

struct LabNoticeClose: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) { Image(systemName: "xmark").labIcon(11, .semibold).frame(width: 22, height: 22).contentShape(Circle()) }
            .buttonStyle(.plain).foregroundStyle(LabColor.muted)
            .help("Close").accessibilityLabel("Close notice")
    }
}

struct LabNoticePill: View {
    let text: String
    let close: () -> Void
    var hover: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 8) {
            Text(text).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(text)
            LabNoticeClose(close: close)
        }
        .labPill()
        .onHover(perform: hover)
        .onDisappear { hover(false) }
        .accessibilityElement(children: .contain)
    }
}

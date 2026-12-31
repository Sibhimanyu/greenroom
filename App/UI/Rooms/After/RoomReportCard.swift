//
//  RoomReportCard.swift
//  Greenroom Rooms
//
//  An old feedback report, to read. Nothing here marks, analyses or exports.
//

import SwiftUI

/// Over the whole window, the page dimmed behind it. Escape closes.
struct RoomReportCard: View {
    let report: RoomReport
    let actions: RoomActions
    /// A render draws all of it, with no scrolling.
    var scrolls = true

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsAsks()
        .background {
            Button("", action: actions.after.closeReport).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Report").roomsHeading(.page).accessibilityAddTraits(.isHeader)
                Text(report.name).font(.rooms(.body)).foregroundStyle(Brand.muted).lineLimit(1)
            }
            .padding(.horizontal, RoomsSpace.x8)
            .padding(.top, RoomsSpace.x8)
            .padding(.bottom, RoomsSpace.x3)
            // As tall as the report, and no taller: a long one scrolls.
            if scrolls { RoomsFitsHeight(yields: true, atLeast: 104) { ScrollView { lines } } } else { lines }
            QuietButton("Close", action: actions.after.closeReport)
                .padding(.horizontal, RoomsSpace.x8)
                .padding(.top, RoomsSpace.x4)
                .padding(.bottom, RoomsSpace.x8)
        }
        .frame(width: 600, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .padding(.vertical, RoomsSpace.x6)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            // The first title is the name already said above.
            ForEach(report.lines.filter { !($0.id == 0 && $0.kind == .title) }) { line in row(line) }
        }
        .textSelection(.enabled)
        .padding(.horizontal, RoomsSpace.x8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ line: RoomReport.Line) -> some View {
        switch line.kind {
        case .title, .heading:
            words(line.words, .heading, Brand.ink, .semibold)
                .padding(.top, RoomsSpace.x3)
                .accessibilityAddTraits(.isHeader)
        case .text: words(line.words, .body, Brand.ink2)
        case .note: words(line.words, .small, Brand.muted)
        case .point:
            HStack(alignment: .firstTextBaseline, spacing: RoomsSpace.x2) {
                Text("\u{2022}").font(.rooms(.body)).foregroundStyle(Brand.muted).accessibilityHidden(true)
                words(line.words, .body, Brand.ink2)
            }
        case .pair:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: RoomsSpace.x4) {
                    words(line.words, .body, Brand.ink)
                    Spacer(minLength: 0)
                    Text(line.value).font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
                if !line.detail.isEmpty { words(line.detail, .small, Brand.muted) }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func words(_ text: String, _ size: RoomsTextSize, _ color: Color, _ weight: Font.Weight = .regular) -> some View {
        Text(text).font(.rooms(size, weight)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

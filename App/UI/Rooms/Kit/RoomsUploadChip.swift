//
//  RoomsUploadChip.swift
//  Greenroom Rooms
//
//  In the title bar of Rooms and Recordings, beside you: a recording on its way to your cloud. A press says more.
//

import SwiftUI

/// What the title bar is given: the upload, if there is one, and what can be done about it.
struct RoomsUpload {
    var shown: RoomUpload? = nil
    var tryAgain: (String) -> Void = { _ in }
    var dismiss: (String) -> Void = { _ in }
}

private struct RoomsUploadKey: EnvironmentKey { static let defaultValue = RoomsUpload() }

extension EnvironmentValues {
    var roomsUpload: RoomsUpload {
        get { self[RoomsUploadKey.self] }
        set { self[RoomsUploadKey.self] = newValue }
    }
}

struct RoomsUploadChip: View {
    let actions: RoomActions
    @Environment(\.roomsUpload) private var upload
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Group {
            if let shown = upload.shown {
                RoomsMenuButton(name: "Upload", header: RoomUploadRules.header(shown), rows: { rows(shown) }) {
                    chip(shown)
                }
                .accessibilityLabel(RoomUploadRules.words(shown.stage) + ", " + shown.name)
                .transition(.opacity)
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.2), value: upload.shown == nil)
    }

    private func rows(_ shown: RoomUpload) -> [RoomsMenuRow] {
        var rows: [RoomsMenuRow] = []
        if case .stopped = shown.stage {
            rows.append(RoomsMenuRow(title: "Try again", icon: "arrow.clockwise") { upload.tryAgain(shown.id) })
        }
        rows.append(RoomsMenuRow(title: "Show recordings", icon: "film", action: actions.showRecordings))
        if case .stopped = shown.stage {
            rows.append(RoomsMenuRow(title: "Dismiss", icon: RoomsSymbol.close) { upload.dismiss(shown.id) })
        }
        return rows
    }

    private func chip(_ shown: RoomUpload) -> some View {
        HStack(spacing: 8) {
            mark(shown.stage).frame(width: 16, height: 16).accessibilityHidden(true)
            // As wide as its longest percent, so nothing beside it moves as it counts.
            ZStack(alignment: .leading) {
                if case .going = shown.stage { Text(RoomUploadRules.words(.going(percent: 88))).hidden() }
                Text(RoomUploadRules.words(shown.stage))
            }
            .font(.rooms(.small, .semibold)).monospacedDigit().lineLimit(1).fixedSize()
        }
        .foregroundStyle(Brand.ink)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Brand.quiet, in: Capsule())
        .contentShape(Capsule())
    }

    @ViewBuilder private func mark(_ stage: RoomUpload.Stage) -> some View {
        switch stage {
        case .starting: ring(0.06)
        case .going(let percent): ring(max(0.06, Double(percent) / 100))
        case .waiting: Image(systemName: "clock").font(.system(size: 13, weight: .semibold))
        case .done: Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Brand.act)
        case .stopped: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Brand.red)
        }
    }

    private func ring(_ part: Double) -> some View {
        ZStack {
            Circle().stroke(Brand.line, lineWidth: 2.5)
            Circle().trim(from: 0, to: part).stroke(Brand.act, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(still ? nil : .linear(duration: 0.4), value: part)
        }
        .padding(1.5)
    }
}

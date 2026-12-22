//
//  LabMachineNotices.swift
//
//  The machine window's notices strip (`LabMachineNoticeRules`) and the items of the Picture menu on the picture's pill:
//  Fit / Actual pixels, Quality, and Display when the tester has more than one screen.
//
import SwiftUI

/// One glass line per notice, at the top of the picture.
struct LabNoticeStrip: View {
    let notices: [LabMachineNotice]
    /// nil: the tester can be released now.
    let stopControlWhy: String?
    let stopControl: () -> Void
    /// nil: this Mac has the address to wake it with.
    let wakeWhy: String?
    let wake: () -> Void

    var body: some View {
        ForEach(notices) { notice in
            HStack(spacing: 8) {
                Image(systemName: notice.symbol).font(.system(size: 12))
                    .foregroundStyle(notice.tone == .amber ? Color.labAmber : Color.secondary)
                    .accessibilityHidden(true)
                Text(notice.text).font(.system(size: 12.5)).lineLimit(1)
                    .foregroundStyle(notice.tone == .amber ? Color.labAmberText : Color.primary)
                    .help(notice.text)
                ForEach(notice.actions, id: \.self) { action in
                    switch action {
                    case .wake: Button("Wake", action: wake).controlSize(.small).unavailable(because: wakeWhy)
                    case .stopControl: Button("Stop control", action: stopControl).controlSize(.small).unavailable(because: stopControlWhy)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .greenroomGlass(in: Capsule(), interactive: !notice.actions.isEmpty)
            .accessibilityElement(children: .contain)
        }
    }
}

struct LabPictureMenuItems: View {
    @Binding var actualPixels: Bool
    @Binding var quality: LabStreamQuality
    /// Why a new Quality waits for the next session, nil when it applies now.
    let qualityNote: String?
    let displays: [LabDisplayInfo]
    @Binding var display: UInt32?

    var body: some View {
        Picker("Picture", selection: $actualPixels) {
            Text("Fit").tag(false)
            Text("Actual pixels").tag(true)
        }
        .pickerStyle(.inline)
        Picker("Quality", selection: $quality) {
            ForEach(LabStreamQuality.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        if let qualityNote { Text(qualityNote) }
        if LabDisplayRules.showsPicker(displays) {
            Picker("Display", selection: Binding(get: { LabDisplayRules.selected(display, in: displays) }, set: { display = $0 })) {
                ForEach(displays) { Text($0.menuTitle).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
        }
    }
}

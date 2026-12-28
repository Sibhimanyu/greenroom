//
//  LabMachineNotices.swift
//
//  The machine window's notices strip (`LabMachineNoticeRules`) and the items of the Picture menu on the picture's pill:
//  Fit / Actual pixels, Quality, and Display when the tester has more than one screen.
//
import SwiftUI

/// One floating line per notice, at the top of the picture.
struct LabNoticeStrip: View {
    private static func machine(_ notice: LabMachineNotice) -> String {
        if case let .noInput(m, _, _, _) = notice { return m }
        return ""
    }

    let notices: [LabMachineNotice]
    /// nil: the tester can be released now.
    let stopControlWhy: String?
    let stopControl: () -> Void
    /// nil: this Mac has the address to wake it with.
    let wakeWhy: String?
    let wake: () -> Void
    var askInput: () -> Void = {}

    var body: some View {
        ForEach(notices) { notice in
            HStack(spacing: 8) {
                Image(systemName: notice.symbol).labIcon(13)
                    .foregroundStyle(notice.tone == .amber ? LabColor.amber : LabColor.muted)
                    .accessibilityHidden(true)
                Text(notice.text).lineLimit(1).font(.lab(.small, .semibold))
                    .foregroundStyle(notice.tone == .amber ? LabColor.amber : LabColor.ink)
                    .help(notice.text)
                ForEach(notice.actions, id: \.self) { action in
                    switch action {
                    // Never faded: without an address, pressing it says why.
                    case .wake: Button("Wake", action: wake).buttonStyle(.labPill(.quiet, .mini)).help(wakeWhy ?? "Send a wake signal")
                    // Only while there is control to stop.
                    case .stopControl: if stopControlWhy == nil { Button("Stop control", action: stopControl).buttonStyle(.labPill(.quiet, .mini)) }
                    case .askInput: Button("Ask on \(Self.machine(notice))", action: askInput).buttonStyle(.labPill(.quiet, .mini)).help("Show the permission prompt on their Mac")
                    }
                }
            }
            .padding(.leading, 16).padding(.trailing, notice.actions.isEmpty ? 16 : 6)
            .frame(minHeight: 40)
            .labFloating()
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

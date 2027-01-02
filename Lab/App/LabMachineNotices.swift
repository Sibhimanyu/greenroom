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
    var ask: (SetupPermission) -> Void = { _ in }
    var close: ((LabMachineNotice) -> Void)? = nil

    var body: some View {
        ForEach(notices) { notice in
            HStack(spacing: 8) {
                Image(systemName: notice.symbol).labIcon(13)
                    .foregroundStyle(notice.tone == .amber ? LabColor.amber : LabColor.muted)
                    .accessibilityHidden(true)
                Text(notice.text).lineLimit(2).font(.lab(.small, .semibold))
                    .foregroundStyle(notice.tone == .amber ? LabColor.amber : LabColor.ink)
                    .help(notice.text)
                ForEach(notice.actions, id: \.self) { action in
                    switch action {
                    // Never faded: without an address, pressing it says why.
                    case .wake: Button("Wake", action: wake).buttonStyle(.labPill(.quiet, .mini)).help(wakeWhy ?? "Send a wake signal")
                    // Only while there is control to stop.
                    case .stopControl: if stopControlWhy == nil { Button("Stop control", action: stopControl).buttonStyle(.labPill(.quiet, .mini)) }
                    case .askInput: Button("Ask on \(Self.machine(notice))", action: askInput).buttonStyle(.labPill(.quiet, .mini)).help("Show the permission prompt on their Mac")
                    case .askPermission:
                        if case let .needsPermission(machine, missing, _, _) = notice { askButton(machine, missing) }
                    }
                }
                if let close { LabNoticeClose { close(notice) } }
            }
            .padding(.leading, 16).padding(.trailing, 8)
            .frame(minHeight: 40)
            .labFloating()
            .accessibilityElement(children: .contain)
        }
    }

    /// One missing is one press; several are named in a menu, one prompt at a time on the tester's screen.
    @ViewBuilder private func askButton(_ machine: String, _ missing: [SetupPermission]) -> some View {
        if missing.count == 1 {
            LabAskButton(machine: machine, permission: missing[0], why: nil) { ask(missing[0]) }
        } else {
            LabMenuButton(name: LabAskRules.title(machine: machine), rows: { missing.map { p in LabMenuRow(p.name) { ask(p) } } }) {
                Text("\(LabAskRules.title(machine: machine)) \u{25BE}")
            }
            .buttonStyle(.labPill(.quiet, .mini)).fixedSize()
            .help("Shows a prompt on \(machine)")
        }
    }
}

/// The picture menu's rows: how it is shown, the quality and, with several, the display.
enum LabPictureMenu {
    /// `qualityNote`: why a new Quality waits for the next session, nil when it applies now.
    static func rows(actualPixels: Binding<Bool>, quality: Binding<LabStreamQuality>, qualityNote: String?,
                     displays: [LabDisplayInfo], display: Binding<UInt32?>) -> [LabMenuRow] {
        let fit = [false, true].map { actual in
            LabMenuRow.choice(actual ? "Actual pixels" : "Fit", chosen: actualPixels.wrappedValue == actual) { actualPixels.wrappedValue = actual }
        }
        var qualities = LabStreamQuality.allCases.map { q in
            LabMenuRow.choice(q.title, id: "quality-\(q.title)", chosen: quality.wrappedValue == q) { quality.wrappedValue = q }
        }
        if let qualityNote { qualities.append(.note(qualityNote, id: "quality-note")) }
        let screens = !LabDisplayRules.showsPicker(displays) ? [] : displays.map { d in
            LabMenuRow.choice(d.menuTitle, id: "display-\(d.id)", chosen: LabDisplayRules.selected(display.wrappedValue, in: displays) == d.id) {
                display.wrappedValue = d.id
            }
        }
        return LabMenuRules.groups([(heading: "Picture", rows: fit), (heading: "Quality", rows: qualities),
                                    (heading: "Display", rows: screens)])
    }
}

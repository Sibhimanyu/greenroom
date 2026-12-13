//
//  HomeMorePanel.swift
//
//  The More tile's popover: a grid of tiles that jump straight to each
//  Settings tab (the tabs and icons are SettingsView's, listed in
//  MorePanelRules.tabs), a Help row (the setup guide), and a footer that opens
//  Settings. Shell: HomeTilePanels.swift.
//
import SwiftUI

struct HomeMorePanel: View {
    /// Open Settings on this tab (SettingsView's tag).
    let openTab: (String) -> Void
    let setupGuide: () -> Void
    let allSettings: () -> Void

    @State private var index = 0
    @State private var keyed = false

    private let tabs = MorePanelRules.tabs
    /// Five across: (302 - 4 gaps) / 5 = 57pt a cell, so "Workspaces" (the longest label) just fits at 10pt.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 5)
    /// One height for every cell, beta or not: the BETA tag sits on the icon's corner, not under the label.
    static let cellHeight: CGFloat = 66

    var body: some View {
        HomeTilePanel(
            title: "More",
            summary: "Every other setting, one click away.",
            value: "Settings",
            art: DockHintVisual.more,
            spacing: 8,
            moreTitle: "All settings\u{2026}", onMore: allSettings
        ) {
            HomeTileSection(title: "Settings") {
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(Array(tabs.enumerated()), id: \.element.id) { offset, tab in
                        Button { openTab(tab.id) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: tab.symbol)
                                    .font(.system(size: 18))
                                    .frame(width: 30, height: 24)
                                    .overlay(alignment: .topTrailing) {
                                        if tab.beta { MoreBetaTag().offset(x: 10, y: -5) }
                                    }
                                Text(tab.title)
                                    .font(.system(size: 10))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.9)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.cellHeight)
                        }
                        .greenroomTile(role: .browse, radius: 10)
                        .overlay { HomeTileKeyRing(show: keyed && index == offset, radius: 10) }
                        .help(tab.beta ? "\(tab.title) settings (beta)" : "\(tab.title) settings")
                        .accessibilityLabel(tab.beta ? "\(tab.title), beta" : tab.title)
                    }
                }
                .homeTileKeys(axis: .horizontal, count: tabs.count, index: $index, keyed: $keyed,
                              selected: nil, autofocus: true, pick: { openTab(tabs[$0].id) })
            }

            // One compact row, no heading of its own.
            HomeTileListRow(symbol: "questionmark.circle", title: "Setup guide", selected: false,
                            action: setupGuide)
        }
    }
}

/// A small BETA capsule for an icon's corner (Cues). Amber text token, as `CuesBetaBadge`; it adds no height.
private struct MoreBetaTag: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(Brand.netText)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(Capsule().strokeBorder(Brand.net, lineWidth: 0.75))
            .accessibilityHidden(true)
    }
}

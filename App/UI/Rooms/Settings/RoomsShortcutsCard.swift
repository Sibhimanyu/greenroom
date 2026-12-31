//
//  RoomsShortcutsCard.swift
//  Greenroom Rooms
//
//  Settings > Keyboard shortcuts: each action with the key that works while Rooms is in front and the one that
//  works from any app. It draws `RoomsShortcutPage` and calls the page's actions.
//

import SwiftUI

struct RoomsShortcutsCard: View {
    static let width: CGFloat = 560
    private static let rowHeight: CGFloat = 30
    private static let frontWidth: CGFloat = 76

    let page: RoomsShortcutPage
    let actions: RoomsSettingsActions
    let close: () -> Void

    @State private var asking: Bool
    @AccessibilityFocusState private var spoken: Bool
    @State private var listHeight: CGFloat = 480

    init(page: RoomsShortcutPage, actions: RoomsSettingsActions, asking: Bool = false, close: @escaping () -> Void) {
        self.page = page
        self.actions = actions
        self.close = close
        _asking = State(initialValue: asking)
    }

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
                .onTapGesture { actions.stopShortcut() }
            card
                .compositingGroup()
                .shadow(color: Brand.shadow, radius: 24, y: 14)
                .padding(RoomsSpace.x4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsAsks()
        .roomsBehind(asking)
        .overlay {
            if asking {
                RoomsDialog(RoomsShortcutPage.putBack) { press in
                    asking = false
                    if press == 0 { actions.resetShortcuts() }
                }
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text("Keyboard shortcuts").roomsHeading(.page)
                .accessibilityAddTraits(.isHeader).accessibilityFocused($spoken)
            VStack(alignment: .leading, spacing: RoomsSpace.x1) {
                SwitchRow(title: "Shortcuts over other apps", detail: page.line, isOn: page.isAnywhere,
                          action: { actions.stopShortcut(); actions.setAnywhere(!page.isAnywhere) })
                if let wispr = page.wisprLine {
                    Text(wispr).font(.rooms(.small)).foregroundStyle(Brand.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: RoomsSpace.x1) {
                columns
                list
            }
            HStack(spacing: RoomsSpace.x2) {
                QuietButton("Put the usual keys back") { actions.stopShortcut(); asking = true }
                Spacer(minLength: 0)
                MainButton("Close", action: close)
            }
        }
        .padding(RoomsSpace.x6)
        .frame(width: Self.width, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .foregroundStyle(Brand.ink)
        .background {
            Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { actions.stopShortcut() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { DispatchQueue.main.async { spoken = true } }
    }

    private var columns: some View {
        HStack(spacing: RoomsSpace.x3) {
            Spacer(minLength: 0)
            Text("In front").frame(width: Self.frontWidth, alignment: .leading)
            Text("Anywhere").frame(width: RoomsShortcutField.width)
        }
        .font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
        .padding(.horizontal, 20)
        .accessibilityHidden(true)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(page.groups.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Rectangle().fill(Brand.line).frame(height: 1).padding(.vertical, 3).padding(.horizontal, 14)
                                .accessibilityHidden(true)
                        }
                        ForEach(group) { row($0).id($0.id) }
                    }
                }
                .padding(6)
                .background(GeometryReader { space in
                    Color.clear.onChange(of: space.size.height, initial: true) { _, new in listHeight = new }
                })
            }
            .scrollBounceBehavior(.basedOnSize)
            // As tall as its rows, and shorter in a small window, where it scrolls.
            .frame(maxHeight: listHeight)
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            .onChange(of: page.refused, initial: true) { _, _ in
                if let id = page.recording { DispatchQueue.main.async { scroll.scrollTo(id) } }
            }
        }
    }

    private func row(_ row: RoomsShortcutRow) -> some View {
        let listening = page.recording == row.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RoomsSpace.x3) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title).font(.rooms(.body, .medium)).lineLimit(1)
                        .accessibilityLabel(row.front.isEmpty ? row.title : "\(row.title), \(row.frontSpoken)")
                    if let off = row.off {
                        Text(off).font(.rooms(.small)).foregroundStyle(Brand.red).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text(row.front).font(.rooms(.body, .semibold)).foregroundStyle(Brand.muted)
                    .frame(width: Self.frontWidth, alignment: .leading)
                    .accessibilityHidden(true)
                RoomsShortcutField(keys: row.anywhere, listening: listening, spoken: row.fieldSpoken,
                                   press: { actions.recordShortcut(row.id) }, pressed: actions.shortcutPressed)
            }
            .frame(minHeight: Self.rowHeight)
            if listening, let why = page.refused {
                Text(why).font(.rooms(.small, .semibold)).foregroundStyle(Brand.red)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                    .onAppear { AccessibilityNotification.Announcement(why).post() }
            }
        }
        .padding(.horizontal, 14)
    }
}

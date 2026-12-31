//
//  BarMenus.swift
//  Greenroom Rooms
//
//  The menus of Mic, Camera, Share and Record. A press on the control does its one thing; its menu opens from
//  the small arrow that shows under the pointer, by right click, or from VoiceOver's actions. Never a popover.
//

import AppKit
import SwiftUI

/// A control with its arrow and its menu, which opens above it.
struct RoomBarMenuSlot<Content: View>: View {
    let control: RoomBarControl
    let entries: [RoomBarMenuEntry]
    @Binding var open: RoomBarControl?
    /// The page to open on, used once.
    var page: Binding<String?> = .constant(nil)
    let content: Content
    /// With none, no place is kept for it: an empty one reads as uneven spacing (Record and Share, 27 Dec).
    var showsArrow = true
    var level: (String) -> Double? = { _ in nil }
    var metering: (Bool) -> Void = { _ in }
    var tipsBelow = false
    /// On the bar over other apps: the arrow is drawn against its button, in a press area wide enough.
    var slim = false

    private var isOpen: Bool { open == control }
    private var menu: RoomBarMenu {
        switch control {
        case .mic: return .mic
        case .camera: return .camera
        case .share: return .share
        default: return .record
        }
    }
    @State private var owner = UUID()
    @ObservedObject private var menus = RoomsMenus.shared
    /// Level bars on the card: the microphones are listened to while there is one.
    @State private var bars = RoomBarMeters()
    @State private var frame = CGRect.zero
    @State private var place = RoomsWindowBox()

    var body: some View {
        HStack(spacing: 0) {
            content
            if showsArrow { arrow.transition(.opacity) }
        }
            .animation(.easeOut(duration: 0.18), value: showsArrow)
            .overlay(RoomsRightClick { point, window in
                show(from: CGRect(origin: point, size: .zero), in: window)
            }.accessibilityHidden(true))
            .accessibilityActions { ForEach(RoomsMenuRow.spoken(rows), id: \.id) { Button($0.title, action: $0.action) } }
            .onChange(of: menus.open?.owner == owner ? entries.map(\.mark) : []) { _, _ in menus.refresh(owner: owner, rows: rows) }
            .background(GeometryReader { space in
                Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, new in frame = new }
            })
            .background(RoomsWindowReader(box: place))
            .onChange(of: isOpen, initial: true) { _, now in
                guard now else { return }
                // After a turn, so the control has its place.
                DispatchQueue.main.async { show(from: frame, in: place.window) }
            }
    }

    private func show(from frame: CGRect, in window: NSWindow?) {
        menus.show(name: RoomBarMenus.name(menu), rows: rows, from: frame, in: window, owner: owner) { open = nil }
        if control == .share, let asked = page.wrappedValue {
            menus.page = asked
            page.wrappedValue = nil
        }
    }

    private var rows: [RoomsMenuRow] {
        roomsBarRows(entries, level: level) { [bars, metering] in bars.add($0, metering) }
    }

    private var arrow: some View {
        Button { open = isOpen ? nil : control } label: {
            Image(systemName: "chevron.up").font(.rooms(.small, .semibold)).imageScale(.small)
                .foregroundStyle(Brand.muted)
                .padding(.leading, slim ? 2 : 0)
                .frame(width: slim ? RoomSlimBar.arrow : RoomPillRules.arrow, height: slim ? RoomSlimBar.button : 48,
                       alignment: slim ? .leading : .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .roomsTip(RoomBarMenus.name(menu), above: !tipsBelow)
        .accessibilityLabel(RoomBarMenus.name(menu) + (isOpen ? ", open" : ", closed"))
    }
}

/// The entries as the menu draws them. `bars` hears of a level bar coming (1) and going (-1).
@MainActor func roomsBarRows(_ entries: [RoomBarMenuEntry], level: @escaping (String) -> Double?,
                             bars: @escaping (Int) -> Void) -> [RoomsMenuRow] {
    entries.map { entry in
        var out = RoomsMenuRow(id: entry.id, title: entry.title, isChosen: entry.isChosen, startsGroup: entry.startsGroup,
                               answer: entry.answer, stays: entry.stays, mark: entry.mark, action: entry.action)
        if let key = entry.key {
            out.accessory = AnyView(Text(key).font(.rooms(.small)).foregroundStyle(Brand.muted))
        }
        out.unavailable = entry.unavailable
        out.heading = entry.heading
        if let tiles = entry.tiles {
            out.accessory = AnyView(RoomsLayoutDrawing(tiles: tiles).frame(width: 48, height: 27).accessibilityHidden(true))
        }
        if let mic = entry.levelOf {
            out.accessory = AnyView(MicLevelBar(level: { level(mic) }, appeared: { bars(1) }, left: { bars(-1) }))
        }
        out.segments = entry.segments?.map { segment in
            RoomsSegments.Item(title: segment.title, isChosen: segment.isChosen,
                               drawing: segment.call.map { AnyView(RoomsCallDrawing(call: $0)) }
                                   ?? segment.tiles.map { AnyView(RoomsLayoutDrawing(tiles: $0).frame(width: 48, height: 27)) },
                               action: segment.action)
        }
        if let choices = entry.choices {
            out.lazy = entry.id == "background"
            out.choices = RoomsMenuRow.Choices { roomsBarRows(choices(), level: level, bars: bars) }
        }
        return out
    }
}

/// How many level bars are up, so that one giving way to another does not stop the listening.
private final class RoomBarMeters {
    private var count = 0
    func add(_ change: Int, _ metering: (Bool) -> Void) {
        count = max(count + change, 0)
        metering(count > 0)
    }
}

/// Esc for something that floats, whether or not it has the keyboard.
struct RoomEscape: View {
    let action: () -> Void
    var body: some View {
        Button("Close", action: action)
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}

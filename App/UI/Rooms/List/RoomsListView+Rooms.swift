//
//  RoomsListView+Rooms.swift
//  Greenroom Rooms
//
//  Every room as a photo card, newest first: the heading with its search, the card and its menu.
//

import SwiftUI

extension RoomsListView {
    // MARK: The big picture's room

    static func habit(_ list: RoomsList) -> RoomHabitRules.Due? {
        RoomHabitRules.due([list.next.room] + list.cards.map(\.room).filter { $0.id != list.next.room.id },
                           now: Date(), calendar: .current, locale: .current)
    }

    func lookForHabit() { habit = Self.habit(list) }

    /// The room whose usual time it is, else the last used.
    var heroRoom: SavedRoom {
        everyRoom.first { $0.id == habit?.room }?.room ?? list.next.room
    }

    /// What changes when a habit might: which rooms there are and when each was last opened.
    var opens: [String] {
        everyRoom.map { "\($0.id) \($0.room.lastUsed?.timeIntervalSinceReferenceDate ?? 0) \($0.room.openedAt.count)" }
    }

    // MARK: The rooms

    var heading: some View {
        HStack(spacing: RoomsSpace.x4) {
            Text("All rooms").roomsHeading(.large).accessibilityAddTraits(.isHeader)
            Spacer()
            if showsAll && list.isMany {
                RoomsField(placeholder: "Search rooms", text: $query)
                    .focused($typing)
                    .frame(width: 240)
                    .frame(height: 24)
            }
            if everyRoom.count > Self.columns {
                Button {
                    showsAll.toggle()
                    selected = nil
                    if !showsAll {
                        query = ""
                    }
                } label: {
                    Text(showsAll ? "Show fewer" : "See all \(everyRoom.count)").roomsTarget()
                }
                .buttonStyle(.plain)
                .font(.rooms(.body, .semibold))
                .foregroundStyle(Brand.liveText)
            }
        }
    }

    /// Every room, the last used among them: your own first, then newest first.
    var everyRoom: [RoomsCard] {
        var all = list.cards
        if !all.contains(where: { $0.id == list.next.room.id }) {
            let line = list.next.room.lastUsed.map { Self.used($0) } ?? list.next.room.unusedLine
            all.insert(RoomsCard(room: list.next.room, line: line), at: 0)
        }
        return all.enumerated().sorted { a, b in
            if a.element.room.isPersonal != b.element.room.isPersonal { return a.element.room.isPersonal }
            let x = a.element.room.lastUsed ?? .distantPast, y = b.element.room.lastUsed ?? .distantPast
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }

    var found: [RoomsCard] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard showsAll, !text.isEmpty else { return everyRoom }
        return everyRoom.filter { $0.room.name.localizedCaseInsensitiveContains(text) }
    }

    func cardView(_ card: RoomsCard, width: CGFloat, picture height: CGFloat) -> some View {
        let room = card.room
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.roomSmall, style: .continuous)
        let lit = hovered == room.id || selected == room.id
        let art = RoomsArt(room: room), own = list.covers[room.id]
        return VStack(alignment: .leading, spacing: 0) {
            Button { open(room.id, art: art, own: own, from: room.id.uuidString) } label: {
                RoomsArtFill(art: art, own: own)
                    .scaleEffect(lit && !reduceMotion ? 1.07 : 1)
                    .frame(width: width, height: height)
                    .clipShape(shape)
                    .contentShape(shape)
                    .background(mark(room.id.uuidString))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(room.name), \(card.line)")
            .accessibilityAddTraits(selected == room.id ? .isSelected : [])
            .overlay(alignment: .bottomTrailing) {
                // Seen on hover only; the photo under it takes the press.
                Text("Open").font(.rooms(.small, .semibold))
                    .padding(.horizontal, 15).frame(height: 36)
                    .background(Brand.surface, in: Capsule())
                    .padding(12)
                    .opacity(lit ? 1 : 0)
                    .offset(y: lit || reduceMotion ? 0 : 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topTrailing) {
                RoomsMenuButton(name: "More for \(room.name)", rows: { menu(room) }) {
                    RoomsIcon(RoomsSymbol.more)
                        .frame(width: 36, height: 36)
                        .background(Brand.surface, in: Circle())
                        .contentShape(Circle())
                }
                .padding(10)
                .opacity(lit ? 1 : 0)
                .accessibilityLabel("More for \(room.name)")
            }
            .overlay {
                if selected == room.id {
                    RoundedRectangle(cornerRadius: RoomsCorner.roomSmall + 4, style: .continuous)
                        .strokeBorder(Brand.act, lineWidth: 2)
                        .padding(-5)
                }
            }
            Group {
                if isNaming(room) {
                    NewRoomStart(name: room.name, size: .heading) { name in
                        renaming = nil
                        named = room.id
                        actions.renameRoom(room.id, name)
                    }
                    .id(room.id)
                } else {
                    Text(room.name).font(.rooms(.heading, weight: 640)).lineLimit(1)
                        .onTapGesture { open(room.id, art: art, own: own, from: room.id.uuidString) }
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 13)
            .padding(.horizontal, 6)
            Text(card.line).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                .padding(.top, 2)
                .padding(.horizontal, 6)
        }
        .frame(width: width, alignment: .leading)
        .onHover { inside in
            if inside { hovered = room.id } else if hovered == room.id { hovered = nil }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.6), value: lit)
        .roomsContextMenu(name: "More for \(room.name)") { menu(room) }
    }

    func menu(_ room: SavedRoom) -> [RoomsMenuRow] {
        // No "Open": pressing the card does that. Commands only, so all of them show, past eight rows too.
        var rows: [RoomsMenuRow] = []
        if !list.hides.contains(.invite) {
            rows.append(RoomsMenuRow(title: "Add people", icon: "person.badge.plus") { actions.inviteToRoom(room.id) })
        }
        if room.linkGiven != nil || room.ownLink != nil || list.canMakeLinks {
            rows.append(RoomsMenuRow(title: room.linkGiven == nil && room.ownLink == nil ? "Make a room link" : "Copy room link",
                                     icon: RoomsSymbol.link, startsGroup: true) { actions.copyGuestLink(room.id) })
        }
        // With the personal meeting link on there is no link of the room's to make anew.
        if room.guestLink != nil && room.personalLink == nil && list.canMakeLinks {
            rows.append(RoomsMenuRow(title: "Make a new link", icon: "arrow.clockwise") {
                actions.makeNewGuestLink(room.id)
            })
        }
        rows.append(RoomsMenuRow(title: "Rename", icon: "pencil") {
            named = nil
            renaming = room.id
        })
        rows.append(RoomsMenuRow(title: RoomArtRules.change, icon: "photo") { actions.setup.changePicture(room.id) })
        if !list.hides.contains(.schedule) {
            rows.append(RoomsMenuRow(title: "Schedule", icon: "calendar") { actions.scheduleRoom(room.id) })
        }
        if list.asked.contains(room.id) {
            rows.append(RoomsMenuRow(title: RoomPastRules.title, icon: "questionmark.bubble") { actions.openPastQuestions(room.id) })
        }
        rows.append(RoomsMenuRow(title: "Duplicate", icon: "plus.square.on.square") { actions.duplicateRoom(room.id) })
        rows.append(RoomsMenuRow(title: RoomShareSheet.press, icon: "square.and.arrow.up") { actions.shareRoom(room.id) })
        rows.append(RoomsMenuRow(title: "Room settings", icon: "slider.horizontal.3") {
            actions.setup.openFor(room.id)
        })
        // Your own room is never deleted: in that place, it starts over.
        rows.append(room.isPersonal
            ? RoomsMenuRow(title: RoomPersonal.startOver, icon: "arrow.counterclockwise", startsGroup: true) {
                actions.startOverRoom(room.id)
            }
            : RoomsMenuRow(title: "Delete", icon: "trash", startsGroup: true, destructive: true) {
                actions.deleteRoom(room.id)
            })
        return rows
    }
}

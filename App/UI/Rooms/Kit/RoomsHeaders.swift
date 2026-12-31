//
//  RoomsHeaders.swift
//  Greenroom Rooms
//
//  The title bar of both kinds of page, the two-part switch in its middle, and a panel's tab header. Each
//  page puts its own bar at its top, so it is a whole window by itself.
//

import SwiftUI

/// The title bar's frame, always 68: the window's own buttons, a left part, the middle and a right part.
struct RoomsTitleBar<Leading: View, Center: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing
    @Environment(\.roomsWindowDots) private var dots

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(dots ? Brand.quietDeep : Color.clear).frame(width: 12, height: 12)
                    }
                }
                .padding(.trailing, 4)
                .accessibilityHidden(true)
                leading
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            center
            HStack(spacing: 4) { trailing }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, 22)
        .padding(.trailing, 24)
        .frame(height: RoomsLayout.titleBar)
    }
}

/// The bar of Rooms and Recordings: the logo, the two pages and you.
struct RoomsHomeBar: View {
    let page: RoomsPage
    let actions: RoomActions

    var body: some View {
        RoomsTitleBar {
            HStack(spacing: 8) {
                RoomsMark(height: 21)
                Text("Greenroom").font(.rooms(.heading, weight: 640)).tracking(-0.3).accessibilityHidden(true)
            }
            .padding(.leading, 12)
        } center: {
            RoomsSegments(items: [
                .init(title: "Rooms", isChosen: page == .rooms, action: actions.showRooms),
                .init(title: "Recordings", isChosen: page == .recordings, action: actions.showRecordings),
            ])
        } trailing: {
            RoomsUploadChip(actions: actions).padding(.trailing, 8)
            RoomsAvatarMenu(actions: actions)
        }
    }
}

/// You, in a circle: who is signed in, Settings, and signing in or out.
struct RoomsAvatarMenu: View {
    let actions: RoomActions
    @Environment(\.roomsPerson) private var person
    @Environment(\.roomsEmail) private var email
    @Environment(\.roomsRoomIsOpen) private var roomIsOpen

    var body: some View {
        RoomsMenuButton(name: "Settings and account", header: [person, email].compactMap { $0 }, rows: {
            Self.rows(actions, signedIn: email != nil, roomIsOpen: roomIsOpen)
        }) {
            RoomsAvatar(name: person)
        }
        .accessibilityLabel("Settings and account")
    }

    static func rows(_ actions: RoomActions, signedIn: Bool, roomIsOpen: Bool) -> [RoomsMenuRow] {
        var rows = [RoomsMenuRow(title: "Settings", icon: "gearshape", action: actions.showSettings)]
        if !signedIn {
            rows.append(RoomsMenuRow(title: "Sign in", icon: RoomsSymbol.person, action: actions.signIn))
            return rows
        }
        rows.append(RoomsMenuRow(title: "Open the web app", icon: "globe", action: actions.openWebApp))
        if RoomSignOut.blocked(roomIsOpen: roomIsOpen) == nil {
            rows.append(RoomsMenuRow(title: "Sign out", icon: "rectangle.portrait.and.arrow.right", action: actions.signOut))
        }
        return rows
    }
}

/// A person in a circle of 36: their photo, else initials, or the figure when no name is known.
struct RoomsAvatar: View {
    var name: String?
    var fill = Brand.line
    var photo: NSImage? = nil
    var size: CGFloat = 36
    var face: RoomFace? = nil

    var body: some View {
        ZStack {
            Circle().fill(fill)
            if let initials, !initials.isEmpty {
                RoomsInitials(letters: initials, font: .rooms(.small, .bold), size: size)
            } else {
                Image(systemName: RoomsSymbol.person).font(.system(size: 15))
            }
            if let photo {
                RoomsFilledPicture(Image(nsImage: photo)).frame(width: size, height: size).clipShape(Circle())
            }
            RoomsFacePicture(face: face, size: size)
        }
        .foregroundStyle(Brand.ink)
        .frame(width: size, height: size)
        .accessibilityLabel(name ?? "You")
    }

    private var initials: String? { name.map(FaceTile.initials) }
}

/// Back, with the name of where you are: the room's own bar.
struct RoomsBackButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                RoomsIcon(RoomsSymbol.back)
                Text(title).font(.rooms(.heading, .semibold)).lineLimit(1).truncationMode(.tail)
            }
            .padding(.leading, 10)
            .padding(.trailing, 15)
            .frame(height: 40)
        }
        .buttonStyle(RoomsHoverStyle(corner: 20))
        .accessibilityLabel("Back to rooms from \(title)")
    }
}

/// A small count of who is waiting, beside a word.
struct RoomsCount: View {
    let count: Int
    var body: some View {
        Text("\(count)").font(.rooms(.small, .semibold))
            .foregroundStyle(Brand.onAct)
            .padding(.horizontal, 6)
            .frame(minWidth: 18, minHeight: 18)
            .background(Brand.act, in: Capsule())
            .accessibilityHidden(true)
    }
}

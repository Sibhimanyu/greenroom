//
//  PeopleWindowView.swift
//  Greenroom Rooms
//
//  The people on your second display: whoever is waiting, then everyone's tile. Plain values in.
//

import SwiftUI

/// Whoever is waiting, then everyone.
struct PeoplePiece: View {
    let content: RoomPeopleWindowContent
    /// In the middle of its place, not at the top.
    var centred = false
    /// On my second display: tiles from 4 by 3 to 16 by 9 that fill their place (`SecondDisplayLayout.tiles`).
    var fills = false
    var pictures = RoomLivePictures()
    let actions: RoomActions
    var appeared: (String) -> Void = { _ in }
    var left: (String) -> Void = { _ in }

    var body: some View {
        VStack(spacing: RoomPeopleWindowRules.gap) {
            door
            if content.people.isEmpty {
                nobody
            } else if fills {
                filled
            } else {
                grid
            }
        }
    }

    /// Nobody here yet: the empty chair over the words, where there is room for both; a small place has the words.
    private var nobody: some View {
        GeometryReader { space in
            VStack(spacing: RoomsSpace.x4) {
                if space.size.width >= 300, space.size.height >= 240 {
                    let width = min(space.size.width, 460, (space.size.height - 60) * RoomsArt.aspect)
                    RoomsArtFill(art: .emptyChair)
                        .frame(width: width, height: width / RoomsArt.aspect)
                        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
                }
                Text(RoomChatRules.noOneWords).font(.rooms(.body)).roomsQuietWords()
            }
            .frame(width: space.size.width, height: space.size.height)
        }
    }

    private var filled: some View {
        GeometryReader { space in
            let laid = SecondDisplayLayout.tiles(content.people.count, in: space.size, gap: RoomPeopleWindowRules.gap)
            let tiles = ZStack(alignment: .topLeading) {
                ForEach(Array(zip(content.people, laid.places)), id: \.0.id) { person, place in
                    LivePeopleTile(pictures: pictures, tile: PeopleTile(person: person, height: place.height, corner: 16,
                                                                       mirrored: person.isYou, short: true))
                        .modifier(RoomPersonPress(person: content.roster[person.id], actions: actions))
                        .frame(width: place.width, height: place.height)
                        .offset(x: place.minX, y: place.minY)
                        .onAppear { appeared(person.id) }
                        .onDisappear { left(person.id) }
                }
            }
            .frame(width: space.size.width, height: laid.height, alignment: .topLeading)
            if laid.height > space.size.height + 0.5 { ScrollView(.vertical) { tiles } } else { tiles }
        }
    }

    private var grid: some View {
        GeometryReader { space in
            let grid = RoomPeopleWindowRules.grid(content.people.count, in: space.size)
            let tiles = LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.width), spacing: RoomPeopleWindowRules.gap),
                                                 count: grid.columns), spacing: RoomPeopleWindowRules.gap) {
                ForEach(content.people) { person in
                    LivePeopleTile(pictures: pictures, tile: PeopleTile(person: person, height: grid.width * 9 / 16, corner: 16,
                                                                       mirrored: person.isYou, short: true))
                        .modifier(RoomPersonPress(person: content.roster[person.id], actions: actions))
                        .frame(width: grid.width, height: grid.width * 9 / 16)
                        .onAppear { appeared(person.id) }
                        .onDisappear { left(person.id) }
                }
            }
            if grid.scrolls {
                ScrollView(.vertical) { tiles.frame(maxWidth: .infinity) }
            } else {
                tiles.frame(width: space.size.width, height: space.size.height, alignment: centred ? .center : .top)
            }
        }
    }

    @ViewBuilder private var door: some View {
        if let several = content.doors {
            DoorList(knocks: several, letIn: actions.letIn, notNow: actions.notNow, letAll: actions.letAllIn,
                     fromNowOn: content.comesStraightIn ? nil : { actions.chooseAutoAdmit(true) }, maxHeight: 132)
                .padding(RoomsSpace.x3)
                .background(Brand.honey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .roomsOnCard()
        } else if let knock = content.door, let helper = knock.helper {
            HelperAskRow(knock: knock, helper: helper, actions: actions, showsEmail: false)
                .padding(RoomsSpace.x3)
                .background(Brand.honey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .roomsOnCard()
        } else if let knock = content.door {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RoomsSpace.x3) {
                    waits(knock)
                    Spacer(minLength: RoomsSpace.x2)
                    answers(knock)
                }
                VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                    waits(knock)
                    answers(knock)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
            .background(Brand.honey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .roomsOnCard()
        }
    }

    private func waits(_ knock: RoomKnock) -> some View {
        Text(knock.problem ?? "\(knock.name) is waiting").font(.rooms(.body, .semibold)).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func answers(_ knock: RoomKnock) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            if knock.lettingIn {
                RoomLettingInPill(name: knock.name)
            } else if let sign = knock.turningAway {
                RoomBusyPill(sign)
            } else {
                MainButton("Let in", size: .small, spoken: "Let \(knock.name) in") { actions.letIn(knock.id) }
                if !content.doorWaits {
                    QuietButton("Not now", size: .small, spoken: "Not now, \(knock.name)") { actions.notNow(knock.id) }
                }
            }
        }
        .fixedSize()
    }
}

/// Somebody shown on a private display or in a window, as something to work with: a press anywhere on them opens
/// their card, a right press their rows, and (`button`) the More button shows that there are any. Nobody (you, or
/// a picture everyone sees) takes no press.
struct RoomPersonPress: ViewModifier {
    let person: RoomPerson?
    let actions: RoomActions
    var button = true

    func body(content: Content) -> some View {
        if let person, !person.isYou {
            content
                .contentShape(Rectangle())
                .onTapGesture { actions.openPerson(person.id) }
                .accessibilityAction { actions.openPerson(person.id) }
                .accessibilityAddTraits(.isButton)
                .roomsContextMenu(name: "More for \(person.name)") { person.menuRows(actions) }
                .overlay(alignment: .topLeading) {
                    // The tile says it too, once it has waited long enough.
                    if let sign = person.waits.first, sign.spinner {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(sign.words).font(.rooms(.small, .semibold))
                        }
                        .foregroundStyle(Brand.paper)
                        .padding(.horizontal, RoomsSpace.x2)
                        .frame(minHeight: 30)
                        .background(Brand.tagScrim, in: Capsule())
                        .environment(\.colorScheme, .dark)
                        .padding(RoomsSpace.x1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(sign.spoken)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if button {
                        RoomsMenuButton(name: "More for \(person.name)", rows: { person.menuRows(actions) }) {
                            RoomsIcon(RoomsSymbol.more).foregroundStyle(Brand.paper).frame(width: 30, height: 30)
                                .background(Brand.tagScrim, in: Circle()).contentShape(Circle())
                        }
                        .accessibilityLabel("More for \(person.name)")
                        .padding(RoomsSpace.x1)
                    }
                }
        } else {
            content
        }
    }
}

//
//  RoomsListView.swift
//  Greenroom Rooms
//
//  The opening screen: the photo with the greeting and the way back into your last room, the honey card that
//  starts a new one, and every room as a photo card, newest first. At app start the photo fills the window,
//  greets you and settles into its card; coming back from a room the page only rises.
//

import AppKit
import SwiftUI

/// The whole Rooms page, its title bar included (`RoomsHomeBar` of the Kit).
struct RoomsListView: View {
    let list: RoomsList
    let actions: RoomActions

    /// How the page is arriving.
    private enum Arrival { case intro, rise, settled }

    @State private var arrival: Arrival
    @State private var start = Date()
    @State private var skipMonitor: Any?
    @State private var newName = ""
    @State var showsAll = false
    @State var query = ""
    @State var hovered: UUID?
    @State private var overDeleted = false
    /// Where the arrows are; nil until one is pressed.
    @State var selected: UUID?
    /// A room somebody was sent here for (`greenroom-rooms://room`).
    @Environment(\.roomsMarked) private var marked
    /// A room whose name is being typed, and the one already named.
    @State var renaming: UUID?
    @State var named: UUID?
    /// The room whose usual time it is, worked out as the page appears (`lookForHabit`).
    @State var habit: RoomHabitRules.Due?
    @State private var frames = Frames()
    @FocusState var typing: Bool
    @Environment(\.roomsPerson) private var person
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.openRoomBuilder) private var openRoomBuilder

    /// Where the things that lead into a room are, for the photo to grow from. Not state: nothing redraws.
    private final class Frames { var all: [String: CGRect] = [:] }

    static let columns = 4
    private static let columnGap: CGFloat = 22

    init(list: RoomsList, actions: RoomActions) {
        self.list = list
        self.actions = actions
        let opening = RoomsOpening.shared
        _habit = State(initialValue: Self.habit(list))
        _arrival = State(initialValue: opening.animates && !opening.introPlayed ? .intro
                         : (opening.animates && opening.wentIn ? .rise : .settled))
    }

    var body: some View {
        TimelineView(.animation(paused: arrival == .settled)) { context in
            whole(at: arrival == .settled ? 100 : max(context.date.timeIntervalSince(start), 0))
        }
        .overlay(alignment: .bottom) { toast }
        // A new message takes the old one's place.
        .onChange(of: list) { old, new in RoomListToast.replaced(old, new).forEach(close) }
        .background(keys)
        .onAppear(perform: arrive)
        .onDisappear(perform: stopWatching)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            lookForHabit()
        }
        // A room has closed, or one has gone.
        .onChange(of: opens) { lookForHabit() }
        .onChange(of: marked, initial: true) { _, room in
            guard let room else { return }
            (selected, showsAll, query) = (room, true, "")
        }
    }

    /// Deleted rooms can come back for 30 days: one quiet line at the end of the page.
    var recentlyDeleted: some View {
        RoomsMenuButton(name: "Recently deleted", rows: deletedRows) {
            Text("Recently deleted").font(.rooms(.body)).underline(overDeleted)
                .foregroundStyle(overDeleted ? Brand.ink : Brand.muted)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .onHover { overDeleted = $0 }
        .accessibilityLabel("Recently deleted rooms")
    }

    /// A row for each room, its two choices in the same card; "Delete all for good" held at the foot.
    func deletedRows() -> [RoomsMenuRow] {
        var rows = list.deleted.map { room in
            var row = RoomsMenuRow(id: room.id.uuidString, title: room.name)
            row.answer = room.line
            if let still = RoomsArt(rawValue: room.photo)?.still(own: room.cover) {
                row.accessory = AnyView(RoomsFilledPicture(Image(nsImage: still))
                    .frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true))
                row.accessoryWidth = 20
            }
            row.choices = .init { [
                RoomsMenuRow(id: "back", title: "Bring back", icon: "arrow.uturn.backward") { actions.restoreRoom(room.id) },
                RoomsMenuRow(id: "gone", title: "Delete for good\u{2026}", icon: "trash", destructive: true) {
                    actions.deleteForGood(room.id)
                },
            ] }
            return row
        }
        var all = RoomsMenuRow(id: "all", title: "Delete all for good\u{2026}", icon: "trash", startsGroup: true,
                               destructive: true) { actions.deleteAllForGood() }
        all.pinned = true
        rows.append(all)
        return rows
    }

    // MARK: Arriving

    private func arrive() {
        let opening = RoomsOpening.shared
        opening.finish()
        opening.introPlayed = true
        opening.wentIn = false
        lookForHabit()
        query = list.search
        showsAll = !list.search.isEmpty
        // The new room's field is not typed into until it is pressed: Return and the arrows are the rooms'.
        DispatchQueue.main.async {
            if list.renaming == nil { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        guard arrival != .settled else { return }
        start = Date()
        let length = arrival == .intro ? 2.8 : 0.9
        if arrival == .intro {
            // Any click or key skips it at once, and does nothing else.
            skipMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
                if event.modifierFlags.contains(.command) { return event }
                settle()
                return nil
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { settle() }
    }

    private func settle() {
        arrival = .settled
        stopWatching()
    }

    private func stopWatching() {
        if let skipMonitor { NSEvent.removeMonitor(skipMonitor) }
        skipMonitor = nil
    }

    private static func out(_ x: Double) -> Double { 1 - pow(1 - min(max(x, 0), 1), 4) }
    private static func inOut(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return x < 0.5 ? 8 * pow(x, 4) : 1 - pow(-2 * x + 2, 4) / 2
    }

    /// How far in the `n`th thing of the page is at `t` seconds.
    private func late(_ n: Int, at t: Double) -> Double {
        switch arrival {
        case .intro: return Self.out((t - 1.85 - Double(min(n, 5)) * 0.05) / 0.65)
        case .rise: return Self.out((t - Double(min(n, 5)) * 0.05) / 0.6)
        case .settled: return 1
        }
    }

    private func rising<V: View>(_ view: V, _ n: Int, at t: Double) -> some View {
        let p = late(n, at: t)
        return view.opacity(p).offset(y: reduceMotion ? 0 : 34 * (1 - p))
    }

    // MARK: The page

    private struct Sizes {
        var window: CGSize
        var width: CGFloat
        var hero: CGSize
        var fresh: CGFloat
        var card: CGFloat

        /// The page has lost height to the strip under it (the screen question) in a small window: it draws
        /// itself shorter, so the rooms' names stay in sight.
        var tight: Bool
        /// The room cards' pictures.
        var picture: CGFloat

        init(window: CGSize) {
            tight = window.height < 560
            self.window = window
            width = min(max(window.width - 2 * RoomsLayout.pageEdge, 0), 1376)
            let heroWidth = ((width - 28) * 624 / 1088).rounded(.down)
            hero = CGSize(width: heroWidth, height: tight ? 236 : min(max(window.height - 350, 250), 334))
            fresh = width - 28 - heroWidth
            card = max((width - columnGap * CGFloat(columns - 1)) / CGFloat(columns), 0).rounded(.down)
            // What is left under the bar, the top cards, the heading and the names.
            let natural = (card * 160 / 262).rounded()
            picture = tight ? max(min(natural, window.height - 68 - 10 - 236 - 20 - 28 - 14 - 68), 64) : natural
        }
    }

    private func whole(at t: Double) -> some View {
        GeometryReader { space in
            let sizes = Sizes(window: space.size)
            let flying = arrival == .intro && !reduceMotion
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    RoomsHomeBar(page: .rooms, actions: actions)
                        .opacity(arrival == .intro ? Self.out((t - 2.2) / 0.5) : 1)
                    ScrollView {
                        page(sizes, at: t, heroHidden: flying)
                            .frame(width: sizes.width, alignment: .leading)
                            .padding(.top, 10)
                            .padding(.bottom, RoomsSpace.x6)
                            .frame(maxWidth: .infinity)
                    }
                }
                if flying {
                    // The photo fills the window, then settles into its card.
                    let k = CGFloat(Self.inOut((t - 1.65) / 1.05))
                    let end = CGRect(x: (space.size.width - sizes.width) / 2, y: RoomsLayout.titleBar + 10,
                                     width: sizes.hero.width, height: sizes.hero.height)
                    let size = CGSize(width: space.size.width + (end.width - space.size.width) * k,
                                      height: space.size.height + (end.height - space.size.height) * k)
                    hero(at: t, grow: 1 + (96.0 / 52 - 1) * (1 - k), short: sizes.hero.height < 300 && k > 0.99)
                        .frame(width: size.width, height: size.height)
                        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel * k, style: .continuous))
                        .offset(x: end.minX * k, y: end.minY * k)
                }
            }
        }
        .roomsGround()
    }

    private func page(_ sizes: Sizes, at t: Double, heroHidden: Bool) -> some View {
        let rooms = found
        let shown = showsAll ? rooms : Array(rooms.prefix(Self.columns))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 28) {
                hero(at: t, grow: 1, short: sizes.hero.height < 300)
                    .frame(width: sizes.hero.width, height: sizes.hero.height)
                    .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
                    .opacity(heroHidden ? 0 : 1)
                    .background(mark("hero"))
                rising(fresh(sizes), 0, at: t)
            }
            // Every room is here, the one in the big picture too: a list with a room missing reads as a room lost.
            rising(heading, 1, at: t)
                .padding(.top, sizes.tight ? 20 : 32)
                .padding(.bottom, sizes.tight ? 14 : 20)
            if shown.isEmpty {
                Text("No room has that name.").font(.rooms(.heading)).foregroundStyle(Brand.muted)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(sizes.card), spacing: Self.columnGap, alignment: .topLeading),
                                     count: Self.columns),
                      alignment: .leading, spacing: 24) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, card in
                    rising(cardView(card, width: sizes.card, picture: sizes.picture), index + 2, at: t)
                }
            }
            if !list.deleted.isEmpty {
                rising(recentlyDeleted, shown.count + 2, at: t).padding(.top, RoomsSpace.x4)
            }
        }
    }

    /// What has just happened, along the bottom of the window, over the page: it moves nothing.
    @ViewBuilder private var toast: some View {
        if let toast = RoomListToast.current(list) {
            RoomsToast(toast: toast, press: { press(toast) }, close: { close(toast.kind) })
                .id(toast.id)
                .padding(.horizontal, RoomsLayout.pageEdge)
                .padding(.bottom, 24)
        }
    }

    private func press(_ toast: RoomListToast) {
        switch toast.press {
        case .watch: actions.watchSaved()
        case .showFile(let id): actions.showInFinder(id)
        case .bringBack(let id): actions.restoreRoom(id)
        case .say: actions.toastButton()
        case .retryClosing: actions.retryClosing()
        case nil: break
        }
    }

    private func close(_ kind: RoomListToast.Kind) {
        switch kind {
        case .saved: actions.dismissSaved()
        case .deleted: actions.dismissDeleted()
        case .message: actions.toastButton()
        // It goes by itself, when what it says is done.
        case .closing: break
        }
    }

    // MARK: The hero

    private func hero(at t: Double, grow: CGFloat, short: Bool = false) -> some View {
        let intro = arrival == .intro
        let drift = intro && !reduceMotion ? 1 - Self.out(t / 2.7) : 0
        let blur = intro && !reduceMotion ? 16 * (1 - min(t / 0.95, 1)) : 0
        let words = greeting
        let room = heroRoom
        return ZStack(alignment: .bottomLeading) {
            GeometryReader { space in
                RoomsPhotoFill(index: RoomsPhoto.hero)
                    .scaleEffect(1 + 0.16 * drift)
                    .offset(x: -0.025 * drift * space.size.width)
                    .blur(radius: blur, opaque: true)
                    .frame(width: space.size.width, height: space.size.height)
                    .clipped()
            }
            LinearGradient(stops: [.init(color: Brand.photoShade.opacity(0.05), location: 0.2),
                                   .init(color: Brand.photoShade.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: short ? -17 : -20) {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, line in
                        let p = intro ? Self.out((t - 0.35 - 0.12 * Double(index)) / 0.8) : 1
                        Text(line).font(.rooms(short ? .displayShort : .display, weight: 560)).tracking(short ? -1.5 : -1.8)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .opacity(p).offset(y: reduceMotion ? 0 : 34 * (1 - p))
                    }
                }
                .foregroundStyle(Brand.paper)
                .scaleEffect(grow, anchor: .bottomLeading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                rising(VStack(alignment: .leading, spacing: 8) {
                    if let line = habit?.line ?? room.lastUsed.map({ Self.used($0) }) {
                        Text(line).font(.rooms(.small, .medium)).foregroundStyle(Brand.paper)
                    }
                    Button(RoomHabitRules.openWords(room.name)) {
                        open(room.id, art: nil, from: "hero")
                    }
                    .buttonStyle(RoomsPillStyle(filled: false))
                    .roomsOnCard()
                }, 0, at: t)
                .padding(.top, short ? 12 : 18)
            }
            .padding(.leading, 34)
            .padding(.trailing, 30)
            .padding(.bottom, short ? 22 : 30)
        }
    }

    /// "Good morning," and your first name, on two lines; one line when no name is known.
    private var greeting: [String] {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "morning" : (hour < 17 ? "afternoon" : "evening")
        guard let first = person.flatMap(RoomsWords.firstWord) else { return ["Good \(part)"] }
        return ["Good \(part),", String(first)]
    }

    // MARK: A new room

    private func fresh(_ sizes: Sizes) -> some View {
        let short = sizes.hero.height < 300
        return VStack(alignment: .leading, spacing: 0) {
            Text("Start a new room").roomsHeading(.page).lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            // The placeholder is drawn here so a render shows it; a plain field draws none off screen.
            ZStack(alignment: .leading) {
                if newName.isEmpty {
                    Text("Friday demo").foregroundStyle(Brand.placeholder).accessibilityHidden(true)
                }
                TextField("", text: $newName)
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .onSubmit(startRoom)
                    .accessibilityLabel("Room name")
            }
            .font(.rooms(.input, .medium))
            .padding(.horizontal, 20)
            .frame(height: short ? 52 : 62)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { typing = true }
            HStack(spacing: RoomsSpace.x2) {
                Spacer()
                if let openRoomBuilder { QuietButton("Describe it", beta: true) { openRoomBuilder(.new) }.roomsOnCard() }
                MainButton("Start", spoken: "Start a new room", action: startRoom)
            }
            .padding(.top, short ? 14 : 20)
        }
        .padding(sizes.tight ? 20 : short ? 26 : 34)
        .frame(width: sizes.fresh, height: sizes.hero.height, alignment: .topLeading)
        .background(Brand.honey, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .background(mark("fresh"))
    }

    private func startRoom() {
        RoomsOpening.shared.enter(photo: nil, from: frames.all["fresh"] ?? .zero)
        actions.startRoom(newName.trimmingCharacters(in: .whitespacesAndNewlines))
        newName = ""
    }

    // MARK: Going in

    /// `art` nil: from the big picture, the hall.
    func open(_ id: UUID, art: RoomsArt?, own: URL? = nil, from key: String) {
        RoomsOpening.shared.enter(photo: art.map { $0.still(own: own) } ?? RoomsPhoto.image(RoomsPhoto.hero, side: 1920),
                                  from: frames.all[key] ?? .zero)
        // The engine starts with the press, not after the movement.
        actions.openRoom(id)
    }

    func mark(_ key: String) -> some View {
        GeometryReader { space in
            let frame = space.frame(in: .named(RoomsOpening.space))
            Color.clear
                .onAppear { frames.all[key] = frame; RoomsOpening.shared.places[key] = frame }
                .onChange(of: frame) { _, new in frames.all[key] = new; RoomsOpening.shared.places[key] = new }
        }
    }

    // MARK: Words

    /// "Last used today", "Last used on Monday", "Last used 9 Dec".
    static func used(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Last used today" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Last used yesterday" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = days > 1 && days < 7 ? "EEEE" : "d MMM"
        return days > 1 && days < 7 ? "Last used on \(formatter.string(from: date))" : "Last used \(formatter.string(from: date))"
    }

    // MARK: Keys

    func isNaming(_ room: SavedRoom) -> Bool {
        renaming == room.id || (list.renaming == room.id && named != room.id)
    }

    private func move(by step: Int) {
        let ids = (showsAll ? found : Array(found.prefix(Self.columns))).map(\.id)
        guard !ids.isEmpty else { return }
        guard let at = selected.flatMap({ ids.firstIndex(of: $0) }) else {
            selected = ids[0]
            return
        }
        selected = ids.indices.contains(at + step) ? ids[at + step] : ids[at]
    }

    /// Return and the arrows, as buttons nobody sees. Gone while something is being typed.
    @ViewBuilder private var keys: some View {
        if !typing && renaming == nil && (list.renaming == nil || list.renaming == named) && arrival != .intro {
            ZStack {
                Button("Open room") {
                    let id = selected ?? heroRoom.id
                    open(id, art: selected.flatMap { at in everyRoom.first { $0.id == at } }.map { RoomsArt(room: $0.room) },
                         own: selected.flatMap { list.covers[$0] }, from: selected == nil ? "hero" : id.uuidString)
                }
                .keyboardShortcut(.return, modifiers: [])
                Button("Previous room") { move(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Next room") { move(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("Room above") { move(by: -Self.columns) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("Room below") { move(by: Self.columns) }.keyboardShortcut(.downArrow, modifiers: [])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}

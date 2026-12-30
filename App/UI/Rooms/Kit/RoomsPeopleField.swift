//
//  RoomsPeopleField.swift
//  Greenroom Rooms
//
//  The rooms email field with people suggested while you type. What is suggested, in what order and what the keys
//  do are the everyday app's own (`PeopleFieldModel`, `PeopleFieldRules`, `PeopleFieldHooks`); only the look is
//  ours. The list is drawn by the window (`.roomsMenuHost()`), so a panel never cuts it off.
//

import AppKit
import SwiftUI

/// One open list: the field it belongs to and where that field is.
@MainActor final class RoomsSuggestions: ObservableObject {
    static let shared = RoomsSuggestions()
    static let connectWords = "Connect your cloud to find people at work"

    struct Open {
        let id: UUID
        let model: PeopleFieldModel
        var token: String
        var exclude: [String]
        /// The room\u{2019}s team, suggested before anyone else.
        var first: [RoomSend.Teammate] = []
        var anchor: CGRect
        /// The only window that draws it. nil (renders) draws in any.
        weak var window: NSWindow?
        let pick: (PeopleFieldRules.Row) -> Void

        @MainActor var rows: [PeopleFieldRules.Row] {
            RoomSendTeamRules.rows(
                team: first, found: PeopleFieldRules.rows(answer: model.answer, token: token, exclude: exclude,
                                                          own: PeopleFieldHooks.ownEmail()),
                token: token, exclude: exclude)
        }
    }

    @Published var open: Open?
    /// Off-screen pictures: a list to show under a field nobody can click.
    var sample: PeopleFieldModel?

    func close(_ id: UUID) { if open?.id == id { open = nil } }
}

struct RoomsPeopleField: View {
    let placeholder: String
    @Binding var text: String
    /// Invited already or in the room: not suggested.
    var exclude: [String] = []
    var first: [RoomSend.Teammate] = []
    /// The page is about this field alone: it has the keyboard, and its list, from the start. Anywhere else the list
    /// waits for a press, so it never opens over what somebody came to read (a code, the picture to scan).
    var ready = false
    var onSubmit: () -> Void = {}

    @State private var id = UUID()
    @State private var model = PeopleFieldModel()
    @State private var frame = CGRect.zero
    @State private var place = RoomsWindowBox()
    @State private var monitor: Any?
    /// The text was set by a pick: that is not typing.
    @State private var picked = false
    @FocusState private var typing: Bool
    @Environment(\.roomsOnCard) private var onCard

    var body: some View {
        ZStack(alignment: .leading) {
            if text.isEmpty { Text(placeholder).foregroundStyle(Brand.placeholder).accessibilityHidden(true) }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .onSubmit(onSubmit)
                .focused($typing)
                .accessibilityLabel(placeholder)
        }
        .font(.rooms(.body))
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(onCard ? Brand.surface : Brand.quiet, in: Capsule())
        .background(RoomsWindowReader(box: place))
        .background(GeometryReader { space in
            Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, new in
                frame = new
                if RoomsSuggestions.shared.open?.id == id { RoomsSuggestions.shared.open?.anchor = new }
                if RoomsSuggestions.shared.sample != nil { show() }
            }
        })
        .onAppear { if ready { DispatchQueue.main.async { typing = true } } }
        .onDisappear(perform: stop)
        .onChange(of: typing) { _, now in
            if now { start() }
            else if !model.pointerOnList { stop() }
        }
        .onChange(of: text) { _, _ in
            if picked { picked = false; return }
            model.highlight = nil
            if typing { show() }
        }
        .onChange(of: first) { _, new in
            if RoomsSuggestions.shared.open?.id == id { RoomsSuggestions.shared.open?.first = new }
        }
        .onChange(of: exclude) { _, new in
            if RoomsSuggestions.shared.open?.id == id { RoomsSuggestions.shared.open?.exclude = new }
        }
    }

    private var token: String { PeopleFieldRules.token(of: text, several: true) }

    /// Looks, and puts this field's list up.
    private func show() {
        let sample = RoomsSuggestions.shared.sample
        if sample == nil { model.refresh(token: token, directory: PeopleFieldHooks.directory) }
        RoomsSuggestions.shared.open = .init(id: id, model: sample ?? model, token: token, exclude: exclude,
                                             first: first, anchor: frame, window: sample == nil ? place.window : nil) { pick($0) }
    }

    private func start() {
        show()
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            MainActor.assumeIsolated {
                guard event.window === place.window else { return event }
                if event.type == .leftMouseDown { pressed(event); return event }
                return key(event) ? nil : event
            }
        }
    }

    private func stop() {
        model.close()
        model.pointerOnList = false
        RoomsSuggestions.shared.close(id)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// A press anywhere but the field and its list puts the list away. The press itself still does what it does.
    private func pressed(_ event: NSEvent) {
        guard typing, !model.pointerOnList, let content = event.window?.contentView else { return }
        let at = content.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: at.x, y: content.isFlipped ? at.y : content.bounds.height - at.y)
        if !frame.contains(point) { typing = false }
    }

    /// Keys for the list, before the page's own Escape or Return hear them.
    private func key(_ event: NSEvent) -> Bool {
        guard typing, !event.modifierFlags.contains(.command) else { return false }
        let rows = RoomsSuggestions.shared.open?.id == id ? RoomsSuggestions.shared.open?.rows ?? [] : []
        let shown = model.open && !rows.isEmpty
        switch event.keyCode {
        case 125, 126:
            guard shown else { show(); return true }
            model.highlight = PeopleFieldRules.moved(model.highlight, by: event.keyCode == 125 ? 1 : -1, rows: rows)
            return true
        case 53:
            guard shown else { return false }
            model.close()
            return true
        case 36, 76, 48:
            let key: PeopleFieldRules.Key = event.keyCode == 48 ? .tab : .returnKey
            if shown, case .pick(let row) = PeopleFieldRules.activation(key: key, rows: rows, highlighted: model.highlight) {
                pick(row)
                return true
            }
            model.close()
            return false
        default: return false
        }
    }

    private func pick(_ row: PeopleFieldRules.Row) {
        let email: String
        switch row {
        case .person(let person): email = person.email
        case .add(let typed): email = typed
        case .hint: return
        case .connect:
            model.close()
            model.pointerOnList = false
            PeopleFieldHooks.connect()
            return
        }
        // In place of what was being typed; any address before it stays.
        let before = text.lastIndex(where: { ",;\n".contains($0) }).map { String(text[...$0]) + " " } ?? ""
        model.close()
        model.pointerOnList = false
        picked = text != before + email
        text = before + email
        typing = true
    }
}

/// The window's part: the open list under its field, or over it when there is more room there.
struct RoomsSuggestionsLayer: View {
    @ObservedObject private var all = RoomsSuggestions.shared
    @State private var place = RoomsWindowBox()

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .topLeading) {
                if let open = all.open, mine(open) {
                    RoomsSuggestionList(open: open, model: open.model, size: space.size,
                                        origin: space.frame(in: .global).origin)
                        .id(open.id)
                }
            }
        }
        .background(RoomsWindowReader(box: place))
    }

    private func mine(_ open: RoomsSuggestions.Open) -> Bool {
        guard let there = open.window, let here = place.window else { return true }
        return there === here
    }
}

private struct RoomsSuggestionList: View {
    let open: RoomsSuggestions.Open
    @ObservedObject var model: PeopleFieldModel
    let size: CGSize
    let origin: CGPoint

    private static let row: CGFloat = 50

    var body: some View {
        let rows = open.rows
        if model.open && !rows.isEmpty {
            let anchor = open.anchor.offsetBy(dx: -origin.x, dy: -origin.y)
            let wanted = CGFloat(rows.count) * Self.row + RoomsSpace.x2 * 2
            let below = size.height - anchor.maxY - 18
            let above = anchor.minY - 18
            let up = below < min(wanted, 200) && above > below
            let height = max(min(wanted, up ? above : below), Self.row)
            list(rows)
                .frame(width: anchor.width, height: height)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: Brand.shadow, radius: 20, y: 12)
                .onHover { model.pointerOnList = $0 }
                .offset(x: anchor.minX, y: up ? anchor.minY - height - 6 : anchor.maxY + 6)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(PeopleFieldRules.listLabel)
        }
    }

    private func list(_ rows: [PeopleFieldRules.Row]) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                        button(item, lit: model.highlight == index, at: index)
                    }
                }
                .padding(RoomsSpace.x2)
            }
            .onChange(of: model.highlight) { _, now in
                if let now, rows.indices.contains(now) { scroll.scrollTo(rows[now].id) }
            }
        }
    }

    private func button(_ item: PeopleFieldRules.Row, lit: Bool, at index: Int) -> some View {
        Button { open.pick(item) } label: {
            HStack(spacing: RoomsSpace.x3) {
                switch item {
                case .person(let person):
                    RoomsPersonPhoto(name: person.name, email: person.email, zuid: person.zuid)
                    let role = open.first.first { $0.id == person.id }?.role
                    VStack(alignment: .leading, spacing: 0) {
                        Text(person.name ?? person.email).font(.rooms(.body, .semibold)).lineLimit(1)
                            .truncationMode(.middle)
                        if person.name != nil {
                            Text(role ?? person.email).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    if person.recent {
                        Text(PeopleFieldRules.recentTag).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize()
                    }
                case .add(let email):
                    RoomsIcon(RoomsSymbol.plus, small: true)
                    words(PeopleFieldRules.addRow(email), Brand.ink)
                case .hint(let hint): words(hint, Brand.muted)
                case .connect: words(RoomsSuggestions.connectWords, Brand.ink)
                }
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: Self.row, maxHeight: Self.row, alignment: .leading)
            .background(lit ? Brand.quiet : Color.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(item.id)
        .onHover { if $0 && item.isPickable { model.highlight = index } }
        .accessibilityLabel(PeopleFieldRules.spoken(item))
    }

    private func words(_ text: String, _ colour: Color) -> some View {
        HStack(spacing: 0) {
            Text(text).font(.rooms(.small, .semibold)).foregroundStyle(colour).lineLimit(2).truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }
}

/// Someone suggested: their photo once it is here, as the everyday app finds it, else their initials.
struct RoomsPersonPhoto: View {
    let name: String?
    let email: String
    let zuid: String?
    @ObservedObject private var photos = ProfilePhotoStore.shared

    var body: some View {
        RoomsAvatar(name: name ?? email, photo: photos.image(for: email), size: 32)
            .task(id: "\(email.lowercased())|\(photos.hasSession)") { photos.request(email: email, zuid: zuid) }
            .accessibilityHidden(true)
    }
}

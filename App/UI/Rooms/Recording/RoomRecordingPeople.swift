//
//  RoomRecordingPeople.swift
//  Greenroom Rooms
//
//  "Pick a person" (day 28): what is recorded and what is next on top, then the participants by name, whoever talks. A
//  search field only with more than six, with the keyboard at once. A press gets that person ready.
//

import SwiftUI

struct RoomRecordingPeople<Top: View, Heading: View>: View {
    let people: [RoomRecordingNextShown.Person]
    /// Who is recorded now, and who is got ready.
    var on: UInt32? = nil
    var ready: UInt32? = nil
    let press: (UInt32) -> Void
    /// The picture and Next, and the line over the people.
    @ViewBuilder let top: () -> Top
    @ViewBuilder let heading: () -> Heading

    @State private var query: String
    @FocusState private var typing: Bool

    init(people: [RoomRecordingNextShown.Person], on: UInt32?, ready: UInt32?, typed: String = "",
         press: @escaping (UInt32) -> Void, @ViewBuilder top: @escaping () -> Top,
         @ViewBuilder heading: @escaping () -> Heading) {
        self.people = people
        self.on = on
        self.ready = ready
        self.press = press
        self.top = top
        self.heading = heading
        _query = State(initialValue: typed)
    }

    private var searches: Bool { RoomRecordingNext.searches(people) }
    /// With the field gone, nothing typed in it may still hide anyone.
    private var found: [RoomRecordingNextShown.Person] {
        searches ? RoomRecordingNext.matching(people, query) : people
    }

    var body: some View {
        GeometryReader { space in
            if space.size.width < 500 {
                ScrollView(.vertical) {
                    VStack(spacing: RecordingFit.spacing) {
                        top()
                        list
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                let column: CGFloat = 320
                let width = min(space.size.width - column - RecordingFit.sideGap, max(240, (space.size.height - 180) * 16 / 9))
                HStack(alignment: .top, spacing: RecordingFit.sideGap) {
                    ScrollView(.vertical) { top().environment(\.roomsNextBelow, true) }.frame(width: width)
                    ScrollView(.vertical) { list }.frame(width: column)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var list: some View {
        VStack(spacing: RoomsSpace.x2) {
            heading()
            if searches { field }
            LazyVStack(spacing: RoomsSpace.x1) {
                ForEach(found) { row($0) }
            }
            if found.isEmpty {
                Text(RoomRecordingNext.noMatch).font(.rooms(.small)).roomsQuietWords().padding(.top, RoomsSpace.x2)
            }
        }
    }

    private var field: some View {
        HStack(spacing: RoomsSpace.x2) {
            Image(systemName: RoomsSymbol.find).foregroundStyle(Brand.muted).accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if query.isEmpty { Text(RoomRecordingNext.find).foregroundStyle(Brand.placeholder).accessibilityHidden(true) }
                TextField("", text: $query)
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .accessibilityLabel(RoomRecordingNext.find)
            }
        }
        .font(.rooms(.body))
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 22, style: .circular))
        .overlay { if typing { RoundedRectangle(cornerRadius: 22, style: .circular).strokeBorder(Brand.act, lineWidth: 2) } }
        .onAppear { DispatchQueue.main.async { typing = true } }
    }

    private func row(_ person: RoomRecordingNextShown.Person) -> some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous)
        let isOn = person.id == on, isNext = person.id == ready
        let state = person.talking ? RoomRecordingNext.talking : person.cameraOn ? nil : RoomRecordingNext.cameraOff
        return Button { press(person.id) } label: {
            HStack(spacing: 10) {
                PersonSquare(name: person.name, tint: person.tint).accessibilityHidden(true)
                Text(person.name).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let state { Text(state).font(.rooms(.small)).opacity(0.75).fixedSize() }
            }
            .foregroundStyle(isOn ? Brand.onAct : Brand.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .background(isOn ? Brand.act : Brand.surface, in: shape)
            .overlay { if isNext { shape.strokeBorder(Brand.honey, lineWidth: 3) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .roomsFrameProbe("person \(person.id)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.name, state].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(isOn ? "On now" : isNext ? RoomRecordingNext.nextTitle : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press(person.id) }
    }
}

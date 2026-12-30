//
//  RoomsOpening.swift
//  Greenroom Rooms
//
//  Going into a room: the card's photo grows to the room's picture, blurs, and clears into the camera. One
//  overlay over the whole window (`roomsOpeningOverlay`); the room marks its picture with
//  `roomsPicture(ready:)`. Also what the list needs to know about the opening at app start and coming back.
//

import SwiftUI

@MainActor final class RoomsOpening: ObservableObject {
    static let shared = RoomsOpening()
    nonisolated static let space = "rooms.window"

    struct Flight: Equatable {
        var id = UUID()
        /// Nil for a new room, which has no card yet: the honey card grows instead.
        var photo: NSImage?
        var from: CGRect
    }

    /// Set by the app's root and Rooms Sample. Off in renders, which must draw the settled page.
    var animates = false
    /// The opening at app start runs once.
    var introPlayed = false
    /// A room was gone into, so the list rises again on the way back.
    var wentIn = false

    /// Where things were last laid out, for a closing room to go into: the list\u{2019}s "hero" and each room by id, and
    /// the open room\u{2019}s "bar".
    var places: [String: CGRect] = [:]
    /// Off while a closing room\u{2019}s picture is taken without its bar. Apart, so that only the bar is drawn again.
    final class Bar: ObservableObject { @Published var isAway = false }
    let bar = Bar()

    @Published private(set) var flight: Flight?
    /// Where the room's picture is, once it has said.
    @Published var target: CGRect?
    @Published private(set) var isReady = false

    /// The photo is read only when it is going to move.
    func enter(photo: @autoclosure () -> NSImage?, from: CGRect) {
        wentIn = true
        guard animates else { return }
        isReady = false
        target = nil
        flight = Flight(photo: photo(), from: from)
    }

    /// The first camera frame is in the picture, or the picture has a message to show instead.
    func pictureIsUp() {
        if flight != nil { isReady = true }
    }

    func finish() {
        flight = nil
        isReady = false
    }
}

extension View {
    /// Over the whole window: the photo on its way into a room.
    func roomsOpeningOverlay() -> some View {
        overlay { RoomsOpeningOverlay() }.coordinateSpace(name: RoomsOpening.space)
    }

    /// On the room's picture. The overlay lands on this frame and stays, blurred, until `ready`.
    func roomsPicture(ready: Bool) -> some View {
        background {
            GeometryReader { space in
                let frame = space.frame(in: .named(RoomsOpening.space))
                Color.clear
                    .onAppear {
                        RoomsOpening.shared.target = frame
                        if ready { RoomsOpening.shared.pictureIsUp() }
                    }
                    .onChange(of: frame) { _, new in RoomsOpening.shared.target = new }
                    .onChange(of: ready) { _, up in if up { RoomsOpening.shared.pictureIsUp() } }
            }
        }
    }
}

/// The open room\u{2019}s bar: says where it is, and steps aside for a picture without it.
struct RoomsBarPlace: ViewModifier {
    @ObservedObject private var bar = RoomsOpening.shared.bar

    func body(content: Content) -> some View {
        content.opacity(bar.isAway ? 0 : 1).background {
            GeometryReader { space in
                let frame = space.frame(in: .named(RoomsOpening.space))
                Color.clear
                    .onAppear { RoomsOpening.shared.places["bar"] = frame }
                    .onChange(of: frame) { _, new in RoomsOpening.shared.places["bar"] = new }
            }
        }
    }
}

private struct RoomsOpeningOverlay: View {
    @ObservedObject private var opening = RoomsOpening.shared

    var body: some View {
        GeometryReader { space in
            if let flight = opening.flight {
                Flying(flight: flight, window: space.size, opening: opening).id(flight.id)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Flying: View {
        let flight: RoomsOpening.Flight
        let window: CGSize
        @ObservedObject var opening: RoomsOpening
        @State private var grown = false
        @State private var landed = false
        @State private var clearing = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var target: CGRect {
            opening.target ?? CGRect(x: RoomsLayout.edge, y: RoomsLayout.titleBar,
                                     width: max(window.width - 2 * RoomsLayout.edge, 0),
                                     height: max(window.height - RoomsLayout.titleBar - RoomsLayout.edge, 0))
        }

        var body: some View {
            let frame = grown || reduceMotion ? target : flight.from
            ZStack {
                if let photo = flight.photo {
                    Brand.stageDark
                        .overlay { RoomsFilledPicture(Image(nsImage: photo).interpolation(.high)) }
                        .scaleEffect(grown && !reduceMotion ? 1.1 : 1)
                        .blur(radius: grown && !reduceMotion ? 16 : 0, opaque: true)
                } else {
                    Brand.honey
                }
            }
            .frame(width: frame.width, height: frame.height)
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            .position(x: frame.midX, y: frame.midY)
            .opacity(clearing ? 0 : (reduceMotion && !grown ? 0 : 1))
            .task {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.7, 0, 0.15, 1, duration: 0.72)) {
                    grown = true
                }
                try? await Task.sleep(nanoseconds: 720_000_000)
                landed = true
                clearIfReady()
                // A room that marks no picture, or never says its camera is up, must not stay covered.
                try? await Task.sleep(nanoseconds: opening.target == nil ? 500_000_000 : 12_000_000_000)
                if !Task.isCancelled { clear() }
            }
            .onChange(of: opening.isReady) { _, _ in clearIfReady() }
        }

        private func clearIfReady() {
            if landed && opening.isReady { clear() }
        }

        private func clear() {
            guard !clearing else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.75)) { clearing = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.2 : 0.8)) {
                if opening.flight?.id == flight.id { opening.finish() }
            }
        }
    }
}

private struct RoomsPersonKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// Your name as the screens say it; nil when none is known.
    /// The signed-in account's email; nil when signed out.
    var roomsEmail: String? {
        get { self[RoomsEmailKey.self] }
        set { self[RoomsEmailKey.self] = newValue }
    }

    /// A room is running, on whatever page the window shows.
    var roomsRoomIsOpen: Bool {
        get { self[RoomsRoomOpenKey.self] }
        set { self[RoomsRoomOpenKey.self] = newValue }
    }

    var roomsPerson: String? {
        get { self[RoomsPersonKey.self] }
        set { self[RoomsPersonKey.self] = newValue }
    }
}

private struct RoomsEmailKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct RoomsRoomOpenKey: EnvironmentKey {
    static let defaultValue = false
}

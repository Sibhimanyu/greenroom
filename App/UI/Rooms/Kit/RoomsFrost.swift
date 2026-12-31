//
//  RoomsFrost.swift
//  Greenroom Rooms
//
//  Frost while sharing: see-through means only you see this window, and it shows only while you share your screen
//  (plans/rooms/briefs/day-1-frost.md). Only page backgrounds change; photos, cards, buttons and words stay solid.
//  In a window that can frost, pages paint no ground of their own: under them the app keeps the blur, the warm sand
//  and, while solid, the ground itself over both (`Live/RoomFrost.swift`), so solid looks as it always did. Renders
//  and Rooms Sample never say a window can frost, so their pages paint their ground.
//

import AppKit
import SwiftUI

enum RoomsFrost {
    /// The warm sand over the blur, to look as plans/rooms/look/frost-soft.png does. That picture is a plain blur under
    /// 78% sand; the system's material is already mostly white, so 78% over it was as good as solid. To be tuned by
    /// eye on a real window: small grey words must read on any wallpaper.
    static let sand = Color(.sRGB, red: 251 / 255, green: 248 / 255, blue: 242 / 255).opacity(0.04)
    // The blur itself is never faded: a faded blur lets the sharp screen through, and its words can be read.

    /// The corners of a popped-out window.
    static let windowCorner: CGFloat = 22
}

private struct RoomsOnGlassKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// A window of its own, whose page sits on the glass: small words there are in ink, as muted grey is lost on a
    /// dark or busy wallpaper.
    var roomsOnGlass: Bool {
        get { self[RoomsOnGlassKey.self] }
        set { self[RoomsOnGlassKey.self] = newValue }
    }
}

private struct RoomsQuietWords: ViewModifier {
    @Environment(\.roomsOnGlass) private var onGlass
    func body(content: Content) -> some View { content.foregroundStyle(onGlass ? Brand.ink : Brand.muted) }
}

extension View {
    /// Second-rank words: muted, but ink on glass.
    func roomsQuietWords() -> some View { modifier(RoomsQuietWords()) }
}

private struct RoomsFrostableKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// This window has frost and a solid sheet under its content, and fades between them.
    var roomsFrostable: Bool {
        get { self[RoomsFrostableKey.self] }
        set { self[RoomsFrostableKey.self] = newValue }
    }
}

private struct RoomsGround: ViewModifier {
    let color: Color
    @Environment(\.roomsFrostable) private var frostable

    func body(content: Content) -> some View {
        content.background(frostable ? .clear : color)
    }
}

extension View {
    /// A page's ground: painted here, unless the window under it has its own.
    func roomsGround(_ color: Color = Brand.ground) -> some View { modifier(RoomsGround(color: color)) }
}

/// Behind a shape that floats over other apps: the blur of what is behind the window, under the sand.
struct RoomsFrostShape: NSViewRepresentable {
    let corner: CGFloat

    final class Blur: NSVisualEffectView {
        var corner: CGFloat = 0
        override func layout() {
            super.layout()
            // A mask, not a layer's corners: those do not clip a blur of what is behind the window.
            let radius = min(corner, bounds.height / 2)
            guard radius > 0 else { return }
            let side = radius * 2 + 1
            let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            mask.resizingMode = .stretch
            maskImage = mask
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Blur {
        let view = Blur()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .aqua)
        view.corner = corner
        return view
    }

    func updateNSView(_ view: Blur, context: Context) {}
}

/// The pill's fill: frosted when it floats over other apps, else the plain surface.
struct RoomsPillBacking: View {
    let frosted: Bool
    @Environment(\.roomsSolid) private var solid
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if frosted && !solid && !reduceTransparency {
            // No group and no shadow on the blur itself: drawn off to the side, it can't see what is behind the window.
            ZStack {
                RoomsFrostShadow(shape: Capsule(), radius: 16, y: 10)
                RoomsFrostShape(corner: .greatestFiniteMagnitude)
                Capsule().fill(RoomsFrost.sand)
                Capsule(style: .circular).strokeBorder(Brand.paper.opacity(0.7), lineWidth: 1)
            }
        } else {
            Capsule().fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 10)
        }
    }
}

/// The shadow round a see-through shape, with nothing under the shape itself.
struct RoomsFrostShadow<S: Shape>: View {
    let shape: S
    let radius: CGFloat
    let y: CGFloat

    var body: some View {
        shape.fill(.black)
            .shadow(color: Brand.shadow, radius: radius, y: y)
            .padding(radius * 3)
            .overlay { shape.fill(.black).padding(radius * 3).blendMode(.destinationOut) }
            .compositingGroup()
            .padding(-radius * 3)
            .allowsHitTesting(false)
    }
}

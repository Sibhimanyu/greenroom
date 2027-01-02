//
//  RoomLayoutChooser.swift
//  Greenroom Rooms
//
//  The one shape of "which layout": the picture and why it is as it is, the layouts as small buttons, "Make your own"
//  the last of them, and what goes on under them. Every screen\u{2019}s layouts are chosen this way.
//

import SwiftUI

struct RoomLayoutChooser<Shown: View, Under: View, Foot: View>: View {
    /// The room each layout\u{2019}s button needs (`RoomsLayoutButtons.needs`): it decides where the picture and they stand.
    let needs: [CGFloat]
    /// There is more under the layouts than they are: it may scroll in any arrangement.
    var longer = false
    /// Its window is as tall as its page until somebody sizes it (`roomsFitWindow`).
    var fitsWindow = false
    /// Height under the picture that is not the layouts, kept out of the picture when they are fitted.
    var reserve: CGFloat = 0
    /// The picture, at the width it is given, with its sentence.
    @ViewBuilder let shown: (CGFloat) -> Shown
    /// The layouts, and what goes under them.
    @ViewBuilder let under: () -> Under
    /// Always in reach, however many layouts stand above it.
    @ViewBuilder let foot: () -> Foot

    @Environment(\.roomsFitWindow) private var fitWindow
    /// The form on the screen now, kept while a window is resized until another is clearly better.
    @State private var form: RecordingFit.Form?
    @State private var wanted: CGFloat = 0
    @State private var given: CGFloat = 0

    /// Narrower than this, the picture is on top and the layouts stand under it.
    static var narrowBelow: CGFloat { 500 }
    static var fade: CGFloat { 18 }

    private func report() {
        if fitsWindow && wanted > 0 && given > 0 { fitWindow?(wanted - given) }
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                let narrow = space.size.width < Self.narrowBelow
                let room = CGSize(width: space.size.width, height: space.size.height - reserve)
                let fit = RecordingFit.fit(needs: needs, in: room, keeping: form)
                let fades = narrow || fit.scrolls || (longer && wanted > given + 1)
                ScrollView(.vertical) {
                    content(narrow ? nil : fit, width: space.size.width, height: space.size.height)
                        .padding(.bottom, fades ? Self.fade : 0)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { wanted = $0; report() }
                        .frame(maxWidth: .infinity, minHeight: space.size.height,
                               alignment: narrow || fit.scrolls || longer ? .top : .center)
                }
                // What goes on below fades out: cut off sharp, nothing said there was more.
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        if fades {
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: fit.form, initial: true) { _, new in form = new }
                .onChange(of: space.size.height, initial: true) { _, new in given = new; report() }
            }
            foot()
        }
    }

    /// `fit` nil: a narrow column.
    @ViewBuilder private func content(_ fit: RecordingFit?, width: CGFloat, height: CGFloat) -> some View {
        if let fit {
            if fit.form == .side {
                HStack(alignment: longer ? .top : .center, spacing: RecordingFit.sideGap) {
                    shown(fit.picture.width).environment(\.roomsNextBelow, true)
                    VStack(spacing: RecordingFit.spacing) { under() }.frame(width: fit.block)
                }
            } else {
                VStack(spacing: RecordingFit.spacing) {
                    shown(fit.picture.width)
                    VStack(spacing: RecordingFit.spacing) { under() }.frame(width: needs.isEmpty ? min(width, 320) : fit.block)
                }
            }
        } else {
            VStack(spacing: RecordingFit.spacing) {
                // As large as leaves the layouts on the page with it.
                let left = height - reserve - RecordingFit.above - RecordingFit.spacing
                    - RoomLayoutButtonRules.height(needs, width: width)
                shown(min(width, max(220, left * 16 / 9)))
                VStack(spacing: RecordingFit.spacing) { under() }
            }
        }
    }
}

/// What goes on below fades out, as under the layouts; with nothing below, nothing does.
struct RoomsMoreBelow: ViewModifier {
    let more: Bool

    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                Color.black
                if more {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                }
            }
        }
    }
}

private struct RoomsScrollTopKey: EnvironmentKey { static let defaultValue: ((AnyHashable) -> Void)? = nil }

extension EnvironmentValues {
    /// Brings the thing of that id to the top of the page it is on.
    var roomsScrollTop: ((AnyHashable) -> Void)? {
        get { self[RoomsScrollTopKey.self] }
        set { self[RoomsScrollTopKey.self] = newValue }
    }
}

private struct RoomsNextBelowKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The choices stand beside the picture: what is next goes under it, and they never move.
    var roomsNextBelow: Bool {
        get { self[RoomsNextBelowKey.self] }
        set { self[RoomsNextBelowKey.self] = newValue }
    }
}

extension View {
    /// The panel\u{2019}s picture: its corners, and a line round it, or a thick `edge` while it is live. The picture is as light as
    /// the panel: without a line there is no telling where it ends.
    func roomsLayoutPicture(edge: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous)
        return background(Brand.surface)
            .clipShape(shape)
            .overlay { shape.strokeBorder(edge ?? Brand.line, lineWidth: edge == nil ? 1 : 3) }
    }
}

/// Under the picture: the layout\u{2019}s name, and what it shows now and why.
struct RoomLayoutWhy: View {
    @Environment(\.roomsOnGlass) private var onGlass
    var title = ""
    var sentence = ""

    var body: some View {
        if !title.isEmpty || !sentence.isEmpty {
            (Text(title).font(.rooms(.small, .semibold)).foregroundColor(Brand.act)
             + Text(title.isEmpty || sentence.isEmpty ? sentence : "  \(sentence)")
                .font(.rooms(.small)).foregroundColor(onGlass ? Brand.ink : Brand.muted))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One screen\u{2019}s layouts, wherever they are chosen: small buttons, ready-made then the room\u{2019}s own, "Make your
/// own" last, and the name field of Rename under them.
struct RoomLayoutChoices: View {
    let tiles: [RoomsTile]
    let own: [RoomOwnLayout]
    @Binding var renaming: String?
    let save: (String, String) -> Void
    var make: (() -> Void)? = nil

    /// With "Make your own": what the chooser measures.
    static func all(_ tiles: [RoomsTile], make: (() -> Void)?) -> [RoomsTile] {
        tiles + (make.map { [RoomLayoutTiles.make($0)] } ?? [])
    }

    var body: some View {
        RoomsLayoutButtons(tiles: Self.all(tiles, make: make))
        if let layout = own.first(where: { $0.id == renaming }) {
            RoomLayoutNameField(layout: layout, save: { save(layout.id, $0) }, done: { renaming = nil })
                .id(layout.id)
        }
    }
}

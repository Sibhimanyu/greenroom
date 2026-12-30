//
//  RoomLayoutChooser.swift
//  Greenroom Rooms
//
//  The one shape of "which layout": the picture and why it is as it is, the layouts as tiles, and along the bottom
//  what makes or drops one. The Recording panel and the Audience screen panel are both this.
//

import SwiftUI

struct RoomLayoutChooser<Shown: View, Under: View, Foot: View>: View {
    /// How many tiles there are: it decides where the picture and they stand.
    let cells: Int
    /// There is more under the tiles than they are: it may scroll in any arrangement.
    var longer = false
    /// Its window is as tall as its page until somebody sizes it (`roomsFitWindow`).
    var fitsWindow = false
    /// Height under the picture that is not the tiles, kept out of the picture when they are fitted.
    var reserve: CGFloat = 0
    /// The picture, at the width it is given, with its sentence.
    @ViewBuilder let shown: (CGFloat) -> Shown
    /// The tiles, in this many columns, and what goes under them.
    @ViewBuilder let under: (Int) -> Under
    /// Always in reach, however many tiles stand above it.
    @ViewBuilder let foot: () -> Foot

    @Environment(\.roomsFitWindow) private var fitWindow
    /// The form on the screen now, kept while a window is resized until another is clearly better.
    @State private var form: RecordingFit.Form?
    @State private var wanted: CGFloat = 0
    @State private var given: CGFloat = 0

    /// Narrower than this, the picture is on top and the tiles stand three to a row under it.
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
                let fit = RecordingFit.fit(count: cells, in: room, keeping: form)
                let fades = narrow || fit.scrolls || (longer && wanted > given + 1)
                ScrollView(.vertical) {
                    content(narrow ? nil : fit, width: space.size.width, height: space.size.height)
                        .padding(.bottom, fades ? Self.fade : 0)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { wanted = $0; report() }
                        .frame(maxWidth: .infinity, minHeight: space.size.height,
                               alignment: narrow || fit.scrolls || longer ? .top : .center)
                }
                // What goes on below fades out: cut off sharp, a tile lost its name and nothing said there was more.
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
            let columns = max(fit.columns, 1)
            let block = RecordingFit.block(cells, columns: columns, drawing: fit.drawing).width
            if fit.form == .side {
                HStack(alignment: longer ? .top : .center, spacing: RecordingFit.sideGap) {
                    shown(fit.picture.width).environment(\.roomsNextBelow, true)
                    VStack(spacing: RoomsSpace.x2) { under(columns) }.frame(width: block)
                }
            } else {
                VStack(spacing: RecordingFit.spacing) {
                    shown(fit.picture.width)
                    VStack(spacing: RoomsSpace.x2) { under(columns) }.frame(width: cells > 0 ? block : min(width, 320))
                }
            }
        } else {
            VStack(spacing: RecordingFit.spacing) {
                // Low enough that two rows of tiles show with it.
                shown(min(width, max(220, height * 0.32 * 16 / 9)))
                VStack(spacing: RoomsSpace.x2) { under(3) }
            }
        }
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
    /// The panel\u{2019}s picture: its corners, and a line or the recording\u{2019}s red edge round it. The picture is as light as
    /// the panel: without a line there is no telling where it ends.
    func roomsLayoutPicture(red: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous)
        return background(Brand.surface)
            .clipShape(shape)
            .overlay { shape.strokeBorder(red ? Brand.red : Brand.line, lineWidth: red ? 3 : 1) }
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

/// A layout is in use: make one, or go back to what it was before there was one.
struct RoomLayoutFoot: View {
    let back: String
    let spoken: String
    let make: () -> Void
    let goBack: () -> Void

    var body: some View {
        // In the narrowest window one under the other: side by side they pushed the whole page off both edges.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RoomsSpace.x2) { buttons }
            VStack(spacing: RoomsSpace.x2) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        RoomMakeYourOwn(press: make)
        QuietButton(back, icon: "arrow.uturn.backward", size: .small, spoken: spoken, action: goBack)
    }
}

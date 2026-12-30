//
//  RoomsIcons.swift
//  Greenroom Rooms
//
//  The symbols the screens use, the Greenroom mark, the square that stands for a person, and the sample code.
//

import SwiftUI

enum RoomsSymbol {
    static let mic = "mic", micOff = "mic.slash"
    static let camera = "video", cameraOff = "video.slash"
    static let share = "arrow.up.square"
    /// Sharing as One picture: your screen with you in it.
    static let onePicture = "person.crop.rectangle"
    /// Drawn by `RoomsIcon` (a screen with two seats under it): no system symbol is like the mockups'.
    static let audienceScreen = "rooms.audienceScreen"
    static let questions = "questionmark.bubble"
    static let clip = "scissors", pause = "pause", play = "play.fill", stop = "stop.fill", record = "record.circle"
    static let more = "ellipsis", find = "magnifyingglass", settings = "slider.horizontal.3", plus = "plus"
    static let back = "chevron.left", fold = "arrow.down.right.and.arrow.up.left", close = "xmark", open = "arrow.up.left.and.arrow.down.right"
    static let network = "wifi.slash", disk = "internaldrive", battery = "battery.25percent", screen = "tv", people = "person.2"
    /// Recording layout, wherever it is named. Never the share symbol.
    static let layout = "rectangle.3.group"
    static let undo = "arrow.uturn.backward"
    static let draw = "pencil.and.scribble", notes = "note.text", cues = "text.bubble", join = "phone.arrow.down.left"
    static let keyboard = "keyboard", duplicate = "plus.square.on.square", trash = "trash", link = "link"
    static let code = "qrcode", laptop = "laptopcomputer", display = "display", phone = "iphone"
    static let hand = "hand.raised", chat = "bubble.left", check = "checkmark", chevronRight = "chevron.right"
    static let chevronDown = "chevron.down", person = "person", popOut = "arrow.up.forward.app", cloud = "icloud"
    static let putBack = "arrow.down.right.and.arrow.up.left"
    static let gallery = "square.grid.2x2"
    static let speaker = "speaker.wave.2", speakerOff = "speaker.slash"
    static let faces = "person.crop.rectangle.stack"
}

/// One symbol at the mockups' two sizes: 20, or 16 when small.
struct RoomsIcon: View {
    let name: String
    var small = false

    init(_ name: String, small: Bool = false) {
        self.name = name
        self.small = small
    }

    var body: some View {
        Group {
            if name == RoomsSymbol.audienceScreen {
                audienceScreen
            } else {
                Image(systemName: name).font(.system(size: small ? 13 : 16))
            }
        }
        .frame(width: small ? 16 : 20, height: small ? 16 : 20)
        .accessibilityHidden(true)
    }

    private var audienceScreen: some View {
        Canvas { context, size in
            let k = size.width / 20
            var path = Path(roundedRect: CGRect(x: 2.5 * k, y: 3 * k, width: 15 * k, height: 9.5 * k), cornerRadius: 1.5 * k)
            for x in [4.0, 11.0] {
                path.addRoundedRect(in: CGRect(x: x * k, y: 15 * k, width: 5 * k, height: 3 * k), cornerSize: CGSize(width: 1.5 * k, height: 1.5 * k))
            }
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: (small ? 1.6 : 1.5) * max(k, 0.9), lineJoin: .round))
        }
    }
}

/// The Greenroom mark (Branding/greenroom-mark), drawn so it needs no asset.
struct RoomsMark: View {
    var height: CGFloat = 20

    var body: some View {
        Canvas { context, size in
            let k = size.width / 965
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            var g = Path()
            g.move(to: p(0, 240))
            g.addCurve(to: p(240, 0), control1: p(0, 107), control2: p(107, 0))
            g.addLine(to: p(585, 0))
            g.addCurve(to: p(655, 70), control1: p(624, 0), control2: p(655, 31))
            g.addLine(to: p(655, 165))
            g.addCurve(to: p(585, 235), control1: p(655, 204), control2: p(624, 235))
            g.addLine(to: p(275, 235))
            g.addCurve(to: p(235, 275), control1: p(253, 235), control2: p(235, 253))
            g.addLine(to: p(235, 725))
            g.addCurve(to: p(275, 765), control1: p(235, 747), control2: p(253, 765))
            g.addLine(to: p(690, 765))
            g.addCurve(to: p(730, 725), control1: p(712, 765), control2: p(730, 747))
            g.addLine(to: p(730, 598))
            g.addCurve(to: p(706, 579), control1: p(730, 586), control2: p(718, 576))
            g.addLine(to: p(552, 613))
            g.addCurve(to: p(469, 560), control1: p(515, 622), control2: p(477, 598))
            g.addCurve(to: p(522, 477), control1: p(460, 522), control2: p(484, 485))
            g.addLine(to: p(727, 431))
            g.addLine(to: p(910, 430))
            g.addCurve(to: p(965, 485), control1: p(940, 430), control2: p(965, 455))
            g.addLine(to: p(965, 860))
            g.addCurve(to: p(825, 1000), control1: p(965, 937), control2: p(902, 1000))
            g.addLine(to: p(240, 1000))
            g.addCurve(to: p(0, 760), control1: p(107, 1000), control2: p(0, 893))
            g.closeSubpath()
            context.fill(g, with: .color(Brand.planFigure))
            let head = CGRect(x: 730 * k, y: 155 * k, width: 235 * k, height: 235 * k)
            context.fill(Path(roundedRect: head, cornerRadius: 75 * k), with: .color(Brand.live))
        }
        .frame(width: height * 0.965, height: height)
        .accessibilityLabel("Greenroom logo")
    }
}

/// The letters in a person\u{2019}s circle, whole at any size: two wide ones ("OM") shrink rather than end in "\u{2026}".
struct RoomsInitials: View {
    let letters: String
    let font: Font
    /// The circle\u{2019}s width; the caller draws the circle.
    let size: CGFloat

    var body: some View {
        Text(letters).font(font).lineLimit(1).minimumScaleFactor(0.4)
            .padding(.horizontal, size * 0.1)
            .frame(width: size, height: size)
    }
}

/// A person or a count in its square: initials on their colour, the figure for you.
struct PersonSquare: View {
    private enum Kind { case person(String, String, RoomTint), you(RoomTint), count(Int) }
    private let kind: Kind
    var size: CGFloat
    private var face: RoomFace? = nil

    init(_ person: RoomPerson, size: CGFloat = 32) {
        face = person.face
        kind = person.isYou ? .you(person.tint) : .person(person.name, person.initials, person.tint)
        self.size = size
    }

    init(name: String, tint: RoomTint, face: RoomFace? = nil, size: CGFloat = 32) {
        self.face = face
        kind = .person(name, FaceTile.initials(name), tint)
        self.size = size
    }

    /// The audience's square: a number on the quiet fill.
    init(count: Int, size: CGFloat = 32) {
        kind = .count(count)
        self.size = size
    }

    var body: some View {
        ZStack {
            switch kind {
            case let .person(_, initials, tint):
                tint.color
                RoomsInitials(letters: initials, font: .rooms(.small, .bold), size: size)
            case let .you(tint):
                tint.color
                figure
            case let .count(number):
                Brand.quiet
                Text("\(number)").font(.rooms(.small, .bold))
            }
            RoomsFacePicture(face: face, size: size)
        }
        .foregroundStyle(Brand.ink)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        switch kind {
        case let .person(name, _, _): return name
        case .you: return "You"
        case let .count(number): return "\(number)"
        }
    }

    private var figure: some View {
        Canvas { context, canvas in
            let k = canvas.width / 32
            context.fill(Path(roundedRect: CGRect(x: 11.5 * k, y: 6 * k, width: 9 * k, height: 9 * k), cornerRadius: 3 * k),
                         with: .color(Brand.live))
            let body = UnevenRoundedRectangle(topLeadingRadius: 6 * k, topTrailingRadius: 6 * k)
                .path(in: CGRect(x: 8 * k, y: 17 * k, width: 16 * k, height: 10 * k))
            context.fill(body, with: .color(Brand.planFigure))
        }
    }
}

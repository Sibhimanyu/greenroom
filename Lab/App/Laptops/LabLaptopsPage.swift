//
//  LabLaptopsPage.swift
//
//  The Laptops place as drawn (drawings 03 to 08 and 37): my booking on top, the lab's laptops below, and the screens for
//  signed out, no access, waiting for an answer and an empty lab. It draws values and calls actions; `LabLaptopsView`
//  binds them to the model. Someone without access sees names and free or in use, never who.
//
import SwiftUI

struct LabHeroValues: Equatable {
    var tag = "Your booking, now"
    var title: String
    var subtitle: String
    /// "1 h 20 min"; nil when there is no booking behind a running session.
    var left: String?
    var progress: Double = 0
    var next: String?
    var button = "Start session"
    /// Why Start cannot be pressed.
    var why: String?
    /// The running session's laptop, whose picture is live.
    var machine: String?
    var badge = ""
}

struct LabMiniValues: Equatable, Identifiable {
    var id: String
    var name: String
    var line: String
    var action: String
    var why: String?
}

struct LabLaptopsValues {
    var screen: LabLaptopsScreen
    var labName = ""
    var hero: LabHeroValues?
    /// The lab's laptops that are not on top.
    var cards: [LabLaptopCard] = []
    var paired: [LabMiniValues] = []
    var thisMac: LabMiniValues?
    var isAdmin = false
    var hasBookings = false
    var offers: [LabOffer] = []
    var signingIn = false
    var signInProblem: String?
    var notice: String?
}

struct LabLaptopsActions {
    var signIn: () -> Void = {}
    /// The laptop to choose in the form, or none.
    var book: (String?) -> Void = { _ in }
    var myBookings: () -> Void = {}
    var cancelRequest: (String) -> Void = { _ in }
    var createLab: () -> Void = {}
    var openAdmin: () -> Void = {}
    /// The laptop to have chosen, or none.
    var start: (String?) -> Void = { _ in }
    var openMachine: (String) -> Void = { _ in }
    var openMini: (String) -> Void = { _ in }
    var miniMenu: (String) -> [LabMenuRow] = { _ in [] }
    var retry: () -> Void = {}
    var accept: (String) -> Void = { _ in }
    var refuse: (String) -> Void = { _ in }
    var dismissNotice: () -> Void = {}
    /// The live picture of a machine, when there is one.
    var picture: (String) -> AnyView? = { _ in nil }
}

struct LabLaptopsPage: View {
    let values: LabLaptopsValues
    var actions = LabLaptopsActions()
    static let wide: CGFloat = 1368

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 1100 || geo.size.height < 640
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    strips
                    content(compact: compact, height: geo.size.height)
                }
                .frame(maxWidth: Self.wide, alignment: .leading)
                .padding(.horizontal, compact ? 20 : 24)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
        }
        .background(LabColor.surface)
    }

    @ViewBuilder private var strips: some View {
        ForEach(values.offers) { offer in
            HStack(spacing: 10) {
                Text("\(offer.by) offers to make you \(offer.role == .owner ? "the owner" : "an admin") of \(offer.name).")
                    .font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Decline") { actions.refuse(offer.place) }.buttonStyle(.labPill(.white, .small))
                Button("Accept") { actions.accept(offer.place) }.buttonStyle(.labPill(.main, .small))
            }
            .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
            .labCard(corner: LabRadius.field)
            .padding(.bottom, 10)
        }
        if let notice = values.notice {
            HStack(spacing: 8) {
                Text(notice).font(.lab(.small)).foregroundStyle(LabColor.ink2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(action: actions.dismissNotice) { Image(systemName: "xmark").labIcon(11, .semibold) }
                    .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Dismiss")
            }
            .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 8)
            .labCard(corner: LabRadius.field)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder private func content(compact: Bool, height: CGFloat) -> some View {
        switch values.screen {
        case .signedOut: signedOut(compact: compact)
        case .loading: waitingCard(height: height) { ProgressView().controlSize(.large); Text("Loading your lab\u{2026}").foregroundStyle(LabColor.muted) }
        case .problem(let words):
            heading(compact: compact, book: false)
            waitingCard(height: height) {
                circle("wifi.exclamationmark")
                Text(words).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button("Try again", action: actions.retry).buttonStyle(.labPill(.main))
            }
            also(compact: compact)
        case .noLab:
            heading(compact: compact, book: false)
            waitingCard(height: height) {
                circle("laptopcomputer")
                Text("No lab yet").labHeading(.sheet)
                Text("Labs appear here once somebody makes one for your company.").foregroundStyle(LabColor.muted)
                createLink
            }
            also(compact: compact)
        case .noAccess:
            heading(compact: compact, book: false)
            lead(title: "Ask to use \(values.labName)", sub: "An admin reads your request and answers by email.", button: "Ask for access")
            list(book: false)
            HStack(spacing: 12) {
                minis
                Spacer(minLength: 8)
                createLink
            }
            .padding(.top, 24)
        case .waiting(let span):
            heading(compact: compact, book: false)
            waiting(span, height: height)
            also(compact: compact)
        case .emptyLab:
            heading(compact: compact, book: false)
            waitingCard(height: height) {
                circle("laptopcomputer", size: 144)
                Text("\(values.labName) has no laptops yet").labHeading(.sheet)
                Text(values.isAdmin ? "Add the first one in Admin, with the laptop next to you." : "Its admins add them.").foregroundStyle(LabColor.muted)
                if values.isAdmin { Button("Open Admin", action: actions.openAdmin).buttonStyle(.labPill(.main)) }
            }
            also(compact: compact)
        case .noBooking:
            heading(compact: compact, book: false)
            lead(title: "No booking today", sub: values.hero?.next ?? (values.isAdmin ? "Start on a free laptop now, or book one for later."
                                                          : "Ask for a time. It shows here once an admin says yes."), button: bookTitle)
            if values.hasBookings { Button("My bookings", action: actions.myBookings).buttonStyle(.plain).labLink().padding(.top, 14) }
            list(book: true)
            also(compact: compact)
        case .booked:
            heading(compact: compact, book: true)
            if let hero = values.hero { heroView(hero, compact: compact) }
            if !values.cards.isEmpty {
                sectionTitle("In the lab", "\(values.cards.count) more").padding(.top, compact ? 14 : 22)
                cardGrid(compact: compact)
            }
            also(compact: compact)
        }
    }

    private func heading(compact: Bool, book: Bool) -> some View {
        HStack(spacing: 10) {
            Text("Laptops").font(.lab(size: compact ? 24 : 30, .semibold)).tracking(-0.8).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if book {
                if values.hasBookings {
                    Button("My bookings", action: actions.myBookings).buttonStyle(.labPill(.quiet, compact ? .medium : .large))
                }
                Button { actions.book(nil) } label: { LabIconLabel(title: bookTitle, symbol: "calendar") }
                    .buttonStyle(.labPill(.quiet, compact ? .medium : .large))
            }
        }
        .frame(minHeight: 44)
        .padding(.top, compact ? 0 : 4).padding(.bottom, compact ? 10 : 14)
    }

    /// The owner and admins book at once; everybody else asks (LA9).
    private var bookTitle: String { values.isAdmin ? "Book a laptop" : "Ask for a laptop" }
    private var bookWord: String { values.isAdmin ? "Book" : "Ask" }

    private var createLink: some View {
        HStack(spacing: 4) {
            Text("Have your own test laptops?").foregroundStyle(LabColor.muted)
            Button("Create a lab", action: actions.createLab).buttonStyle(.plain).labLink()
        }
        .font(.lab(.small))
    }

    private func circle(_ symbol: String, size: CGFloat = 120) -> some View {
        Image(systemName: symbol).labIcon(size * 0.4, .light)
            .frame(width: size, height: size).background(LabColor.surface, in: Circle()).accessibilityHidden(true)
    }

    private func waitingCard<C: View>(height: CGFloat, @ViewBuilder _ inside: () -> C) -> some View {
        VStack(spacing: 14) { inside() }
            .frame(maxWidth: .infinity)
            .frame(height: max(360, min(700, height - 150)))
            .labCard(corner: LabRadius.panel)
    }

    // MARK: Signed out

    private func signedOut(compact: Bool) -> some View {
        VStack(spacing: 16) {
            art.padding(.top, compact ? 8 : 36).scaleEffect(compact ? 0.75 : 1).frame(height: compact ? 300 : 428)
            Text("See how people use what you made").font(.lab(size: compact ? 24 : 30, .semibold)).tracking(-0.8)
            Button(values.signingIn ? "Signing in\u{2026}" : "Sign in", action: actions.signIn).buttonStyle(.labPill(.main))
                .unavailable(because: values.signingIn ? "Finish signing in, in your browser." : nil)
            Text(values.signInProblem ?? "Your browser opens to sign you in.").font(.lab(.small)).foregroundStyle(LabColor.muted)
            if let mac = values.thisMac {
                HStack { mini(mac, symbol: "laptopcomputer"); Spacer() }.padding(.top, 8)
            }
            if !values.paired.isEmpty {
                HStack(spacing: 12) { ForEach(values.paired) { mini($0, symbol: nil) }; Spacer() }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Two made-up screens, drawn.
    private var art: some View {
        ZStack(alignment: .topLeading) {
            LabScreenDrawing(flip: true).frame(width: 360, height: 225).opacity(0.55)
            LabScreenDrawing().frame(width: 544, height: 340).offset(x: 96, y: 24)
        }
        .frame(width: 640, height: 372, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    // MARK: No booking, no access, waiting

    private func lead(title: String, sub: String, button: String) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.lab(size: 24, .semibold)).tracking(-0.7).accessibilityAddTraits(.isHeader)
                Text(sub).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button { actions.book(nil) } label: { LabIconLabel(title: button, symbol: "calendar") }.buttonStyle(.labPill(.main))
        }
        .padding(.horizontal, 36).padding(.vertical, 32)
        .labCard(corner: LabRadius.panel)
        .padding(.top, 8)
    }

    private func sectionTitle(_ title: String, _ count: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).labHeading(.section).accessibilityAddTraits(.isHeader)
            Text(count).font(.lab(.small)).foregroundStyle(LabColor.muted)
        }
        .padding(.horizontal, 2).padding(.bottom, 10)
    }

    private func list(book: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(values.labName, values.cards.count == 1 ? "1 laptop" : "\(values.cards.count) laptops").padding(.bottom, -8)
            ForEach(values.cards) { card in
                HStack(spacing: 14) {
                    Image(systemName: "laptopcomputer").labIcon(18)
                        .frame(width: 44, height: 44).background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(card.name).font(.lab(.heading, .semibold)).lineLimit(1)
                        Text(card.kind).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                    }
                    .frame(width: 220, alignment: .leading)
                    stateTag(card).frame(width: 190, alignment: .leading)
                    Text(card.line == card.kind ? "" : String(card.line.drop { $0 != "\u{00B7}" }.dropFirst(2)))
                        .font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                    Spacer(minLength: 8)
                    if book, card.action == .book { Button(bookWord) { actions.book(card.id) }.buttonStyle(.labPill(.white, .small)) }
                    if card.action == .start { Button("Start") { press(card) }.buttonStyle(.labPill(.white, .small)) }
                }
                .padding(.horizontal, 16).frame(minHeight: 72)
                .labCard()
                .accessibilityElement(children: .contain)
            }
        }
        .padding(.top, 28)
    }

    private func stateTag(_ card: LabLaptopCard) -> some View {
        HStack(spacing: 6) {
            LabLaptopDot(dot: card.dot)
            Text(card.state).font(.lab(.caption, .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
    }

    private func waiting(_ span: LabSpan, height: CGFloat) -> some View {
        waitingCard(height: height) {
            circle("clock")
            Text("Waiting for an answer").labHeading(.sheet)
            Text("\(values.labName)\u{2019}s admins have your request. You get an email when they answer.")
                .foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
            HStack(alignment: .top, spacing: 56) {
                fact("Laptops", LabLaptopsRules.names(span.names))
                fact("Dates", values.hero?.next ?? LabLaptopsRules.day(span.starts))
                fact("Hours each day", LabLaptopsRules.hours(span))
            }
            .padding(.horizontal, 32).padding(.vertical, 18)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
            .padding(.vertical, 10)
            Button("Cancel request") { actions.cancelRequest(span.request) }.buttonStyle(.labPill(.white))
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            Text(value).font(.lab(.body, .semibold))
        }
    }

    // MARK: My booking on top

    private func heroView(_ hero: LabHeroValues, compact: Bool) -> some View {
        let height: CGFloat = compact ? 214 : 276
        return HStack(spacing: compact ? 20 : 32) {
            ZStack(alignment: .bottomLeading) {
                if let machine = hero.machine, let picture = actions.picture(machine) {
                    LabColor.stageDark
                    picture
                } else {
                    LabStill(symbol: "laptopcomputer", words: "You see its screen once the session starts.", fill: LabColor.quietDeep)
                }
                if !hero.badge.isEmpty { LabLaptopBadge(dot: .free, words: hero.badge).padding(10) }
            }
            .frame(width: height * 16 / 9, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            VStack(alignment: .leading, spacing: compact ? 7 : 10) {
                LabLaptopBadge(dot: .free, words: hero.tag)
                Text(hero.title).font(.lab(size: compact ? 24 : 34, .semibold)).tracking(-1).lineLimit(2).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(hero.subtitle).font(.lab(compact ? .small : .body)).foregroundStyle(LabColor.muted).lineLimit(1)
                if let left = hero.left {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(left).font(.lab(size: compact ? 18 : 24, .semibold)).tracking(-0.7)
                            Text("left").foregroundStyle(LabColor.muted)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(LabColor.quietDeep)
                                Capsule().fill(LabColor.live).frame(width: geo.size.width * hero.progress)
                            }
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                    }
                    .frame(maxWidth: 420, alignment: .leading)
                    .padding(.vertical, compact ? 2 : 8)
                }
                Button { actions.start(nil) } label: { LabIconLabel(title: hero.button, symbol: "play") }
                    .buttonStyle(.labPill(.main))
                    .unavailable(because: hero.why)
                if let why = hero.why { Text(why).font(.lab(.small)).foregroundStyle(LabColor.amber).lineLimit(2) }
                if let next = hero.next, !compact {
                    Label(next, systemImage: "calendar").font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, compact ? 12 : 18)
        }
        .padding(compact ? 10 : 14)
        .labCard(corner: compact ? LabRadius.card : LabRadius.panel)
    }

    // MARK: The lab's other laptops

    private func cardGrid(compact: Bool) -> some View {
        let columns = compact ? 4 : min(4, max(3, values.cards.count))
        let rows = stride(from: 0, to: values.cards.count, by: columns).map { Array(values.cards[$0..<min($0 + columns, values.cards.count)]) }
        return VStack(spacing: compact ? 12 : 16) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: compact ? 12 : 16) {
                    ForEach(row) { card($0, compact: compact) }
                    ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }

    private func card(_ card: LabLaptopCard, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                if card.action == .open, let machine = card.machine, let picture = actions.picture(machine) {
                    LabColor.stageDark
                    picture
                } else {
                    LabStill(symbol: card.symbol, words: compact ? "" : card.still, fill: LabColor.quietDeep)
                }
                LabLaptopBadge(dot: card.dot, words: card.state).padding(compact ? 6 : 10)
            }
            .aspectRatio(2, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: compact ? LabRadius.thumb : 16, style: .continuous))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(card.name).font(.lab(.heading, .semibold)).lineLimit(1)
                    Text(card.line).font(.lab(compact ? .caption : .small)).foregroundStyle(LabColor.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if !compact { cardButton(card) }
            }
            .frame(minHeight: compact ? 40 : 56)
            .padding(.horizontal, compact ? 6 : 10)
        }
        .padding(compact ? 6 : 8)
        .frame(maxWidth: .infinity)
        .labCard(corner: compact ? LabRadius.field : LabRadius.card)
        // The smallest window has no room for the button: the card itself is pressed.
        .contentShape(Rectangle())
        .onTapGesture { if compact { press(card) } }
        .accessibilityElement(children: .contain)
        .accessibilityAction { press(card) }
    }

    @ViewBuilder private func cardButton(_ card: LabLaptopCard) -> some View {
        switch card.action {
        case .none: EmptyView()
        case .book: Button(bookWord) { press(card) }.buttonStyle(.labPill(.white, .small))
        case .start: Button("Start") { press(card) }.buttonStyle(.labPill(.white, .small))
        case .open: Button("Open") { press(card) }.buttonStyle(.labPill(.white, .small))
        }
    }

    private func press(_ card: LabLaptopCard) {
        switch card.action {
        case .none: break
        case .book: actions.book(card.id)
        case .start: actions.start(card.machine)
        case .open: if let machine = card.machine { actions.openMachine(machine) }
        }
    }

    // MARK: Also on this Mac

    @ViewBuilder private func also(compact: Bool) -> some View {
        if values.thisMac != nil || !values.paired.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Rectangle().fill(LabColor.line).frame(height: 1)
                HStack(spacing: 12) {
                    if !compact { Text("Also on this Mac").font(.lab(.small, .semibold)).foregroundStyle(LabColor.muted).padding(.trailing, 4) }
                    minis
                    Spacer(minLength: 0)
                }
            }
            .padding(.top, compact ? 12 : 18)
        }
    }

    private var minis: some View {
        // Many paired laptops scroll sideways.
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(values.paired) { mini($0, symbol: nil) }
                if let mac = values.thisMac { mini(mac, symbol: "laptopcomputer") }
            }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func mini(_ mini: LabMiniValues, symbol: String?) -> some View {
        HStack(spacing: 12) {
            ZStack {
                LabColor.surface
                if symbol == nil, let picture = actions.picture(mini.id) { picture }
                else { Image(systemName: symbol ?? "laptopcomputer").labIcon(16) }
            }
            .frame(width: 64, height: 42).clipShape(Capsule()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(mini.name).font(.lab(.small, .semibold)).lineLimit(1)
                Text(mini.line).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
            }
            Button(mini.action) { actions.openMini(mini.id) }.buttonStyle(.labPill(.white, .small)).unavailable(because: mini.why)
        }
        .padding(.leading, 8).padding(.trailing, 6).frame(height: 56)
        .labCard(corner: 28)
        .labContextMenu(name: mini.name) { actions.miniMenu(mini.id) }
        .accessibilityElement(children: .contain)
    }
}

// MARK: Parts

struct LabLaptopDot: View {
    let dot: LabLaptopCard.Dot
    var body: some View {
        Circle().fill(dot == .free ? LabColor.live : dot == .busy ? LabColor.timeDot : dot == .warning ? LabColor.amber : LabColor.muted)
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

struct LabLaptopBadge: View {
    let dot: LabLaptopCard.Dot
    let words: String
    var body: some View {
        HStack(spacing: 6) {
            LabLaptopDot(dot: dot)
            Text(words).font(.lab(.caption, .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
    }
}

/// Where there is no picture.
struct LabStill: View {
    let symbol: String
    let words: String
    var fill: Color = LabColor.quietDeep

    var body: some View {
        ZStack {
            fill
            VStack(spacing: 10) {
                Image(systemName: symbol).labIcon(28, .light).accessibilityHidden(true)
                if !words.isEmpty { Text(words).font(.lab(.small, .medium)).multilineTextAlignment(.center) }
            }
            .foregroundStyle(LabColor.muted)
            .padding(12)
        }
    }
}

/// A screen drawn in the signed-out picture: a window with some lines.
struct LabScreenDrawing: View {
    var flip = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LabColor.quiet)
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(flip ? LabColor.sage : LabColor.stageDark).padding(8)
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: geo.size.height * 0.05) {
                    HStack(spacing: 6) { ForEach(0..<3, id: \.self) { _ in Circle().fill(LabColor.quietDeep).frame(width: 8, height: 8) } }
                    ForEach([0.5, 0.75, 0.62], id: \.self) { w in
                        Capsule().fill(LabColor.quiet).frame(width: geo.size.width * 0.8 * w, height: geo.size.height * 0.06)
                    }
                    HStack(spacing: 10) {
                        ForEach([LabColor.sage, LabColor.oat, LabColor.wheat], id: \.self) { c in
                            RoundedRectangle(cornerRadius: 8).fill(c)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: 10))
                .padding(geo.size.width * 0.09)
            }
        }
    }
}

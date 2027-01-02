//
//  LabLaptopsPage.swift
//
//  Today (docs/specs/lab-admin.md LA13, LA14), with what the website's page has, in the app's own look: for somebody with
//  bookings their cards, all their bookings and their recordings; for the owner and admins their running sessions, who has
//  booked today and their recordings; for somebody without a role the lab's laptops to ask for. This Mac and paired
//  laptops are not here: they are in the account menu. It draws values and calls actions; `LabLaptopsView` binds them.
//
import SwiftUI

/// A running session, or a booking somebody has today.
struct LabTodayRow: Equatable, Identifiable {
    var id: String
    var name: String
    var line: String
}

struct LabNamedLab: Equatable, Identifiable {
    var id: String
    var name: String
}

/// Who has booked today in a lab I look after; nil rows: could not be read.
struct LabBookedSection: Equatable, Identifiable {
    var id: String
    var title: String
    var rows: [LabTodayRow]?
}

/// My bookings in one lab; nil: could not be read.
struct LabBookingsSection: Equatable, Identifiable {
    var id: String
    var title: String
    var bookings: [LabMyBooking]?
}

struct LabLaptopsValues {
    var screen: LabLaptopsScreen
    var labName = ""
    /// "Saturday 2 January"
    var date = ""
    var cards: [LabTodayCard] = []
    var nothing = ""
    /// For somebody without a role: what waits or was declined.
    var bookings: [LabMyBooking] = []
    var lists: [LabBookingsSection] = []
    var recordings: [LabRecordingCard] = []
    /// The lab's laptops, for somebody who may ask for them.
    var laptops: [LabOrgLaptop] = []
    /// My running sessions, for the owner and admins.
    var running: [LabTodayRow] = []
    var booked: [LabBookedSection] = []
    /// "Nothing booked today", when I book somewhere and have no laptop today.
    var showLead = false
    /// The labs I can book in now.
    var askable: [LabNamedLab] = []
    var leaves: [LabNamedLab] = []
    var offers: [LabOffer] = []
    var signingIn = false
    var signInProblem: String?
    var notice: String?
    var now: Double = 0
}

struct LabLaptopsActions {
    var signIn: () -> Void = {}
    /// The laptop to choose in the form, or none.
    var ask: (String?) -> Void = { _ in }
    /// The laptop to have chosen.
    var start: (LabTodayCard) -> Void = { _ in }
    var lookAgain: () -> Void = {}
    var openSystemSettings: () -> Void = {}
    var openMachine: (String) -> Void = { _ in }
    var cancelCard: (LabTodayCard) -> Void = { _ in }
    var cancelBooking: (LabMyBooking) -> Void = { _ in }
    var askIn: (String) -> Void = { _ in }
    var openLaptops: (String) -> Void = { _ in }
    var openRecording: (String) -> Void = { _ in }
    var allRecordings: () -> Void = {}
    var appearRecording: (String) -> Void = { _ in }
    var leave: (String) -> Void = { _ in }
    var retry: () -> Void = {}
    var accept: (String) -> Void = { _ in }
    var refuse: (String) -> Void = { _ in }
    var hoverNotice: (Bool) -> Void = { _ in }
    var dismissNotice: () -> Void = {}
}

struct LabLaptopsPage: View {
    let values: LabLaptopsValues
    var actions = LabLaptopsActions()
    static let wide: CGFloat = 1120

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
                .padding(.bottom, 24)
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
            .onHover(perform: actions.hoverNotice)
        }
    }

    @ViewBuilder private func content(compact: Bool, height: CGFloat) -> some View {
        switch values.screen {
        case .signedOut: signedOut(compact: compact)
        case .loading: waitingCard(height: height) { ProgressView().controlSize(.large); Text("Loading your lab\u{2026}").foregroundStyle(LabColor.muted) }
        case .problem(let words):
            heading("Today", values.date, compact: compact)
            waitingCard(height: height) {
                circle("wifi.exclamationmark")
                Text(words).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button("Try again", action: actions.retry).buttonStyle(.labPill(.main))
            }
        case .noLab:
            heading("Today", values.date, compact: compact)
            waitingCard(height: height) {
                circle("laptopcomputer")
                Text("There is no lab yet.").labHeading(.sheet)
            }
        case .noAccess: noAccess(compact: compact)
        case .host, .admin: today(compact: compact)
        }
    }

    private func heading(_ title: String, _ sub: String, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.lab(size: compact ? 24 : 30, .semibold)).tracking(-0.8).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !sub.isEmpty { Text(sub).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.top, compact ? 0 : 8).padding(.bottom, compact ? 12 : 18)
    }

    private func section(_ title: String, link: String? = nil, top: CGFloat = 28, press: @escaping () -> Void = {}) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).labHeading(.section).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let link { Button(link, action: press).buttonStyle(.plain).labLink() }
        }
        .padding(.horizontal, 2).padding(.top, top).padding(.bottom, 12)
    }

    private var box: some View {
        Image(systemName: "laptopcomputer").labIcon(18)
            .frame(width: 44, height: 44).background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
            .accessibilityHidden(true)
    }

    private func tag(_ words: String, _ dot: LabDot) -> some View { LabLaptopBadge(dot: dot, words: words) }

    private func row<A: View>(_ name: String, _ line: String, tag: (String, LabDot)? = nil, boxed: Bool = true,
                              @ViewBuilder _ acts: () -> A) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                if boxed { box }
                named(name, line).frame(minWidth: 220, maxWidth: 420, alignment: .leading)
                if let tag { self.tag(tag.0, tag.1).frame(maxWidth: 320, alignment: .leading) }
                Spacer(minLength: 8)
                acts()
            }
            // A narrow window: the tag goes under the name.
            HStack(spacing: 16) {
                if boxed { box }
                VStack(alignment: .leading, spacing: 6) {
                    named(name, line)
                    if let tag { self.tag(tag.0, tag.1) }
                }
                Spacer(minLength: 8)
                acts()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .labCard()
        .accessibilityElement(children: .contain)
    }

    private func named(_ name: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.lab(.heading, .semibold)).lineLimit(1).truncationMode(.middle).help(name)
            if !line.isEmpty { Text(line).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// My running session, as the website lists it above everything.
    @ViewBuilder private var liveNow: some View {
        if !values.running.isEmpty {
            section("Live now", top: 0)
            VStack(spacing: 10) {
                ForEach(values.running) { session in
                    row(session.name, session.line, tag: ("You host", .free), boxed: false) {
                        Button("Open") { actions.openMachine(session.id) }.buttonStyle(.labPill(.white, .small))
                            .accessibilityLabel("Open \(session.name)")
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    // MARK: Today, every lab on one page (the website's order)

    @ViewBuilder private func today(compact: Bool) -> some View {
        heading("Today", values.date, compact: compact)
        liveNow
        if values.showLead { lead }
        if !values.cards.isEmpty {
            VStack(spacing: 10) {
                ForEach(values.cards) { card in
                    row(card.name, card.line, tag: (card.tag, card.dot)) { button(card) }
                }
            }
            // A small link on the right, as on the website.
            if !values.askable.isEmpty {
                HStack(spacing: 16) {
                    Spacer()
                    ForEach(values.askable) { lab in
                        Button(values.askable.count > 1 ? "Book a laptop in \(lab.name)" : "Book a laptop") { actions.askIn(lab.id) }
                            .buttonStyle(.plain).labLink()
                    }
                }
                .padding(.top, 12).padding(.horizontal, 12)
            }
        }
        ForEach(values.booked) { lab in
            HStack {
                Text(lab.title).labHeading(.section).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("Open laptops") { actions.openLaptops(lab.id) }.buttonStyle(.labPill(.quiet, .small))
            }
            .padding(.horizontal, 2).padding(.top, 28).padding(.bottom, 12)
            if let booked = lab.rows {
                if booked.isEmpty {
                    Text("Nobody has booked a laptop today.").foregroundStyle(LabColor.muted).padding(.horizontal, 2)
                } else {
                    VStack(spacing: 8) {
                        ForEach(booked) { booking in row(booking.name, booking.line) { EmptyView() } }
                    }
                }
            } else {
                Text("Couldn\u{2019}t read today\u{2019}s bookings.").foregroundStyle(LabColor.muted).padding(.horizontal, 2)
            }
        }
        ForEach(values.lists) { list in
            section(list.title)
            if let bookings = list.bookings {
                VStack(spacing: 8) {
                    ForEach(bookings) { booking in
                        row(booking.names, [booking.when, booking.scheduledBy].filter { !$0.isEmpty }.joined(separator: "\n"),
                            tag: (booking.tag, booking.dot), boxed: false) {
                            if booking.canCancel {
                                Button("Cancel") { actions.cancelBooking(booking) }.buttonStyle(.labPill(.white, .small))
                                    .accessibilityLabel("Cancel \(booking.names), \(booking.when)")
                            }
                        }
                    }
                }
            } else {
                Text("Couldn\u{2019}t read your bookings.").foregroundStyle(LabColor.muted).padding(.horizontal, 2)
            }
        }
        recordings(compact: compact)
        if !values.leaves.isEmpty {
            HStack(spacing: 16) {
                ForEach(values.leaves) { lab in Button("Leave \(lab.name)") { actions.leave(lab.id) }.buttonStyle(.plain).labLink() }
            }
            .frame(maxWidth: .infinity).padding(.top, 28)
        }
    }

    private func askButtons(_ kind: LabPillStyle.Kind) -> some View {
        ForEach(values.askable) { lab in
            Button { actions.askIn(lab.id) } label: {
                LabIconLabel(title: values.askable.count > 1 ? "Book a laptop in \(lab.name)" : "Book a laptop", symbol: "calendar")
            }
            .buttonStyle(.labPill(kind))
        }
    }

    @ViewBuilder private func button(_ card: LabTodayCard) -> some View {
        switch card.action {
        case .none: EmptyView()
        case .start:
            if card.fix == .lookAgain {
                Button("Try again", action: actions.lookAgain).buttonStyle(.labPill(.white))
            } else if card.fix == .systemSettings {
                Button("Open System Settings", action: actions.openSystemSettings).buttonStyle(.labPill(.white))
            }
            Button { actions.start(card) } label: { LabIconLabel(title: "Start session", symbol: "play") }
                .buttonStyle(.labPill(.main)).unavailable(because: card.why).help(card.why ?? "Start a session")
            // A booking running now can be cancelled too; after Start session, as on the website.
            Button("Cancel booking") { actions.cancelCard(card) }.buttonStyle(.labPill(.white))
        case .cancel:
            Button("Cancel booking") { actions.cancelCard(card) }.buttonStyle(.labPill(.white))
        }
    }

    private var lead: some View {
        let none = values.askable.isEmpty
        let words = VStack(alignment: .leading, spacing: 6) {
            Text("Nothing booked today").font(.lab(size: 24, .semibold)).tracking(-0.7).accessibilityAddTraits(.isHeader)
            Text(none ? "There are no laptops to ask for yet." : values.nothing).foregroundStyle(LabColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Two labs' buttons with their names do not fit beside the words in a narrow window.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                words
                Spacer(minLength: 12)
                HStack(spacing: 8) { askButtons(.main) }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 16) {
                words
                HStack(spacing: 8) { askButtons(.main) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 32).padding(.vertical, 28)
        .labCard(corner: LabRadius.panel)
    }

    // MARK: Recordings

    @ViewBuilder private func recordings(compact: Bool) -> some View {
        section("My recordings", link: values.recordings.isEmpty ? nil : "All recordings", press: actions.allRecordings)
        if values.recordings.isEmpty {
            Text("Recordings of your sessions show here.").foregroundStyle(LabColor.muted).padding(.horizontal, 2)
        } else {
            let columns = compact ? 3 : 4
            HStack(alignment: .top, spacing: compact ? 12 : 16) {
                ForEach(values.recordings.prefix(columns)) { card in
                    LabRecordingCardView(card: card, narrow: compact, open: { actions.openRecording(card.id) },
                                         upload: { actions.openRecording(card.id) })
                        .frame(maxWidth: .infinity)
                        .onAppear { actions.appearRecording(card.id) }
                }
                ForEach(0..<max(0, columns - values.recordings.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
        }
    }

    // MARK: Somebody without a role

    @ViewBuilder private func noAccess(compact: Bool) -> some View {
        let n = values.laptops.count
        HStack(alignment: .bottom, spacing: 12) {
            heading(values.labName, n == 0 ? "No laptops yet." : "\(n) \(n == 1 ? "laptop" : "laptops"). Pick one, or ask for several at once.", compact: compact)
            Spacer(minLength: 8)
            if n > 0 {
                Button("Ask to use laptops") { actions.ask(nil) }.buttonStyle(.labPill(.main)).padding(.bottom, compact ? 12 : 18)
            }
        }
        VStack(spacing: 8) {
            ForEach(values.bookings) { request in
                row(request.asked ? "Waiting for an answer" : "Declined", "\(request.names), \(request.when)", boxed: false) {
                    if request.asked {
                        Button("Cancel request") { actions.cancelBooking(request) }.buttonStyle(.labPill(.white, .small))
                    }
                }
            }
            ForEach(values.laptops) { laptop in
                let state: (String, LabDot) = laptop.state == .free ? ("Free now", .free) : laptop.state == .inUse ? ("In use", .busy) : ("Not ready", .away)
                row(laptop.name, [laptop.kind, LabLaptopsRules.freeLine(laptop, now: values.now)].joined(separator: " \u{00B7} "), tag: state) {
                    Button("Ask to use") { actions.ask(laptop.laptop) }.buttonStyle(.labPill(.white, .small))
                        .accessibilityLabel("Ask to use \(laptop.name)")
                }
            }
        }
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

}

// MARK: Parts

struct LabLaptopDot: View {
    let dot: LabDot
    var body: some View {
        Circle().fill(dot == .free ? LabColor.live : dot == .busy ? LabColor.timeDot : dot == .warning ? LabColor.amber : LabColor.muted)
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

struct LabLaptopBadge: View {
    let dot: LabDot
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

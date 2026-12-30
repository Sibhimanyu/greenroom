//
//  InvitePages.swift
//  Greenroom Rooms
//
//  Add people by role: one page per role, the same parts in the same order. The email field, the other way in if
//  the role has one, a line of what happens, and who is invited in that role.
//

import SwiftUI

/// The email field and Send invite, which is there once something is typed.
private struct InviteByEmail: View {
    let draft: String
    let draftVersion: Int
    let problem: String?
    let taken: [String]
    let typed: (String) -> Void
    let invite: (String) -> Void
    @State private var email: String

    init(draft: String, draftVersion: Int, problem: String?, taken: [String], typed: @escaping (String) -> Void,
         invite: @escaping (String) -> Void) {
        self.draft = draft
        self.draftVersion = draftVersion
        self.problem = problem
        self.taken = taken
        self.typed = typed
        self.invite = invite
        _email = State(initialValue: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoomsPeopleField(placeholder: RoomHelperRules.placeholder, text: $email, exclude: taken) { invite(email) }
            if let problem {
                InviteWords(problem, Brand.red).padding(.top, RoomsSpace.x2)
            }
            if !email.trimmingCharacters(in: .whitespaces).isEmpty {
                MainButton(RoomHelperRules.sendTitle, fillsWidth: true) { invite(email) }
                    .padding(.top, RoomsSpace.x3)
            }
        }
        .onChange(of: email) { _, now in typed(now) }
        .onChange(of: draftVersion) { _, _ in email = draft }
    }
}

private struct InviteWords: View {
    let text: String
    let colour: Color

    init(_ text: String, _ colour: Color) {
        self.text = text
        self.colour = colour
    }

    var body: some View {
        Text(text).font(.rooms(.small)).foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Who is invited in this role.
private struct InvitedList: View {
    let rows: [RoomInvitedRow]
    let actions: RoomActions

    var body: some View {
        if !rows.isEmpty {
            PanelGroup(RoomHelperRules.invitedHeader)
            ForEach(rows) { InvitedRow(row: $0, actions: actions) }
        }
    }
}

/// The other way in: the code to type and where, Copy link, and the code to scan.
private struct CodeWay: View {
    /// The six digits and the line under them; nil for a link alone.
    let typed: (code: String, line: String)?
    /// The room\u{2019}s own link as read, which is what Copy link gives.
    var own: String? = nil
    let link: String
    let copied: Bool
    /// nil: the panel is too short for the code to scan.
    let codeSide: CGFloat?
    let copy: () -> Void

    var body: some View {
        if let typed {
            Text(typed.code).font(.rooms(.displayShort, .semibold))
                .textSelection(.enabled)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .padding(.vertical, RoomsSpace.x4)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
                .padding(.top, RoomsSpace.x3)
                .accessibilityLabel("Code \(typed.code)")
            InviteWords(typed.line, Brand.ink2).padding(.top, RoomsSpace.x2)
        }
        if let own {
            Text(own).font(.rooms(.body, .semibold)).textSelection(.enabled)
                .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
                .frame(maxWidth: .infinity)
                .padding(.top, RoomsSpace.x5)
                .accessibilityLabel("Room link \(own)")
        }
        QuietButton(copied ? RoomHelperRules.copied : RoomHelperRules.copyLink, fillsWidth: true, action: copy)
            .padding(.top, RoomsSpace.x3)
        if let codeSide {
            RoomsCodeImage(link: link, side: codeSide)
                .padding(RoomsSpace.x2)
                .background(Brand.paper, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
                .frame(maxWidth: .infinity)
                .padding(.top, RoomsSpace.x3)
        }
    }
}

/// A participant or a presenter: by email, by the link, or by the code to scan. A presenter has a code to type too.
struct LinkInvitePage: View {
    let role: RoomRole
    let link: String
    let copied: Bool
    let mail: RoomGuestMailPage
    /// The presenter's code and where it is typed.
    var typed: (code: String, address: String)? = nil
    /// Whose own link it can be: a participant\u{2019}s page.
    var room: SavedRoom? = nil
    /// nil: the panel is too short for the code to scan.
    let codeSide: CGFloat?
    let actions: RoomActions
    @Environment(\.roomNames) private var names
    /// Its link is being named: the page is about that alone, then comes back.
    @State private var naming = false

    var body: some View {
        if let room, let names, naming, let page = names.page(room.id), page.isOpen {
            VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                RoomLinkNamePart(room: room.id)
                if !page.changing {
                    QuietButton(RoomLinkName.keep, fillsWidth: true) { names.leave(room.id); naming = false }
                }
            }
            .onChange(of: room.simpleLink) { _, _ in naming = false }
        } else {
            invite
        }
    }

    /// Under the code to scan, where "New code" is on a helper\u{2019}s page.
    @ViewBuilder private var nameIt: some View {
        if let room, let names {
            RoomsLinkButton(room.simpleLink == nil ? RoomLinkName.choose : RoomLinkName.change) {
                if room.simpleLink != nil { names.change(room.id) }
                naming = true
            }
            .frame(maxWidth: .infinity)
            .padding(.top, RoomsSpace.x2)
        }
    }

    private var invite: some View {
        VStack(alignment: .leading, spacing: 0) {
            InviteByEmail(draft: mail.draft, draftVersion: mail.draftVersion, problem: mail.problem, taken: mail.taken,
                          typed: role == .presenter ? actions.presenterTyped : actions.guestTyped,
                          invite: role == .presenter ? actions.presenterInvite : actions.guestInvite)
            CodeWay(typed: typed.map { ($0.code, RoomGuestMailRules.presentLine(address: $0.address, code: $0.code)) },
                    own: room?.simpleLink.map { RoomLinkName.brief($0) }, link: link, copied: copied, codeSide: codeSide,
                    copy: role == .presenter ? actions.copyLaptopCode : actions.copyLink)
            nameIt
            InviteWords(role.happens, Brand.muted).padding(.top, RoomsSpace.x3)
            if role == .presenter { InviteWords(RoomHelperRules.presenterLasts, Brand.muted).padding(.top, RoomsSpace.x2) }
            InvitedList(rows: mail.rows, actions: actions)
        }
    }
}

/// The presenter's page, once there is a code; before that, why not.
struct PresenterPage: View {
    let state: RoomInvite
    let mail: RoomGuestMailPage
    let codeSide: CGFloat?
    let actions: RoomActions
    /// Something wrong that leaves the code standing.
    var warning: String? = nil
    @State private var copied = false

    var body: some View {
        switch state {
        case .code(let code, let address):
            if let warning { said(warning) }
            LinkInvitePage(role: .presenter, link: RoomGuestMailRules.presentLink(address: address, code: code), copied: copied,
                           mail: mail, typed: (code, address), codeSide: codeSide, actions: copying)
        case .signedOut(let why):
            said(why)
            MainButton("Sign in", fillsWidth: true, action: actions.signIn)
        case .failed(let why):
            said(why)
            MainButton("Try again", fillsWidth: true, action: actions.retryServices)
        case .later(let why):
            said(why)
        case .preparing:
            GettingCode(again: actions.retryServices)
        }
    }

    /// "Copied" is this page\u{2019}s own to say.
    private var copying: RoomActions {
        var a = actions
        let copy = actions.copyLaptopCode
        a.copyLaptopCode = { copy(); copied = true }
        return a
    }

    private func said(_ words: String) -> some View {
        Text(words).font(.rooms(.body)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, RoomsSpace.x3)
    }
}

/// The code, or a link, is on its way. After a while it says so, with Try again: a wait never stands there for ever.
struct GettingCode: View {
    var what = "code"
    let again: () -> Void
    @State private var late = false
    @State private var tries = 0

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            HStack(spacing: RoomsSpace.x2) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(RoomHelperRules.getting(what, late: late))
                    .font(.rooms(.body)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if late { QuietButton("Try again", fillsWidth: true) { again(); tries += 1 } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, RoomsSpace.x3)
        .task(id: tries) {
            late = false
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { late = true }
        }
    }
}

/// A moderator or an operator: by email, or by the room\u{2019}s helper code, which needs no account.
struct HelpInvitePage: View {
    let role: RoomRole
    let page: RoomHelperPage
    /// nil: the panel is too short for the code to scan.
    let codeSide: CGFloat?
    let actions: RoomActions
    /// The link that was copied: the two pages have their own.
    @State private var copied: String?

    private var rows: [RoomInvitedRow] { page.rows.filter { $0.role == role } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if role == .operatorRole, let taken = page.runTaken {
                InviteWords(taken, Brand.ink2).padding(.top, RoomsSpace.x3)
            } else {
                // The code first: it needs no address, and an email box above it hid it in a short window.
                codePlace
                // While the old code still works, that line takes this one\u{2019}s place: Copy link stays in the
                // smallest window without scrolling.
                if page.code?.changing != true { InviteWords(role.happens, Brand.muted).padding(.top, RoomsSpace.x3) }
                InviteByEmail(draft: page.draft, draftVersion: page.draftVersion, problem: page.problem,
                              taken: page.taken, typed: actions.helperTyped, invite: actions.sendInvite)
                    .padding(.top, RoomsSpace.x5)
            }
            InvitedList(rows: rows, actions: actions)
            if !rows.isEmpty {
                InviteWords(RoomHelperRules.inviteLasts, Brand.muted).padding(.top, RoomsSpace.x2)
            }
            if let removed = page.code?.removed, !removed.isEmpty { takenOut(removed) }
        }
        // The code is fetched only once a page that shows it is up.
        .onAppear { actions.helperCodeWanted() }
    }

    @ViewBuilder private var codePlace: some View {
        if let code = page.code {
            byCode(code)
        } else {
            switch RoomHelperCodeRules.gap(why: page.codeMissing) {
            case .getting: GettingCode(again: actions.helperCodeRetry)
            case .failed(let why):
                InviteWords(why, Brand.ink2).padding(.top, RoomsSpace.x3)
                QuietButton("Try again", fillsWidth: true, action: actions.helperCodeRetry).padding(.top, RoomsSpace.x2)
            case .said(let why): InviteWords(why, Brand.ink2).padding(.top, RoomsSpace.x3)
            }
        }
    }

    @ViewBuilder private func byCode(_ code: RoomHelperCode) -> some View {
        let link = code.link(for: role)
        // Above the code it is about, where a short window still shows it.
        if code.changing { InviteWords(RoomHelperCodeRules.oldCodeStillWorks, Brand.ink2).padding(.top, RoomsSpace.x3) }
        CodeWay(typed: (code.code, RoomHelperCodeRules.line(address: code.address)), link: link,
                copied: copied == link, codeSide: codeSide) {
            actions.helperCodeCopy(link)
            copied = link
        }
        RoomsLinkButton(RoomHelperCodeRules.newCode, action: actions.helperNewCode)
            .frame(maxWidth: .infinity)
            .padding(.top, RoomsSpace.x2)
    }

    @ViewBuilder private func takenOut(_ people: [RoomHelperBarred]) -> some View {
        PanelGroup(RoomHelperCodeRules.removedHeader)
        ForEach(people) { one in
            VStack(alignment: .leading, spacing: 0) {
                Text(one.who).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                RoomsLinkButton(RoomHelperCodeRules.letBack) { actions.helperLetBack(one.person) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, RoomsSpace.x2)
        }
    }
}

/// One invited person, on its role\u{2019}s page and in People.
struct InvitedRow: View {
    let row: RoomInvitedRow
    let actions: RoomActions

    var body: some View {
        HStack(spacing: RoomsSpace.x1) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.who).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                Text(row.can).font(.rooms(.small)).foregroundStyle(Brand.muted)
                Text(row.status).font(.rooms(.small))
                    .foregroundStyle(row.status == RoomHelperRules.notEmailed ? Brand.amber : Brand.muted)
                if let note = row.note {
                    Text(note).font(.rooms(.small)).foregroundStyle(Brand.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if row.canCopy || row.offersSendAgain {
                    HStack(spacing: RoomsSpace.x3) {
                        if row.canCopy {
                            RoomsLinkButton(row.copied ? RoomHelperRules.copied : RoomHelperRules.copyLink) {
                                actions.helperCopyLink(row.id)
                            }
                        }
                        if row.offersSendAgain {
                            RoomsLinkButton(RoomHelperRules.entryTitle(.sendAgain)) { actions.helperSendAgain(row.id) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            if !row.menu.isEmpty {
                RoomsMenuButton(name: "More for \(row.who)", rows: menu) {
                    RoomsIcon(RoomsSymbol.more).frame(width: 30, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(row.who)")
            }
        }
        .padding(.vertical, RoomsSpace.x2)
        .roomsContextMenu(name: "More for \(row.who)", rows: menu)
    }

    private func menu() -> [RoomsMenuRow] {
        row.menu.map { entry in
            RoomsMenuRow(title: RoomHelperRules.entryTitle(entry), unavailable: entry == .letRun ? row.runTaken : nil) {
                switch entry {
                case .sendAgain: actions.helperSendAgain(row.id)
                case .copyLink: actions.helperCopyLink(row.id)
                case .letRun: actions.helperChange(row.id, true)
                case .onlyQuestions: actions.helperChange(row.id, false)
                case .withdraw, .remove: actions.helperWithdraw(row.id)
                }
            }
        }
    }
}

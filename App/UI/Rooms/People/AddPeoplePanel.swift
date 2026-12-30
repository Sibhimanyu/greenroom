//
//  AddPeoplePanel.swift
//  Greenroom Rooms
//
//  Add people asks who, by role: participant, presenter, moderator, operator. Each opens a page of its own with
//  Back (People/InvitePages). A phone in this room is added from a participant\u{2019}s page, or from the Camera menu.
//

import SwiftUI

struct AddPeoplePanel: View {
    let model: RoomModel
    let add: RoomAddState
    let actions: RoomActions

    var body: some View {
        RoomSidePanel(title: title, onBack: add.panel == .choose ? nil : { actions.openAdd(.choose) },
                      escapes: model.countdown == nil, onClose: actions.closeAdd) {
            GeometryReader { space in
                PanelPage {
                    // The smallest window: a smaller code to scan, and none where it would push the rest off.
                    let side: CGFloat = space.size.height < 480 ? 112 : 160
                    switch add.panel {
                    case .choose: who(short: space.size.height < 480)
                    case .participant:
                        participant(codeSide: side,
                                    short: space.size.height < (add.guestMail.rows.isEmpty ? 420 : 560))
                    case .presenter:
                        PresenterPage(state: add.presenter, mail: add.presenterMail,
                                      codeSide: space.size.height < (add.presenterMail.rows.isEmpty ? 560 : 700) ? nil : side,
                                      actions: actions, warning: add.presenterWarning)
                    case .moderator, .operatorRole:
                        let role: RoomRole = add.panel == .moderator ? .moderator : .operatorRole
                        let listed = add.helper.rows.contains { $0.role == role }
                        helping(role, codeSide: space.size.height < (listed ? 700 : 560) ? nil : side)
                    }
                } footer: {
                    EmptyView()
                }
            }
        }
    }

    private var title: String {
        guard add.panel == .participant else { return add.panel.title }
        switch add.guest {
        case .gettingLink, .ready, .failed: return add.panel.title
        case .needsAccount:
            if add.guestNeedsSignIn { return add.guestWasSignedIn ? "Sign in again" : "Sign in first" }
            return "To invite people"
        }
    }

    // MARK: Who

    /// `short`: the smallest window, where the rows close up so that all four roles show.
    private func who(short: Bool) -> some View {
        VStack(spacing: short ? 4 : RoomsSpace.x2) {
            // What can't be added now is not offered.
            ForEach(offered, id: \.self) { panel in
                if let role = panel.role {
                    // With both places taken it still opens: its page says why, and lists who to withdraw.
                    choice(symbol(role), role.added, (role == .operatorRole ? add.helper.runTaken : nil) ?? role.line,
                           short: short) { actions.openAdd(panel) }
                }
            }
        }
        .padding(.top, short ? 0 : RoomsSpace.x2)
    }

    private var offered: [RoomAddPanel] {
        var list: [RoomAddPanel] = []
        if add.guestBlocked == nil { list.append(.participant) }
        list.append(.presenter)
        list.append(.moderator)
        list.append(.operatorRole)
        return list
    }

    private func symbol(_ role: RoomRole) -> String {
        switch role {
        case .participant: return RoomsSymbol.person
        case .presenter: return RoomsSymbol.laptop
        case .moderator: return RoomsSymbol.chat
        case .operatorRole: return RoomsSymbol.settings
        }
    }

    private func choice(_ symbol: String, _ title: String, _ detail: String, short: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                RoomsIcon(symbol).symbolRenderingMode(.monochrome)
                    .frame(width: 42, height: 42)
                    .background(Brand.quiet, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink)
                    Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, RoomsSpace.x4)
            .padding(.vertical, short ? 3 : 10)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: A participant

    @ViewBuilder private func participant(codeSide: CGFloat, short: Bool) -> some View {
        switch add.guest {
        case .needsAccount:
            page(needsAccountWords) {
                MainButton(add.guestNeedsSignIn ? "Sign in" : "Connect your Zoom account", fillsWidth: true,
                           spoken: add.guestNeedsSignIn ? "Sign in" : "Connect your Zoom account", action: actions.connectZoom)
                QuietButton(RoomPrompt.cancel, fillsWidth: true, action: actions.closeAdd)
            }
        case .gettingLink:
            VStack(spacing: 0) {
                codeFrame(codeSide) { RoomsCodePlaceholder().padding(RoomsSpace.x2) }
                GettingCode(what: "link", again: actions.retryGuest)
            }
        case .failed(let why):
            page(why) {
                if add.guestAccountRanOut {
                    // Trying again alone can't mend an account that has run out.
                    MainButton("Connect your Zoom account", fillsWidth: true, action: actions.connectZoom)
                    QuietButton("Try again", fillsWidth: true, action: actions.retryGuest)
                } else {
                    MainButton("Try again", fillsWidth: true, action: actions.retryGuest)
                }
            }
        case .ready(let link, let copied):
            LinkInvitePage(role: .participant, link: link, copied: copied, mail: add.guestMail, room: model.room,
                           codeSide: short ? nil : codeSide, actions: actions)
        }
    }

    private var needsAccountWords: String {
        if add.guestNeedsSignIn {
            return add.guestWasSignedIn ? "You\u{2019}re signed out of Greenroom. Sign in again to invite participants."
                : "Sign in to Greenroom to invite participants. You do this once, in your browser."
        }
        return add.guestAccountRanOut ? RoomGuestLink.accountRanOut
            : "So people can join from anywhere. You do this once, in your browser."
    }

    private func codeFrame<Inside: View>(_ side: CGFloat, @ViewBuilder inside: () -> Inside) -> some View {
        inside()
            .frame(width: side, height: side)
            .padding(RoomsSpace.x2)
            .background(Brand.paper, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            .frame(maxWidth: .infinity)
            .padding(.vertical, RoomsSpace.x2)
    }

    // MARK: A moderator or an operator

    @ViewBuilder private func helping(_ role: RoomRole, codeSide: CGFloat?) -> some View {
        if let why = add.helper.signedOut {
            page(why) { MainButton("Sign in", fillsWidth: true, action: actions.signIn) }
        } else {
            HelpInvitePage(role: role, page: add.helper, codeSide: codeSide, actions: actions)
        }
    }

    // MARK: Parts

    private func line(_ text: String) -> some View {
        Text(text).font(.rooms(.body)).foregroundStyle(Brand.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, RoomsSpace.x3)
    }

    /// One line and its one button.
    private func page<Actions: View>(_ words: String, @ViewBuilder button: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x4) {
            line(words)
            button()
        }
    }
}

/// The real link as a code, drawn by the app's own code maker.
struct RoomsCodeImage: View {
    let link: String
    let side: CGFloat

    var body: some View {
        if let image = QRCodeImage.make(link) {
            Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                .frame(width: side, height: side)
                .accessibilityLabel("Code of the link, to scan with a phone")
        }
    }
}

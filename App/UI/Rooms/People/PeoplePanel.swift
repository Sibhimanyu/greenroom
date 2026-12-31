//
//  PeoplePanel.swift
//  Greenroom Rooms
//
//  The room's side panel: People, Chat, Questions and Feedback as tabs that appear when in use, and Add people
//  in their place while it is open. Draws `RoomModel`, calls `RoomActions`.
//

import SwiftUI

/// The card beside the picture; fills the frame it is given. Honey to add or answer someone, sand otherwise.
struct PeoplePanel: View {
    let model: RoomModel
    let actions: RoomActions

    var body: some View {
        switch model.card {
        case .add:
            if let add = model.add { AddPeoplePanel(model: model, add: add, actions: actions) }
        case .knock:
            RoomSidePanel(title: RoomPanel.door.title, escapes: escapes, onClose: actions.closeDoor) {
                if let several = RoomLetAll.list(model.knocks) {
                    page {
                        DoorList(knocks: several, letIn: actions.letIn, notNow: actions.notNow, letAll: actions.letAllIn,
                                 fromNowOn: actions.fromNowOn(model), startsOpen: true, maxHeight: 360)
                        RoomDoorOthers(knocks: model.knocks, actions: actions)
                    }
                } else if let knock = model.knocks.first {
                    // The first that fits the panel's height; if neither does, who it is scrolls above the answers.
                    ViewThatFits(in: .vertical) {
                        door(knock, tight: false)
                        door(knock, tight: true)
                        PanelPage {
                            KnockCard(knock: knock, others: model.knocks.count - 1, actions: actions, tight: true, part: .who)
                        } footer: {
                            PanelFooter {
                                KnockCard(knock: knock, others: model.knocks.count - 1, actions: actions, tight: true,
                                          part: .answers)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        case .recordings, .saved, .recordingView:
            EmptyView()   // RoomsScreen draws these (After/, Recording/)
        case .person:
            if let person = model.openPerson { PersonCard(person: person, actions: actions) }
        case .recording:
            RoomRecordingCard(model: model, actions: actions)
        case .audience:
            DisplaysPanel(model: model, actions: actions)
        case .reactions:
            RoomSidePanel(title: RoomPanel.reactions.title, note: model.reactionsNote, noteIsQuiet: true, popOut: popOut(.reactions),
                          escapes: escapes, onClose: actions.closeCard) {
                RoomReactionsTab(model: model, actions: actions)
            }
        case .questions:
            RoomSidePanel(title: RoomPanel.questions.title, popOut: popOut(.questions), escapes: escapes,
                          onClose: actions.closeCard) {
                QuestionsTab(model: model, actions: actions)
            }
        case .people, nil:
            let shown = model.shownTab
            RoomSidePanel(title: shown.title, tabs: tabs, chosen: shown, onChoose: actions.chooseTab,
                          popOut: popOut(shown.panel), extra: shown == .people ? galleryButton : nil, escapes: escapes, onClose: actions.closeCard) {
                switch shown {
                case .chat: ChatTab(model: model, actions: actions)
                case .feedback: FeedbackTab(model: model, actions: actions)
                // The list stays while the faces are out: it is where people are acted on.
                case .people, .questions: PeopleTab(model: model, actions: actions)
                }
            }
        }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        PanelPage(content: content) { EmptyView() }
    }

    /// One person at the door, laid out as the scrolling page lays it, at its own height.
    private func door(_ knock: RoomKnock, tight: Bool) -> some View {
        KnockCard(knock: knock, others: model.knocks.count - 1, actions: actions, tight: tight)
            .lineSpacing(2.5)
            .padding(.horizontal, 14)
            .padding(.top, RoomsSpace.x1)
            .padding(.bottom, RoomsSpace.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The grid button of the Participants panel.
    private var galleryButton: RoomPanelExtra? {
        model.offersGallery ? RoomPanelExtra(icon: RoomsSymbol.gallery, name: RoomPanel.gallery.title, key: .gallery) {
            actions.toggleWindow(.gallery, in: model)
        } : nil
    }
    /// The countdown\u{2019}s Cancel has Escape while it runs.
    private var escapes: Bool { model.countdown == nil }
    /// Questions has a card of its own.
    private var tabs: [RoomTab] { model.tabs.filter { $0 != .questions } }

    private func popOut(_ panel: RoomPanel) -> RoomPanelPopOut {
        RoomPanelPopOut { actions.popOut(panel) }
    }
}

/// A popped-out panel: its header, then what it shows beside the picture.
struct RoomPanelWindowPage: View {
    let panel: RoomPanel
    let model: RoomModel
    let actions: RoomActions
    @Environment(\.roomsSeen) private var seen

    /// Their card, in the People window only, and never while the window is shown to everyone.
    private var card: RoomPerson? { panel == .people && !isShown ? model.openPerson : nil }
    private var isShown: Bool { seen?.look.out == true }

    var body: some View {
        Group {
            if let card { PersonCard(person: card, actions: actions) } else { page }
        }
        // An open card goes back to the list, and stays there afterwards.
        .onChange(of: isShown) { _, shown in if shown && model.openPerson != nil { actions.closePerson() } }
        .padding(.horizontal, RoomsSpace.x1)
        .padding(.bottom, RoomsSpace.x2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsGround(Brand.quiet)
        .environment(\.roomsOnCard, true)
    }

    private var page: some View {
        VStack(spacing: 0) {
            RoomWindowHeader(title: panel.title, note: panel == .people ? "\(model.counted.count)" : panel == .reactions ? model.reactionsNote : nil,
                             putBack: { actions.putBack(panel) },
                             close: { actions.closeWindow(panel, in: model) },
                             accessory: panel == .people && model.offersGallery ? AnyView(
                                RoomPanelButton(icon: RoomsSymbol.gallery, name: RoomPanel.gallery.title, key: .gallery) {
                                    actions.toggleWindow(.gallery, in: model)
                                }) : nil)
                // With the page's own x1: the same edge as the chat and people windows.
                .padding(.horizontal, 14)
            switch panel {
            case .questions: QuestionsTab(model: model, actions: actions)
            case .reactions: RoomReactionsTab(model: model, actions: actions)
            case .feedback: FeedbackTab(model: model, actions: actions)
            case .people:
                PeopleTab(model: isShown ? RoomSeenRules.listForEveryone(model) : model,
                          actions: actions, opensCards: !isShown)
            default: DisplaysPanel(model: model, actions: actions, inWindow: true)
            }
        }
    }
}

/// The part of the panel that scrolls, with what stays along its bottom.
struct PanelPage<Content: View, Footer: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.roomsFitWindow) private var fit
    @State private var wanted: CGFloat = 0
    @State private var given: CGFloat = 0

    private func report() {
        if wanted > 0 && given > 0 { fit?(wanted - given) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) { content }
                    // The mockups' looser lines.
                    .lineSpacing(2.5)
                    .padding(.horizontal, 14)
                    .padding(.top, RoomsSpace.x1)
                    .padding(.bottom, RoomsSpace.x2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { wanted = $0; report() }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { given = $0; report() }
            // More under the foot: a line says the page scrolls there, so its last words don\u{2019}t look cut off.
            if wanted > given + 1 && Footer.self != EmptyView.self { Rectangle().fill(Brand.line).frame(height: 1).accessibilityHidden(true) }
            footer
        }
        .frame(maxHeight: .infinity)
    }
}

/// The footer's place: nothing gets a footer's padding when there is none.
struct PanelFooter<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 14)
    }
}

/// The list itself: the side panel\u{2019}s, the Participants window\u{2019}s and a private display\u{2019}s.
struct PeopleTab: View {
    let model: RoomModel
    let actions: RoomActions
    var opensCards = true

    var body: some View {
        PanelPage {
            if !model.knocks.isEmpty {
                PanelGroup("At the door")
                ForEach(model.knocks) { knock in
                    if let helper = knock.helper {
                        HelperAskRow(knock: knock, helper: helper, actions: actions)
                            .padding(.horizontal, 2)
                            .padding(.vertical, RoomsSpace.x2)
                    } else {
                        RoomKnockRow(name: knock.name, font: .rooms(.body, .semibold),
                                 letIn: { actions.letIn(knock.id) }, notNow: { actions.notNow(knock.id) })
                            .padding(.horizontal, 2)
                    }
                }
            }
            RoomsLazyRows {
                ForEach(model.listed) {
                    PersonRow(person: $0, actions: actions, opensCard: opensCards,
                              emoji: model.inSight.contains($0.id) ? nil : $0.reaction)
                }
            }
            if model.nobodyHasJoined && model.joinLink != nil {
                RoomsBox(title: "Nobody has joined yet.") {
                    QuietButton(model.linkCopied ? "Copied" : "Copy link", size: .small, action: actions.copyLink)
                }
                .padding(.top, RoomsSpace.x2)
            }
            if !model.waiting.isEmpty {
                PanelGroup("Waiting")
                ForEach(model.waiting) { person in
                    HStack(spacing: RoomsSpace.x2) {
                        Text(person.name).lineLimit(1).foregroundStyle(Brand.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        QuietButton("Let in", size: .small, spoken: "Let \(person.name) in") { actions.letIn(person.id) }
                        QuietButton("Turn away", size: .small, spoken: "Turn \(person.name) away") { actions.turnAway(person.id) }
                    }
                    .padding(.horizontal, 2)
                    .frame(minHeight: 40)
                }
            }
            if model.audienceCount > 0 {
                PanelGroup("Audience")
                AudienceRow(count: model.audienceCount)
            }
            if !model.team.isEmpty {
                PanelGroup("Team")
                RoomsLazyRows {
                    ForEach(model.team) { PersonRow(person: $0, actions: actions, opensCard: opensCards) }
                }
            }
            if !model.invited.isEmpty {
                PanelGroup(RoomHelperRules.invitedHeader)
                ForEach(model.invited) { InvitedRow(row: $0, actions: actions) }
            }
        } footer: {
            PanelFooter { PeopleFooter(model: model, actions: actions) }
        }
    }
}

/// Under the list: that people come straight in, so it is never forgotten, and the panel\u{2019}s menu that turns it on.
private struct PeopleFooter: View {
    let model: RoomModel
    let actions: RoomActions

    private var on: Bool { model.room.autoAdmit == true }

    var body: some View {
        VStack(spacing: RoomsSpace.x2) {
            if model.locked {
                HStack(spacing: RoomsSpace.x2) {
                    line(RoomSecurityWords.locked(waiting: model.waitingOutside))
                    QuietButton("Unlock", size: .small, spoken: "Unlock the room") { actions.setLocked(false) }
                }
            } else if on {
                HStack(spacing: RoomsSpace.x2) {
                    line(RoomSetupRules.comeStraightIn)
                    QuietButton("Turn off", size: .small, spoken: "Stop letting people in automatically") {
                        actions.chooseAutoAdmit(false)
                    }
                }
            }
            // The panel\u{2019}s menu, beside what it changes or beside Mute everyone.
            HStack(spacing: RoomsSpace.x2) {
                if model.offersMuteEveryone { muteEveryone }
                else { line(model.locked || on ? "" : RoomSetupRules.youLetIn) }
                RoomsMenuButton(name: "More for Participants", rows: { rows }) {
                    RoomsIcon(RoomsSymbol.more).frame(width: 30, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("More for Participants")
            }
        }
    }

    private var muteEveryone: some View {
        QuietButton("Mute everyone", size: .small, fillsWidth: true, action: actions.muteEveryone)
    }

    private func line(_ words: String) -> some View {
        Text(words).font(.rooms(.small, .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rows: [RoomsMenuRow] {
        var rows = [RoomsMenuRow(id: "autoAdmit", title: RoomSetupRules.autoAdmitSwitch, isOn: on) { actions.chooseAutoAdmit(!on) }]
        if model.offersSecurity {
            rows.append(RoomsMenuRow(id: "lock", title: RoomSecurityWords.lock, isOn: model.locked) {
                actions.setLocked(!model.locked)
            })
            rows.append(RoomsMenuRow(id: "onlyYouShare", title: RoomSecurityWords.onlyYou, isOn: model.onlyYouShare) {
                actions.setOnlyYouShare(!model.onlyYouShare)
            })
        }
        return rows
    }
}

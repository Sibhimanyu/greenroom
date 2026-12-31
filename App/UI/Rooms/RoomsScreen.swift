//
//  RoomsScreen.swift
//  Greenroom Rooms
//
//  The page the store says, put together from the five folders. No engine here, so Rooms Sample compiles it
//  as it is; the app's root (RoomsRoot) adds only its window.
//

import SwiftUI

struct RoomsScreen<Store: RoomStore>: View {
    @ObservedObject var store: Store
    /// The gear: the Settings page. nil keeps the store's own press (Rooms Sample).
    var showSettings: (() -> Void)? = nil
    /// The Settings page; sample values until the live root gives the real one.
    var settings: () -> AnyView = { AnyView(RoomsSettingsSample()) }
    /// The live picture; the sample drawing until the live store gives the real one.
    var picture: (RoomModel) -> AnyView = { AnyView(SamplePicture(model: $0)) }
    /// The layout editor\u{2019}s canvas for the open room; nil draws its sample tiles.
    var draftCanvas: (() -> AnyView)? = nil

    private var actions: RoomActions {
        var actions = store.actions
        if let showSettings { actions.showSettings = showSettings }
        return actions
    }

    /// Send or a delete question, over whatever page is up.
    private var cardUp: Bool { store.send != nil || store.youtubeCard != nil || store.deleteQuestion != nil || store.report != nil || adopting != nil }
    /// Asked on Recordings alone.
    private var adopting: RoomAdoption? { store.page == .recordings ? store.adoption : nil }
    /// The room's own sheet. The laptop's card is beside the picture and blocks nothing.
    private var sheetUp: Bool { store.current.map { $0.sheet != nil } ?? false }

    var body: some View {
        page
            .modifier(RoomLayoutEditorHost(door: store.layoutDoor, page: store.page, open: store.current?.room.id,
                                           settingsOf: store.list.settingsOf?.room.id, covered: sheetUp, actions: actions,
                                           canvas: draftCanvas))
            // "Describe it", under the door and the questions, which stay seen.
            .modifier(RoomBuilderHost(settings: [store.list.settingsOf, store.current?.settingsPage].compactMap { $0 },
                                      open: store.current?.room.id, actions: actions,
                                      door: store.layoutDoor, covered: sheetUp))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .doorCorner(store.current?.doorNotice(on: store.page), actions: actions,
                        several: RoomLetAll.list(store.current?.knocks ?? []), all: store.current?.knocks ?? [],
                        scrolls: store.page != .watch, behind: cardUp || sheetUp)
            .roomsGround()
            .roomsBase()
            // Night 1: under a question or a sheet, nothing presses, types or speaks.
            .roomsBehind(cardUp || store.pastQuestions != nil)
            // Step 20 C: a message came, wherever in the room you are. In the room one line at a time: the pill waits.
            .overlay(alignment: .top) {
                if let model = store.current, [.room, .roomSettings].contains(store.page),
                   model.showsChatPill(inRoom: store.page == .room), RoomNotice.current(model) == nil {
                    RoomChatPill(panel: model.chatPanel) { actions.chatOpenNews(); actions.chooseTab(.chat) }
                        .padding(.top, 80)
                        .roomsBehind(cardUp || sheetUp)
                }
            }
            // On the other pages the take and the message sit in the title bar's row, never on the page.
            .overlay(alignment: .top) {
                if let model = store.current, [.watch, .settings, .recordings].contains(store.page) {
                    RoomElsewhereRow(model: model, page: store.page, actions: actions)
                        .roomsBehind(cardUp || sheetUp)
                }
            }
            .overlay {
                if let send = store.send {
                    RoomSendCard(send: send, questionUp: store.deleteQuestion != nil, actions: actions)
                        .roomsBehind(store.deleteQuestion != nil)
                }
            }
            .overlay {
                if let report = store.report { RoomReportCard(report: report, actions: actions) }
                else if let adopting, store.send == nil, store.deleteQuestion == nil {
                    RoomAdoptCard(adoption: adopting, actions: actions)
                }
            }
            .overlay {
                if let card = store.youtubeCard {
                    RoomYouTubeCardView(card: card, questionUp: store.deleteQuestion != nil, actions: actions)
                        .id(card.id)
                        .roomsBehind(store.deleteQuestion != nil)
                }
            }
            .overlay {
                if let chooser = store.current?.windowChooser { WindowChooser(chooser: chooser, actions: actions) }
            }
            // "Past questions", as the list\u{2019}s settings panel is: the page waits behind, and a press there closes.
            .overlay(alignment: .trailing) {
                if let past = store.pastQuestions {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.28).contentShape(Rectangle()).onTapGesture(perform: actions.closePastQuestions)
                            .accessibilityHidden(true)
                        PastQuestionsPanel(page: past, actions: actions, questionUp: store.deleteQuestion != nil)
                            .frame(width: RoomsLayout.panelMax)
                            .padding(RoomsSpace.x4)
                    }
                    .roomsBehind(store.deleteQuestion != nil)
                }
            }
            // What was just said, where neither the room\u{2019}s line nor the list is seen.
            .overlay(alignment: .bottom) {
                if store.deleteQuestion == nil,
                   let toast = RoomListToast.elsewhere(page: store.page, sending: store.send != nil || store.youtubeCard != nil,
                                                       room: store.current?.toast, list: store.list.message) {
                    RoomsToast(toast: toast, press: actions.toastButton, close: actions.dismissMessage)
                        .id(toast.id)
                        .padding(.horizontal, RoomsLayout.pageEdge)
                        .padding(.bottom, 24)
                }
            }
            .overlay {
                if let question = store.deleteQuestion { DeleteSheet(question: question, actions: actions) }
            }
            // A new screen's question, on every page and over every card. The folded bar has its own.
            // Night 5, hands: under a delete question, Send or a sheet the screen's question waits, and comes after.
            // Behind the door, "Share your screen?" and the count down too (`RoomAskingRules`).
            .screenQuestion(RoomScreenFeed.pageAsks(store.page.rawValue) && !cardUp && !sheetUp && store.pastQuestions == nil
                                && store.current?.showsScreenQuestion(on: store.page) == true
                                ? store.current : nil,
                            actions: actions, inRoom: store.page == .room || store.page == .roomSettings, escapes: true)
            .roomsMenuHost()
            .onChange(of: store.page) { _, _ in RoomsMenus.shared.close() }
            .onChange(of: cardUp || sheetUp) { _, up in if up { RoomsMenus.shared.close() } }
            .roomsNews(store.current, sendProblem: store.send?.problem)
            .roomsAnimation(store.page)
    }

    @ViewBuilder private var page: some View {
        switch (store.page, store.current) {
        case (.recordings, _):
            RecordingsPage(recordings: store.recordings, actions: actions, isRead: store.recordingsAreRead,
                               away: store.recordingsAway)
        case let (.room, model?):
            room(model)
                .roomsBehind(sheetUp)
                .overlay { RoomOverlays(model: model, actions: actions) }
        case (.watch, _):
            if let watch = store.watch {
                RoomWatchPage(watch: watch, questionUp: cardUp, actions: actions)
            } else {
                RecordingsPage(recordings: store.recordings, actions: actions, isRead: store.recordingsAreRead,
                               away: store.recordingsAway)
            }
        case let (.roomSettings, model?):
            // The room as it is, with its settings as the card beside the picture.
            room(model, settingsCard: true)
                .roomsBehind(sheetUp)
                .overlay { RoomOverlays(model: model, actions: actions) }
        case (.settings, _):
            settings()
        case let (.folded, model?):
            ZStack(alignment: .bottom) {
                // What others see behind the folded bar.
                SampleSlide()
                SharingBar(model: model, actions: actions, picture: picture(model)).padding(.bottom, 26)
            }
        default:
            RoomsListView(list: store.list, actions: actions)
                // Under the panel the list takes no press, key or VoiceOver.
                .roomsBehind(store.list.settingsOf != nil)
                // A room's settings before it is opened: the same panel, beside the list.
                .overlay(alignment: .trailing) {
                    if let settings = store.list.settingsOf {
                        // The list waits behind, as under the phone\u{2019}s sheet: a press there closes.
                        ZStack(alignment: .trailing) {
                            Color.black.opacity(0.28).contentShape(Rectangle()).onTapGesture(perform: actions.setup.close)
                                .accessibilityHidden(true)
                            RoomSettingsView(page: settings, actions: actions, part: store.list.settingsPart,
                                             onClose: actions.setup.close)
                                .id(settings.room.id)
                                .frame(width: RoomsLayout.panelMax)
                                .padding(RoomsSpace.x4)
                        }
                    }
                }
        }
    }

    @ViewBuilder private func card(_ model: RoomModel) -> some View {
        switch model.card {
        case .recordings: RoomRecordingsCard(recordings: store.roomRecordings, actions: actions,
                                               isRead: store.recordingsAreRead,
                                               away: store.recordingsAway)
        case .saved: if let saved = model.justSaved { SavedCard(saved: saved, actions: actions) }
        case .recordingView:
            RoomRecordingPanel(model: model, actions: actions) {
                // The recorded picture: the model that records your view draws it.
                var recorded = model
                recorded.separate = nil
                recorded.callVideo = false
                recorded.recordedPicture = true
                return picture(recorded)
            }
        default: PeoplePanel(model: model, actions: actions)
        }
    }

    private func room(_ model: RoomModel, settingsCard: Bool = false) -> some View {
        let shown = settingsCard ? model.withSettingsCard : model
        // The count down that shows the take (day 22): a guest\u{2019}s late video does not lie over it.
        var live = model
        var recorded = model
        if model.countsDownToAnotherPicture {
            live.callVideo = false
            recorded.separate = nil
            recorded.callVideo = false
            recorded.recordedPicture = true
        }
        let willRecord = model.countsDownToAnotherPicture ? AnyView(picture(recorded)) : nil
        return RoomView(model: shown, actions: actions,
                 picture: { picture(live) },
                 card: {
                     if settingsCard && (shown.card == .people || shown.card == .questions) {
                         RoomSettingsView(page: model.settingsPage, actions: actions, asked: model.setupAsk,
                                          onClose: actions.showRoom)
                     } else {
                         card(shown)
                     }
                 },
                 bar: {
                     RoomControls(model: model, actions: actions,
                                  startMenu: [RoomBarControl.mic, .camera, .share, .record].first { "\($0)" == model.sample.openBarMenu })
                 },
                 willRecord: willRecord)
    }
}

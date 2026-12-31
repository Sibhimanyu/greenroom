//
//  RoomLiveChoices.swift
//  Greenroom Rooms
//
//  What a press on the live page offers: a screen\u{2019}s layouts, on the one grid of tiles, and every word said so far to
//  edit. A press and a sentence are the same change.
//

import SwiftUI

/// The card over the page: one short task, so it has a close only.
struct RoomLiveCard<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Brand.sheetScrim.opacity(0.5).contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: RoomsSpace.x4) {
                HStack {
                    Text(title).font(.rooms(.large, .semibold))
                    Spacer()
                    Button(action: close) { RoomsIcon("xmark").frame(width: 36, height: 36) }
                        .buttonStyle(RoomsHoverStyle(corner: 18))
                        .accessibilityLabel("Close")
                }
                content()
            }
            .padding(RoomsSpace.x6)
            .frame(width: 560)
            .roomsPanel()
            .shadow(color: Brand.shadow, radius: 30, y: 16)
        }
    }
}

struct RoomLiveChoices: View {
    let screen: RoomLiveScreen
    @ObservedObject var model: RoomLiveModel
    let close: () -> Void

    private var setup: RoomSetup { model.state.now.room.setup ?? RoomSetup() }
    private var shown: [RoomLayoutRole] { (model.state.screens[screen] ?? []).compactMap(\.known) }

    var body: some View {
        RoomLiveCard(title: model.state.titles[screen] ?? screen.title, close: close) {
            switch screen {
            case .recording: recording
            case .audience: parts([.screen, .chat, .everyone, .list, .question, .code])
            case .display, .display2, .display3, .display4: pieces
            case .laptop: Text("The audience screen goes on a presenter\u{2019}s laptop when one that can joins.")
                    .font(.rooms(.body)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
            }
            QuietButton(screen == .recording ? RoomRecordingViewRules.backToSame : "Remove this screen", size: .small) {
                if screen == .recording { model.press(changes: [.separateRecording(false)]) } else { model.press([.hide(screen)]) }
                close()
            }
        }
    }

    private var recording: some View {
        let own = setup.ownLayouts
        let cards = RoomRecordingViewRules.cards(screen: true) + RoomRecordingViewRules.soloCards() + own.map { RoomRecordingViewRules.card($0) }
        return RoomsTileGrid(tiles: cards.map { card in
            RoomLayoutTiles.tile(card, chosen: setup.separateRecording && setup.recordingLayout == card.mode) {
                model.press(changes: [.separateRecording(true), .recordingLayout(card.mode)])
                close()
            }
        }, columns: 4)
    }

    private func parts(_ roles: [RoomLayoutRole]) -> some View {
        RoomsTileGrid(tiles: roles.map { role in
            let on = shown.contains(role)
            let title = RoomSpokenDraft.partTitle(role, on: screen, among: model.state.screens[screen] ?? [])
            return RoomsTile(id: role.rawValue, title: title, chosen: on,
                             drawing: AnyView(ZStack { RoomLiveStage.fill(role) })) {
                model.press([on ? .take(screen, role) : .put(screen, role)])
            }
        }, columns: 4)
    }

    private var pieces: some View {
        let on = shown
        return RoomsTileGrid(tiles: SecondPiece.allCases.map { piece in
            let role = RoomMineLayouts.role(piece), has = on.contains(role)
            return RoomsTile(id: piece.rawValue, title: RoomSetupRules.title(piece), chosen: has,
                             drawing: AnyView(RoomScreenDrawing(second: [piece]))) {
                model.press([has ? .take(screen, role) : .put(screen, role)])
            }
        }, columns: 3)
    }
}

/// Every word said, to read and to change.
struct RoomLiveAllWords: View {
    @State private var text: String
    let keep: (String) -> Void
    let close: () -> Void

    init(_ text: String, keep: @escaping (String) -> Void, close: @escaping () -> Void) {
        _text = State(initialValue: text)
        self.keep = keep
        self.close = close
    }

    var body: some View {
        RoomLiveCard(title: "Everything you said", close: close) {
            TextEditor(text: $text)
                .font(.rooms(.input))
                .scrollContentBackground(.hidden)
                .padding(RoomsSpace.x3)
                .frame(height: 180)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
            MainButton("Use these words") { keep(text); close() }
        }
    }
}

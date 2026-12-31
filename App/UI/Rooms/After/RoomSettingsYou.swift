//
//  RoomSettingsYou.swift
//  Greenroom Rooms
//
//  Room settings\u{2019} "Camera, microphone and look": one row for each question, its answer on it, and the
//  backgrounds as small pictures.
//

import SwiftUI

extension RoomSettingsView {
    @ViewBuilder var you: some View {
        let rows = RoomSetupRules.youRows(page)
        let questions = rows.filter { $0 != .background }
        if !questions.isEmpty {
            white {
                ForEach(Array(questions.enumerated()), id: \.offset) { index, row in
                    if index > 0 { divider }
                    question(row)
                }
            }
        }
        heading("Background").id(Self.backgroundMark)
        backgroundTiles
    }

    @ViewBuilder private func question(_ row: RoomYouRow) -> some View {
        switch row {
        case .camera:
            RoomsPickRow(question: "Camera",
                         answer: RoomSetupRules.deviceAnswer(page.room.cameraUID, page.cameras, away: page.awayPhones),
                         height: Self.pickHeight) {
                deviceRows(page.cameras, chosen: page.room.cameraUID, choose: actions.setup.camera) + [phoneRow]
            }
            .modifier(RoomsRowHover(fill: Brand.quiet))
        case .secondCamera:
            let second = page.secondCamera
            RoomsPickRow(question: RoomSecondCameraRules.heading,
                         answer: second.waiting ?? second.choices.first { $0.isChosen }?.name ?? RoomSecondCameraRules.off,
                         height: Self.pickHeight) {
                secondRows
            }
            .modifier(RoomsRowHover(fill: Brand.quiet))
        case .callView:
            VStack(alignment: .leading, spacing: RoomsSpace.x1) {
                Text(RoomCallCameras.heading).font(.rooms(.body, .semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 6)
                RoomsSegments(items: RoomCallCameras.allCases.map { call in
                    .init(title: call == .corner ? "Corner" : call == .firstOnly ? "First only" : call.title,
                          isChosen: page.secondCamera.call == call,
                          drawing: AnyView(RoomsCallDrawing(call: call))) { actions.setup.callCameras(call) }
                }, fills: true)
            }
            .padding(.horizontal, RoomsSpace.x2)
            .padding(.vertical, RoomsSpace.x2)
        case .mic:
            RoomsPickRow(question: "Microphone",
                         answer: RoomSetupRules.deviceAnswer(page.room.micUID, page.mics, away: []),
                         height: Self.pickHeight) {
                deviceRows(page.mics, chosen: page.room.micUID, macs: true, choose: actions.setup.mic)
            }
            .modifier(RoomsRowHover(fill: Brand.quiet))
        case .speaker:
            RoomsPickRow(question: "Speaker",
                         answer: RoomSetupRules.deviceAnswer(page.room.speakerUID, page.speakers, away: []),
                         height: Self.pickHeight) {
                deviceRows(page.speakers, chosen: page.room.speakerUID, macs: true, choose: actions.setup.speaker)
            }
            .modifier(RoomsRowHover(fill: Brand.quiet))
        case .alsoRecord:
            RoomsPickRow(question: "Also record", answer: RoomSetupRules.alsoRecordAnswer(page.extraMics),
                         height: Self.pickHeight) {
                page.extraMics.map { mic in
                    // Stays up while you tick.
                    RoomsMenuRow(id: mic.id, title: mic.name, isChosen: mic.isChosen, stays: true) {
                        actions.setup.extraMic(mic.id, !mic.isChosen)
                    }
                }
            }
            .modifier(RoomsRowHover(fill: Brand.quiet))
        case .background:
            EmptyView()
        }
    }

    private func deviceRows(_ list: [RoomDeviceChoice], chosen: String?, macs: Bool = false,
                            choose: @escaping (String?) -> Void) -> [RoomsMenuRow] {
        var rows = [RoomsMenuRow(title: RoomSetupRules.same, isChosen: chosen == nil) { choose(nil) }]
        if macs { rows.append(RoomsMenuRow(title: RoomSetupRules.macs, isChosen: chosen == "") { choose("") }) }
        return rows + list.map { device in
            RoomsMenuRow(title: device.name, isChosen: chosen == device.id) { choose(device.id) }
        }
    }

    private var phoneRow: RoomsMenuRow {
        RoomsMenuRow(title: RoomSecondCameraRules.phone, startsGroup: true, action: actions.addPhone)
    }

    private var secondRows: [RoomsMenuRow] {
        let second = page.secondCamera
        var rows = [RoomsMenuRow(title: RoomSecondCameraRules.off, isChosen: second.chosen == nil) {
            actions.setup.secondCamera(nil)
        }]
        rows += second.choices.map { camera in
            RoomsMenuRow(title: camera.name, isChosen: camera.isChosen) { actions.setup.secondCamera(camera.id) }
        }
        // Away: kept and ticked, with nothing to press it for.
        if let waiting = second.waiting { rows.append(RoomsMenuRow(title: waiting, isChosen: true) {}) }
        return rows + [phoneRow]
    }

    // MARK: Backgrounds

    private var backgroundTiles: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            RoomsTileGrid(tiles: backgrounds, columns: 4)
            if let pictureNote {
                Text(pictureNote).font(.rooms(.small)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { files, _ in
            guard let file = files.first(where: \.isFileURL) else { return false }
            actions.pictures.drop(file, .behindMe, false) { pictureNote = $0 }
            return true
        }
    }

    /// None, Blur, the built-in pictures, your own, the room\u{2019}s, then Add.
    private var backgrounds: [RoomsTile] {
        let chosen = RoomSetupRules.backgroundChosen(page.background)
        var tiles = RoomSetupRules.backgrounds(page).map { choice in
            RoomsTile(id: choice.id, title: choice.name, chosen: chosen == choice.id,
                      drawing: AnyView(RoomsBackgroundDrawing(id: choice.id))) { actions.setup.background(choice.id) }
        }
        tiles += page.pictures.enumerated().map { index, picture in
            let name = RoomPictureRules.name(index)
            return RoomsTile(id: picture.id, title: name,
                             chosen: page.background.kind == "image"
                                && page.background.picture == RoomPictureRules.key(picture.id),
                             drawing: AnyView(RoomsPictureDrawing(url: picture.url)),
                             press: {
                                 pictureNote = nil
                                 actions.pictures.pick(picture.id, .behindMe, false)
                             },
                             remove: { actions.pictures.remove(picture.id) })
        }
        tiles.append(RoomsTile(id: "add", title: RoomPictureRules.add,
                               drawing: AnyView(RoomsSymbolDrawing(icon: RoomsSymbol.plus))) {
            actions.pictures.add(.behindMe, false) { pictureNote = $0 }
        })
        return tiles
    }
}

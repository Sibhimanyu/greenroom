//
//  RoomPictureMenu.swift
//  Greenroom Rooms
//
//  "Participants see" (day 29, `RoomPictureLayout`): what the screens show of it and its page in the Share menu.
//  Two choices, each with a small true drawing, and under One picture its layout. Plain values.
//

import CoreGraphics
import Foundation

struct RoomPeopleSeeShown: Equatable {
    var onePicture = false
    /// Nil: the recording\u{2019}s.
    var layout: String? = nil
    /// The room\u{2019}s own layouts, all of them; `made` are the ones listed here.
    var own: [RoomOwnLayout] = []
    /// The call takes your video small now.
    var blurry = false
    /// What the recording shows where it has a layout of its own. Nil: your view.
    var recording: RoomRecordingMode? = nil

    var made: [RoomOwnLayout] { own.filter { $0.forPicture == true } }
    var line: String { RoomPictureLayout.line(onePicture: onePicture, layout: layout, own: own) }
    /// A word that names nothing any more is "Same as recording", which is what is sent.
    var chosen: String? { RoomPictureLayout.layout(layout, own: own) == nil ? nil : layout }
}

enum RoomPictureDrawings {
    /// A share with your camera as its own tile, above it.
    static let screenAndCamera = [
        RoomRecordingViewRules.Tile(rect: CGRect(x: 0.03, y: 0.32, width: 0.94, height: 0.62), isScreen: true),
        RoomRecordingViewRules.Tile(rect: CGRect(x: 0.72, y: 0.06, width: 0.25, height: 0.22), tint: .honey),
    ]

    /// One layout as a drawing. Nil word: the recording\u{2019}s.
    static func tiles(_ word: String?, see: RoomPeopleSeeShown) -> [RoomRecordingViewRules.Tile] {
        if let layout = RoomPictureLayout.layout(word, own: see.own) { return edged(RoomRecordingViewRules.card(layout).tiles) }
        if case .own(let id) = see.recording, let layout = see.own.first(where: { $0.id == id }) {
            return RoomRecordingViewRules.card(layout).tiles
        }
        let ready = RoomRecordingViewRules.cards(screen: true) + RoomRecordingViewRules.soloCards()
        return ready.first { $0.mode == see.recording }?.tiles
            // Your view, with a screen: it and you beside it.
            ?? RoomRecordingViewRules.card(RoomPictureLayout.Preset.beside.layout).tiles
    }

    /// A screen that fills the picture is drawn a little inside it: white on a white card had no edge.
    private static func edged(_ tiles: [RoomRecordingViewRules.Tile]) -> [RoomRecordingViewRules.Tile] {
        tiles.map { tile in
            guard tile.isScreen, tile.rect.width >= 0.99, tile.rect.height >= 0.99 else { return tile }
            var out = tile
            out.rect = tile.rect.insetBy(dx: 0.05, dy: 0.08)
            return out
        }
    }
}

extension RoomBarMenus {
    static let editLayout = "Edit layout"

    /// The row in the Share menu, and its page. Nothing until somebody can see it.
    /// The row\u{2019}s page, for whoever opens the menu on it.
    static let peopleSeePage = "peopleSee"

    static func peopleSee(_ model: RoomModel, _ actions: RoomActions) -> [RoomBarMenuEntry] {
        guard let see = model.peopleSee else { return [] }
        return [RoomBarMenuEntry(title: RoomPictureLayout.heading, startsGroup: true, deviceID: peopleSeePage,
                                 answer: see.onePicture ? RoomPictureLayout.onePicture : RoomPictureLayout.screenAndCamera,
                                 choices: { peopleSeeChoices(model, see, actions) })]
    }

    static func peopleSeeChoices(_ model: RoomModel, _ see: RoomPeopleSeeShown, _ actions: RoomActions) -> [RoomBarMenuEntry] {
        var rows = [RoomBarMenuEntry(title: "", deviceID: "see", segments: [
            RoomBarMenuSegment(id: "screen", title: RoomPictureLayout.screenAndCamera, isChosen: !see.onePicture,
                               tiles: RoomPictureDrawings.screenAndCamera, action: { actions.chooseOnePicture(false) }),
            RoomBarMenuSegment(id: "one", title: RoomPictureLayout.onePicture, isChosen: see.onePicture,
                               tiles: RoomPictureDrawings.tiles(see.chosen, see: see),
                               action: { actions.chooseOnePicture(true) }),
        ])]
        if see.blurry {
            rows.append(RoomBarMenuEntry(title: RoomPictureLayout.blurryTitle, deviceID: "blurry",
                                         unavailable: RoomPictureLayout.blurryLine))
        }
        // Under whatever is there, with One picture on or not.
        let reset = actions.layoutReset(model.room.setup).map {
            RoomBarMenuEntry(title: RoomLayoutReset.title, startsGroup: true, action: $0, deviceID: "layout:reset")
        }
        guard see.onePicture else { return rows + [reset].compactMap { $0 } }
        let chosen = see.chosen
        func row(_ word: String?, _ title: String) -> RoomBarMenuEntry {
            RoomBarMenuEntry(title: title, isChosen: chosen == word, action: { actions.choosePictureLayout(word) },
                             deviceID: "layout:\(word ?? RoomPictureLayout.sameWord)", stays: true,
                             tiles: RoomPictureDrawings.tiles(word, see: see))
        }
        var layouts = [row(nil, RoomPictureLayout.same)]
        layouts += RoomPictureLayout.Preset.listed(chosen: chosen).map { row($0.rawValue, $0.title) }
        layouts += see.made.map { row(RoomPictureLayout.word(own: $0.id), $0.name) }
        layouts[0].startsGroup = true
        layouts[0].heading = RoomPictureLayout.layoutHeading
        rows += layouts
        rows.append(RoomBarMenuEntry(title: RoomOwnRules.make, startsGroup: true,
                                     action: { actions.editLayout(editRequest(.picture(chosen), model, see)) },
                                     deviceID: "layout:make"))
        if let chosen {
            let ask: RoomLayoutAsk = see.own.first { RoomPictureLayout.word(own: $0.id) == chosen }
                .map(RoomLayoutAsk.edit) ?? .picture(chosen)
            rows.append(RoomBarMenuEntry(title: editLayout, action: { actions.editLayout(editRequest(ask, model, see)) },
                                         deviceID: "layout:edit"))
        }
        return rows + [reset].compactMap { $0 }
    }

    private static func editRequest(_ ask: RoomLayoutAsk, _ model: RoomModel, _ see: RoomPeopleSeeShown) -> RoomLayoutEditRequest {
        .make(ask, room: model.room.id, own: see.own, screen: true, others: 1, place: .participants,
              secondCamera: model.secondCamera.isThere, pictures: model.audience?.pictures ?? [])
    }
}

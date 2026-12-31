//
//  RoomWebCatalogueTests.swift
//
//  The web\u{2019}s words and choices for a room, made from the Mac\u{2019}s own rules into
//  server/short-link/site/rooms/catalogue.json. Fails when that file is out of date;
//  GREENROOM_WRITE_CATALOGUE=1 writes it.
//

import XCTest

final class RoomWebCatalogueTests: XCTestCase {
    private typealias O = [String: RoomJSON]

    private func parts(_ tiles: [RoomRecordingViewRules.Tile]) -> RoomJSON {
        func at(_ v: CGFloat) -> RoomJSON { .number((Double(v) * 10_000).rounded() / 10_000) }
        return .list(tiles.map { tile in
            var o: O = ["x": at(tile.rect.minX), "y": at(tile.rect.minY), "w": at(tile.rect.width), "h": at(tile.rect.height)]
            if tile.isScreen { o["kind"] = .string("screen") }
            if tile.isAuto { o["kind"] = .string("auto") }
            return .object(o)
        })
    }

    private func choice(_ value: RoomJSON, _ title: String, _ extra: O = [:]) -> RoomJSON {
        .object(extra.merging(["value": value, "title": .string(title)]) { $1 })
    }

    private func row(_ field: RoomWebCard.Field, _ title: String, _ kind: String, _ extra: O = [:]) -> RoomJSON {
        .object(extra.merging(["field": .string(field.rawValue), "title": .string(title), "kind": .string(kind)]) { $1 })
    }

    private func only(_ field: RoomWebCard.Field, _ value: Bool = true) -> RoomJSON {
        .object(["field": .string(field.rawValue), "is": .bool(value)])
    }

    private func flag(_ field: RoomWebCard.Field, _ title: String, line: String? = nil, offLine: String? = nil,
                      only: RoomJSON? = nil) -> RoomJSON {
        var extra: O = ["default": .bool(false)]
        extra["line"] = line.map(RoomJSON.string)
        extra["offLine"] = offLine.map(RoomJSON.string)
        extra["only"] = only
        return row(field, title, "switch", extra)
    }

    private func section(_ id: String, _ title: String, _ rows: [RoomJSON]) -> RoomJSON {
        .object(["id": .string(id), "title": .string(title), "rows": .list(rows)])
    }

    /// Room settings\u{2019} audience tiles, "the room" first, as its "Use the room".
    private var audienceChoices: [RoomJSON] {
        let cards = RoomAudienceLayouts.cards(nil, chosen: .room, own: [])
        return [choice(.string("room"), RoomAudiencePart.room.title, ["parts": parts(RoomAudienceLayouts.tiles(parts: [.room]))])]
            + cards.map { card in
                var extra: O = ["parts": parts(card.tiles)]
                if card.layout == .recording { extra["only"] = only(.separateRecording) }
                if card.layout == .parts([.questions]) { extra["only"] = only(.questions) }
                // The web cannot see or add a room\u{2019}s own pictures.
                if card.layout == .parts([.picture]) { extra["ifKept"] = .bool(true) }
                return choice(.string(card.layout.word), card.title, extra)
            }
    }

    private var recordingChoices: [RoomJSON] {
        var cards = RoomRecordingViewRules.cards(screen: true) + RoomRecordingViewRules.soloCards()
        cards.append(.init(mode: .audience, title: RoomAudienceLayouts.sameAsAudience,
                           tiles: RoomAudienceLayouts.tiles(for: .room, own: [])))
        return RoomRecordingViewRules.inOrder(cards, own: []).map { card in
            var extra: O = ["parts": parts(card.tiles)]
            if card.mode == .audience { extra["only"] = only(.audienceScreen) }
            return choice(.string(card.mode.kept), card.title, extra)
        }
    }

    private var sections: [RoomJSON] {
        let open = section("open", "When this room opens", [
            flag(.guests, RoomSetupRules.guestsSwitch),
            flag(.autoAdmit, RoomSetupRules.autoAdmitSwitch, line: RoomSetupRules.autoAdmitLine),
            flag(.saysRunsOn, RoomRunsOn.setting, line: RoomRunsOn.settingLine),
            flag(.questions, RoomSetupRules.questionsSwitch),
            flag(.recordOnOpen, RoomSetupRules.recordSwitch),
            flag(.shareOnOpen, RoomSetupRules.shareSwitch),
        ])
        let audience = section("audience", RoomSetupPart.audience.title, [
            flag(.audienceScreen, RoomSetupRules.audienceSwitch, line: RoomSetupRules.comesOn),
            flag(.presenterLaptop, RoomSetupRules.onLaptop, line: RoomSetupRules.onLaptopLine),
            row(.audienceLayout, "What the audience sees", "layout",
                ["only": only(.audienceScreen), "default": .string("room"), "own": .bool(true),
                 "choices": .list(audienceChoices)]),
        ])
        let pieces: [SecondPiece] = [.everyone, .list, .recording, .chat, .questions]
        let second = section("second", RoomSetupPart.second.title, [
            flag(.secondDisplay, RoomSetupPart.second.title, line: RoomSetupRules.comesOn),
            row(.secondPieces, "What you see on it", "many",
                ["only": only(.secondDisplay), "default": .list(SecondPiece.first.map { .string($0.rawValue) }),
                 "choices": .list(pieces.map { choice(.string($0.rawValue), RoomSetupRules.title($0)) })]),
        ])
        let recording = section("recording", RoomSetupPart.recording.title, [
            row(.keepsLastFive, RoomClipRules.keepSwitch, "switch",
                ["default": .bool(true), "line": .string(RoomClipRules.keepLine), "offTitle": .string("Last 5 minutes not kept")]),
            row(.separateRecording, RoomRecordingViewRules.menuRow, "choice",
                ["default": .bool(false), "choices": .list([choice(.bool(false), RoomRecordingViewRules.same),
                                                            choice(.bool(true), RoomRecordingViewRules.separate)])]),
            row(.recordingLayout, RoomRecordingViewRules.choose, "layout",
                ["only": only(.separateRecording), "default": .string("auto"), "own": .bool(true),
                 "choices": .list(recordingChoices)]),
            flag(.includeMe, RoomRecordingViewRules.includeMe, only: only(.separateRecording)),
            row(.countdown, "Count down", "choice",
                ["choices": .list(RoomSetupRules.countdowns.map { choice(.int($0), RoomSetupRules.countdownName($0)) })]),
        ])
        let you = section("you", RoomSetupPart.you.title, [
            row(.onePicture, RoomPictureLayout.heading, "choice",
                ["default": .bool(false), "choices": .list([choice(.bool(false), RoomPictureLayout.screenAndCamera),
                                                            choice(.bool(true), RoomPictureLayout.onePicture)])]),
            row(.pictureLayout, RoomPictureLayout.layoutHeading, "layout",
                ["only": only(.onePicture), "default": .string(RoomPictureLayout.sameWord),
                 "choices": .list([choice(.string(RoomPictureLayout.sameWord), RoomPictureLayout.same, ["parts": parts(RoomRecordingViewRules.autoDrawing)])]
                    + RoomPictureLayout.Preset.offered.map {
                        choice(.string($0.rawValue), $0.title, ["parts": parts(RoomRecordingViewRules.card($0.layout).tiles)])
                    })]),
            row(.background, "Background", "choice",
                ["choices": .list(RoomSetupRules.backgrounds(RoomSetupPage(room: SavedRoom(name: "")))
                    .map { choice(.string($0.id), $0.name) })]),
            // Only a room with a second camera on its Mac has one to choose.
            row(.callCameras, RoomCallCameras.heading, "choice",
                ["ifKept": .bool(true), "default": .string(RoomCallCameras.usual.rawValue),
                 "choices": .list(RoomCallCameras.allCases.map { choice(.string($0.rawValue), $0.title) })]),
        ])
        return [open, audience, second, recording, you]
    }

    private func fields(_ preset: RoomPreset) -> RoomJSON {
        var out: O = [:]
        for change in preset.changes {
            switch change {
            case .separateRecording(let on): out["separateRecording"] = .bool(on)
            case .recordingLayout(let mode): out["recordingLayout"] = .string(mode.kept)
            case .guests(let on): out["guests"] = .bool(on)
            case .questions(let on): out["questions"] = .bool(on)
            case .shareOnOpen(let on): out["shareOnOpen"] = .bool(on)
            default: XCTFail("a preset says something the web\u{2019}s card has no field for here: \(change)")
            }
        }
        return .object(out)
    }

    private func made() throws -> Data {
        let catalogue = RoomJSON.object([
            "v": .int(1), "sections": .list(sections),
            "presets": .list(RoomPreset.allCases.map {
                .object(["id": .string($0.rawValue), "title": .string($0.title), "name": .string($0.roomName),
                         "fields": fields($0)])
            }),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(catalogue) + Data("\n".utf8)
    }

    func testTheFileTheWebReadsIsUpToDate() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/short-link/site/rooms/catalogue.json")
        let made = try made()
        let write = ProcessInfo.processInfo.environment["GREENROOM_WRITE_CATALOGUE"] == "1"
        if write { try made.write(to: file, options: .atomic) }
        XCTAssertEqual(String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self),
                       String(decoding: made, as: UTF8.self),
                       "run GREENROOM_WRITE_CATALOGUE=1 scripts/rooms-test.sh RoomWebCatalogueTests")
    }

    func testEveryCardFieldTheWebCanSetIsOneTheMacReads() {
        var listed: Set<String> = []
        for case .object(let section) in sections {
            guard case .list(let rows)? = section["rows"] else { continue }
            for case .object(let row) in rows {
                let field = row["field"]?.word ?? ""
                XCTAssertNotNil(RoomWebCard.Field(rawValue: field))
                listed.insert(field)
            }
        }
        // Drawn on the Mac, and said by the layout; the picture has a part of its own on the page.
        XCTAssertEqual(Set(RoomWebCard.Field.allCases.map(\.rawValue)).subtracting(listed), ["ownLayouts", "audienceParts", "picture", "ownPicture"])
    }
}

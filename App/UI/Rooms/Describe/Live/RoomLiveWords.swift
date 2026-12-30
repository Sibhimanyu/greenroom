//
//  RoomLiveWords.swift
//  Greenroom Rooms
//
//  The words in the live page\u{2019}s box: settled in ink, still being heard in grey, a word that names a thing on the page
//  in green, and a short line that fades under what was just understood. Also what each screen and pill is called.
//

import AppKit
import SwiftUI

enum RoomLiveWords {
    static func styled(settled: String, pending: String, context: RoomNudgeContext, understood: Double) -> AttributedString {
        let gap = settled.isEmpty || pending.isEmpty ? "" : " "
        let all = settled + gap + pending
        var out = AttributedString(all)
        out.foregroundColor = Brand.ink
        func part(_ range: Range<String.Index>, in text: String, after: Int) -> Range<AttributedString.Index>? {
            let from = after + text.distance(from: text.startIndex, to: range.lowerBound)
            let count = text.distance(from: range.lowerBound, to: range.upperBound)
            guard from + count <= out.characters.count else { return nil }
            let start = out.characters.index(out.startIndex, offsetBy: from)
            return start..<out.characters.index(start, offsetBy: count)
        }
        if !pending.isEmpty, let range = part(pending.startIndex..<pending.endIndex, in: pending, after: settled.count + gap.count) {
            out[range].foregroundColor = Brand.placeholder
        }
        for found in RoomNudgeWords.named(pending, context: context) {
            if let range = part(found.range, in: pending, after: settled.count + gap.count) { out[range].foregroundColor = Brand.liveText }
        }
        if understood > 0 {
            for found in RoomNudgeWords.named(settled, context: context) {
                guard let range = part(found.range, in: settled, after: 0) else { continue }
                out[range].underlineStyle = Text.LineStyle(pattern: .solid, color: Brand.live.opacity(min(1, understood * 1.6)))
            }
        }
        return out
    }

    /// Where these characters stand in `text` set `width` wide, from its top left.
    static func place(of range: Range<String.Index>, in text: String, width: CGFloat, size: RoomsTextSize) -> CGRect {
        let storage = NSTextStorage(string: text, attributes: [.font: RoomsFont.named(size.rawValue, weight: 600)])
        let layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(range, in: text), actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        // The box keeps the last two lines.
        let tall = layout.usedRect(for: container).height, shown = min(tall, 2 * size.rawValue * 1.3)
        return rect.offsetBy(dx: 0, dy: shown - tall)
    }

    // MARK: Screens

    static func part(_ role: RoomLayoutRole) -> String { RoomNudgeWords.partName(role) }

    static func line(_ screen: RoomLiveScreen, parts: [RoomLayoutPart], all: [RoomLiveScreen: [RoomLayoutPart]]) -> String {
        RoomSpokenDraft.caption(screen, parts: parts, all: all)
    }
}

/// What has no picture: a small pill in a row over the box.
struct RoomLivePill: Identifiable, Equatable {
    var id: RoomChange.Kind
    var title: String
    /// Its choices: a title, whether it is the one, and what a press does.
    struct Choice: Equatable { var title: String; var chosen: Bool; var change: RoomChange }
    var choices: [Choice] = []

    static func pills(_ state: RoomSpokenDraft.State, facts: RoomChangeFacts, editing: Bool) -> [RoomLivePill] {
        let room = state.now.room, setup = room.setup ?? RoomSetup(), said = state.now.said
        func shown(_ kind: RoomChange.Kind, _ on: Bool) -> Bool { said.contains(kind) || editing && on }
        var out: [RoomLivePill] = []
        func flag(_ kind: RoomChange.Kind, _ on: Bool, _ yes: String, _ no: String, _ change: (Bool) -> RoomChange) {
            out.append(.init(id: kind, title: on ? yes : no, choices: [
                .init(title: yes, chosen: on, change: change(true)), .init(title: no, chosen: !on, change: change(false)),
            ]))
        }
        let sharing = setup.share?.on == true
        if shown(.shareOnOpen, sharing) {
            flag(.shareOnOpen, sharing, "Share my screen when it opens", "No sharing when it opens") { .shareOnOpen($0) }
        }
        if shown(.recordOnOpen, room.recordOnOpen == true) {
            flag(.recordOnOpen, room.recordOnOpen == true, "Record when it opens", "No recording when it opens") { .recordOnOpen($0) }
        }
        if shown(.questions, false) { flag(.questions, room.questionsOn, "Questions on", "Questions off") { .questions($0) } }
        if shown(.countdown, (setup.countdown ?? 0) > 0) {
            let now = setup.countdown ?? 0
            out.append(.init(id: .countdown, title: now == 0 ? "No count down" : "Count down \(now) s",
                             choices: RoomSetupRules.countdownSeconds(now).map {
                .init(title: RoomSetupRules.countdownName($0), chosen: $0 == now, change: .countdown($0))
            }))
        }
        if shown(.background, (setup.background?.kind ?? "normal") != "normal") {
            let background = setup.background ?? RoomBackground()
            let chosen = RoomSetupRules.backgroundChosen(background)
            let list = [("normal", RoomSetupRules.noBackground), ("blur", RoomSetupRules.blurBackground)] + CameraBackgroundPreset.offered.map { ($0.rawValue, $0.label) }
            out.append(.init(id: .background, title: chosen == "normal" ? "No background"
                             : chosen == "blur" ? "Background blurred" : "Background: \(list.first { $0.0 == chosen }?.1 ?? "a picture")",
                             choices: list.map { .init(title: $0.1, chosen: $0.0 == chosen, change: .background($0.0)) }))
        }
        if shown(.guests, room.remotePeople != .nobody) {
            flag(.guests, room.remotePeople != .nobody, "Participants can join", "No participants from elsewhere") { .guests($0) }
        }
        if shown(.webControl, false) { flag(.webControl, room.webControl != false, RoomSetupRules.webControl, "No control from the web") { .webControl($0) } }
        if shown(.autoAdmit, room.autoAdmit == true) {
            flag(.autoAdmit, room.autoAdmit == true, RoomSetupRules.autoAdmitSwitch, RoomSetupRules.youLetIn) { .autoAdmit($0) }
        }
        if shown(.saysRunsOn, room.saysRunsOn == true) {
            flag(.saysRunsOn, room.saysRunsOn == true, RoomRunsOn.setting, "Nothing said of Greenroom") { .saysRunsOn($0) }
        }
        if shown(.keepsLastFive, room.keepsLastFive == false) {
            flag(.keepsLastFive, room.keepsLastFive != false, RoomClipRules.keepSwitch, "The last 5 minutes are not kept") { .keepsLastFive($0) }
        }
        if shown(.onePicture, setup.onePicture) {
            flag(.onePicture, setup.onePicture, RoomPictureLayout.line(onePicture: true, layout: setup.pictureLayout, own: setup.ownLayouts),
                 "Participants see screen and camera") { .onePicture($0) }
        }
        if shown(.includeMe, setup.alwaysIncludeMe) {
            flag(.includeMe, setup.alwaysIncludeMe, "Always include me", "Include me only when picked") { .includeMe($0) }
        }
        if said.contains(.name) { out.append(.init(id: .name, title: "Named \(room.name)")) }
        for kind in [RoomChange.Kind.camera, .microphone, .secondCamera, .personalLink] where said.contains(kind) {
            let value: String
            switch kind {
            case .camera: value = "Camera: \(RoomSetupRules.deviceAnswer(room.cameraUID, facts.cameras, away: facts.awayPhones))"
            case .microphone: value = "Microphone: \(RoomSetupRules.deviceAnswer(room.micUID, facts.mics, away: []))"
            case .secondCamera: value = setup.secondCameraName.map { "Second camera: \($0)" } ?? "No second camera"
            default: value = room.personalLink == nil ? "The room\u{2019}s own link" : "My personal meeting link"
            }
            out.append(.init(id: kind, title: value))
        }
        return out
    }
}

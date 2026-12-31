//
//  RoomChangeWords.swift
//  Greenroom Rooms
//
//  A change as a short line, before and after: "Background: None \u{2192} Blur". The names and answers are
//  those of Room settings. Foundation only.
//

import Foundation

enum RoomChangeWords {
    static func title(_ kind: RoomChange.Kind) -> String {
        switch kind {
        case .name: return "Room name"
        case .camera: return "Camera"
        case .secondCamera: return RoomSecondCameraRules.heading
        case .callCameras: return RoomCallCameras.heading
        case .microphone: return "Microphone"
        case .speaker: return "Speaker"
        case .onlyYouShare: return "Who may share"
        case .alsoRecord: return "Also record"
        case .background: return "Background"
        case .picture: return RoomArtRules.title
        case .countdown: return "Count down"
        case .audiencePart: return RoomSetupPart.audience.title
        case .audiencePicture: return "Audience screen picture"
        case .audienceLayout: return RoomAudienceLayouts.title
        case .secondPiece: return RoomSetupPart.second.title
        case .screenUse: return "Screens"
        case .swapScreens: return "Swap the two screens"
        case .display: return "A display"
        case .mineLayout: return "My screen\u{2019}s layout"
        case .myScreens: return "Your screens"
        case .displayRole: return "A display"
        case .askAboutScreen: return "Ask again"
        case .separateRecording, .recordingLayout: return RoomRecordingViewRules.menuRow
        case .includeMe: return RoomRecordingViewRules.includeMe
        case .saveLayout, .makeLayout: return "Your own layout"
        case .renameLayout: return "Layout name"
        case .duplicateLayout: return "Duplicate a layout"
        case .deleteLayout: return "Delete a layout"
        case .questions: return RoomSetupRules.questionsSwitch
        case .guests: return RoomSetupRules.guestsSwitch
        case .webControl: return RoomSetupRules.webControl
        case .recordOnOpen: return "\(RoomSetupRules.recordSwitch) when it opens"
        case .keepsLastFive: return RoomClipRules.keepSwitch
        case .autoAdmit: return RoomSetupRules.autoAdmitSwitch
        case .saysRunsOn: return RoomRunsOn.setting
        case .shareOnOpen: return "\(RoomSetupRules.shareSwitch) when it opens"
        case .presenterLaptop: return RoomSetupRules.onLaptop
        case .personalLink: return RoomSetupRules.personalSwitch
        case .audienceReactions: return "\(RoomSetupRules.reactions) on the audience screen"
        case .recordingReactions: return "\(RoomSetupRules.reactions) in the recording"
        case .shownReactions: return "\(RoomSetupRules.reactions) shown on the screens"
        case .onePicture: return RoomPictureLayout.heading
        case .pictureLayout: return "\(RoomPictureLayout.onePicture) layout"
        }
    }

    static func line(_ change: RoomChange, before: SavedRoom, after: SavedRoom, _ facts: RoomChangeFacts) -> String {
        var title = Self.title(change.kind)
        switch change {
        case .audiencePart(let part, _): title += ", \(part.title)"
        case .display(let screen, _): title = screen.displayName
        case .secondPiece(let piece, _): title += ", \(RoomSetupRules.title(piece))"
        case .screenUse(let use, _): title = use == .audience ? RoomSetupRules.audienceSwitch : RoomSetupPart.second.title
        case .alsoRecord(let mic, _): title += ", \(name(mic, facts.alsoMics + facts.mics, else: "a microphone"))"
        default: break
        }
        let was = value(of: change, in: before, facts), now = value(of: change, in: after, facts)
        // A change with no state to show (a swap, "Ask again") says only what it does.
        return was == now ? "\(title): \(now)" : "\(title): \(was) \u{2192} \(now)"
    }

    private static func onOff(_ on: Bool) -> String { on ? "On" : RoomSetupRules.off }

    private static func name(_ uid: String, _ list: [RoomDeviceChoice], else unknown: String) -> String {
        list.first { $0.id == uid }?.name ?? unknown
    }

    private static func device(_ uid: String?, _ list: [RoomDeviceChoice], away: [RoomDeviceChoice]) -> String {
        RoomSetupRules.deviceAnswer(uid, list, away: away)
    }

    static func layoutName(_ mode: RoomRecordingMode, _ setup: RoomSetup) -> String {
        RoomRecordingViewRules.title(mode, people: [], own: setup.ownLayouts)
    }

    static func background(_ background: RoomBackground, _ facts: RoomChangeFacts) -> String {
        let chosen = RoomSetupRules.backgroundChosen(background)
        var page = RoomSetupPage(room: SavedRoom(name: ""))
        page.hasOwnPicture = true
        if let found = RoomSetupRules.backgrounds(page).first(where: { $0.id == chosen }) { return found.name }
        if let at = facts.pictures.firstIndex(where: { RoomPictureRules.key($0.id) == chosen }) { return RoomPictureRules.name(at) }
        return "A picture"
    }

    /// What the thing this change touches is now, in `room`.
    static func value(of change: RoomChange, in room: SavedRoom, _ facts: RoomChangeFacts) -> String {
        let setup = room.setup ?? RoomSetup()
        let uses = setup.uses
        func layout(_ id: String) -> String { setup.ownLayouts.first { $0.id == id }?.name ?? "None" }
        switch change {
        case .name: return room.name
        case .camera: return device(room.cameraUID, facts.cameras, away: facts.awayPhones)
        case .secondCamera:
            guard let uid = setup.secondCamera else { return RoomSecondCameraRules.off }
            return facts.cameraName(uid) ?? setup.secondCameraName ?? RoomSecondCameraRules.unknown
        case .callCameras: return RoomCallCameras(kept: setup.callCameras).title
        case .microphone: return device(room.micUID, facts.mics, away: [])
        case .speaker: return device(room.speakerUID, facts.speakers, away: [])
        case .onlyYouShare: return room.onlyYouShare == true ? "Only you" : "Everyone"
        case .alsoRecord(let mic, _): return onOff((setup.extraMics ?? facts.extraMics).contains(mic))
        case .background: return background(setup.background ?? facts.appBackground, facts)
        case .picture:
            return setup.cover != nil ? RoomArtRules.ownName : RoomArtRules.name(RoomWebCard.photo(of: room))
        case .countdown: return RoomSetupRules.countdownName(setup.countdown ?? facts.appCountdown)
        case .audiencePart(let part, _): return onOff(RoomSetupRules.lit(setup).contains(part))
        case .audienceLayout: return RoomAudienceLayouts.title(setup.audience.layout, own: setup.ownLayouts)
        case .audiencePicture:
            guard let at = facts.pictures.firstIndex(where: { $0.id == RoomPictureRules.forScreen(setup, facts.pictures) })
            else { return "None" }
            return RoomPictureRules.name(at)
        case .secondPiece(let piece, _): return onOff((uses ?? RoomScreenUses()).pieces.contains(piece))
        case .screenUse(let use, _):
            guard let uses else { return RoomSetupRules.asks }
            return onOff(use == .audience ? uses.audience : uses.second)
        case .swapScreens: return RoomSetupRules.canSwap(setup) ? RoomSetupRules.swapLine(setup) : "Swapped"
        case .askAboutScreen(let id):
            return setup.screens.contains { $0.identity.uuid == id && $0.use == .nothing } ? "Not now" : "Asks again"
        case .display(let screen, _):
            let show = setup.screens.first { $0.identity.uuid == screen.uuid }?.show
            return show.map { RoomDisplaysRules.layoutName($0, own: setup.ownLayouts) } ?? RoomDisplaysRules.notChosen
        case .mineLayout: return setup.mineLayout.map(layout) ?? "None"
        case .myScreens:
            return setup.myScreens.map { RoomScreenRoles.title($0.id, in: setup.myScreens) }.joined(separator: ", ")
        case .displayRole(let screen, _):
            guard let answer = setup.screens.first(where: { $0.identity.uuid == screen.uuid }) else {
                return RoomDisplaysRules.notChosen
            }
            return answer.use == .nothing ? RoomDisplaysRules.leftAlone : RoomScreenRoles.title(answer.given, in: setup.myScreens)
        case .separateRecording:
            return setup.separateRecording ? RoomRecordingViewRules.separate : RoomRecordingViewRules.same
        case .recordingLayout: return layoutName(setup.recordingLayout, setup)
        case .includeMe: return onOff(setup.alwaysIncludeMe)
        case .saveLayout(let made): return layout(made.id)
        case .makeLayout(_, _, let id): return layout(id)
        case .renameLayout(let id, _), .deleteLayout(let id): return layout(id)
        case .duplicateLayout(_, let copy): return layout(copy)
        case .questions: return onOff(room.questionsOn)
        case .guests: return onOff(room.remotePeople != .nobody)
        case .webControl: return onOff(room.webControl != false)
        case .recordOnOpen: return onOff(room.recordOnOpen)
        case .keepsLastFive: return onOff(room.keepsLastFive != false)
        case .autoAdmit: return onOff(room.autoAdmit == true)
        case .saysRunsOn: return onOff(room.saysRunsOn == true)
        case .shareOnOpen: return onOff(setup.share?.on == true)
        case .presenterLaptop: return onOff(setup.laptop != nil)
        case .personalLink: return onOff(room.personalLink != nil)
        case .audienceReactions: return onOff(setup.audienceReactions)
        case .recordingReactions: return onOff(setup.recordingReactions)
        case .shownReactions:
            let shown = setup.shownReactions
            return shown.everything ? "Everything" : shown.list.isEmpty ? "None" : shown.list.joined(separator: " ")
        case .onePicture: return setup.onePicture ? RoomPictureLayout.onePicture : RoomPictureLayout.screenAndCamera
        case .pictureLayout: return RoomPictureLayout.title(setup.pictureLayout, own: setup.ownLayouts)
        }
    }
}

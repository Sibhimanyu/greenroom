//
//  RoomBarMenuRules.swift
//  Greenroom Rooms
//
//  What the menus of Mic, Camera, Share and Record hold, and the menus' sizes and place (day-26 short menus).
//  A menu with one question lists its choices; with several, one row per question. Foundation only, so the
//  tests read it.
//

import Foundation

/// The sizes every menu keeps, and where it goes.
enum RoomMenuRules {
    static let row = 44.0
    /// A row that says why it can't be chosen.
    static let tallRow = 54.0
    static let heading = 28.0
    static let line = 13.0
    static let padding = 10.0
    /// A segments row with drawings, and what is under any segments row before the next one.
    static let drawnSegments = 64.0
    static let afterSegments = 8.0
    static let mostRows = 8
    static let mostHeight = 400.0
    static let narrowest = 220.0
    static let widest = 320.0
    /// The window's red, yellow and green buttons: no menu reaches in here.
    static let windowButtons = CGRect(x: 0, y: 0, width: 96, height: 52)
    static let edge = 12.0

    /// As wide as its longest line, between the two.
    static func width(longest: Double) -> Double { min(max(longest.rounded(.up), narrowest), widest) }

    /// Under what it hangs from, else above it, wholly inside the window and clear of its buttons. `buttons`: the
    /// window has them.
    /// `whole`: a menu of commands, shown in full where the window has room; only a list of choices scrolls.
    static func place(anchor: CGRect, width: Double, height: Double, window: CGSize, buttons: Bool,
                      whole: Bool = false) -> CGRect {
        let width = min(width, window.width - 2 * edge)
        var x = anchor.width == 0 ? anchor.minX : anchor.maxX - width
        x = min(max(x, edge), window.width - width - edge)
        let top = buttons && x < windowButtons.maxX ? windowButtons.maxY : edge
        let height = min(height, min(whole ? height : mostHeight, window.height - top - edge))
        var y = anchor.maxY + 8
        if y + height > window.height - edge { y = anchor.minY - height - 8 }
        y = min(max(y, top), window.height - height - edge)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

extension RoomModel {
    static func shortDevice(_ name: String) -> String {
        var out = name
        for tail in [" Microphone", " Camera"] where out.hasSuffix(tail) { out.removeLast(tail.count) }
        return out
    }
}

enum RoomBarMenu: CaseIterable { case mic, camera, share, record }

/// One of the few fixed choices of a segments row.
struct RoomBarMenuSegment: Identifiable {
    let id: String
    let title: String
    let isChosen: Bool
    /// Drawn above the words, where the choice is an arrangement.
    var call: RoomCallCameras? = nil
    /// Or a small picture of a layout.
    var tiles: [RoomRecordingViewRules.Tile]? = nil
    let action: () -> Void
}

struct RoomBarMenuEntry: Identifiable {
    let title: String
    /// A choice to pick: true or false shows whether it is the chosen one. nil is a plain command.
    var isChosen: Bool? = nil
    /// Starts a new group, with a line above.
    var startsGroup = false
    var action: () -> Void = {}
    /// The device's own id: two can have the same name.
    var deviceID: String? = nil
    /// The microphone whose level is drawn at the end of the row.
    var levelOf: String? = nil
    /// A pick row: the answer it shows, and the choices behind it.
    var answer: String? = nil
    var choices: (() -> [RoomBarMenuEntry])? = nil
    var segments: [RoomBarMenuSegment]? = nil
    /// A tick that leaves the menu up.
    var stays = false
    /// The key that does the same, at the row\u{2019}s end.
    var key: String? = nil
    /// Why it can\u{2019}t be pressed, or what it says instead of doing anything.
    var unavailable: String? = nil
    /// Names the group this row starts.
    var heading: String? = nil
    /// A small drawing of a layout at the row\u{2019}s end.
    var tiles: [RoomRecordingViewRules.Tile]? = nil
    var id: String { deviceID ?? title }

    /// What is drawn of it, so an open menu is drawn again when that changes.
    var mark: String {
        let parts = (segments ?? []).map { "\($0.id)\($0.isChosen)\($0.tiles?.count ?? 0)" }.joined()
        let drawn = (tiles ?? []).map { "\($0.rect)" }.joined()
        return "\(id)|\(title)|\(answer ?? "")|\(isChosen.map(String.init) ?? "")|\(levelOf ?? "")|\(parts)|\(key ?? "")|\(drawn)"
    }
}

enum RoomBarMenus {
    static let camera = "Camera", microphone = "Microphone", alsoRecord = "Also record"
    static let speaker = "Speaker", away = "Not connected"
    static let background = "Background", addPicture = "Add a picture", noCamera = "None"
    static let countDown = "Count down"

    /// `keys`: the ones that work now, shown beside what they do.
    static func entries(_ menu: RoomBarMenu, model: RoomModel, actions: RoomActions,
                        keys: [RoomKey: String] = [:]) -> [RoomBarMenuEntry] {
        switch menu {
        case .mic: return single(mic(model, actions))
        case .camera: return single(camera(model, actions))
        case .share: return share(model, actions)
        case .record: return record(model, actions, keys)
        }
    }

    /// One question: its choices are the menu.
    static func single(_ rows: [RoomBarMenuEntry]) -> [RoomBarMenuEntry] {
        guard rows.count == 1, let choices = rows[0].choices else { return rows }
        return choices()
    }

    /// An answer drops "Camera" and "Microphone": the question beside it says which.
    private static func short(_ name: String) -> String { RoomModel.shortDevice(name) }

    private static func mic(_ model: RoomModel, _ actions: RoomActions) -> [RoomBarMenuEntry] {
        let chosen = model.micChoices.first(where: \.isChosen)
        let real = model.micChoices.filter { !$0.id.isEmpty }
        // One microphone: no question, only its level.
        if real.count <= 1 && model.extraMics.isEmpty && model.speakerChoices.isEmpty {
            guard let pick = chosen ?? real.first else { return [] }
            return [RoomBarMenuEntry(title: real.first?.name ?? model.micName, action: { actions.chooseMic(pick.id) },
                                     deviceID: "mic:only", levelOf: pick.id)]
        }
        let choices = model.micChoices.map { mic in
            RoomBarMenuEntry(title: mic.name, isChosen: mic.isChosen, action: { actions.chooseMic(mic.id) },
                             deviceID: "mic:\(mic.id)", levelOf: mic.isChosen ? mic.id : nil)
        }
        var rows = [RoomBarMenuEntry(title: microphone, deviceID: "mic", levelOf: chosen?.id,
                                     answer: chosen.map { short($0.name) } ?? model.micName, choices: { choices })]
        if !model.extraMics.isEmpty {
            let extras = model.extraMics.map { mic in
                RoomBarMenuEntry(title: mic.name, isChosen: mic.isChosen,
                                 action: { actions.setExtraMic(mic.id, !mic.isChosen) },
                                 deviceID: "extra:\(mic.id)", levelOf: mic.isChosen ? mic.id : nil, stays: true)
            }
            rows.append(RoomBarMenuEntry(title: alsoRecord, deviceID: "extra",
                                         answer: RoomSetupRules.alsoRecordAnswer(model.extraMics.map {
                                             RoomDeviceChoice(id: $0.id, name: short($0.name), isChosen: $0.isChosen)
                                         }), choices: { extras }))
        }
        if !model.speakerChoices.isEmpty {
            let outputs = model.speakerChoices.map { speaker in
                RoomBarMenuEntry(title: speaker.name, isChosen: speaker.isChosen,
                                 action: { actions.chooseSpeaker(speaker.id) }, deviceID: "speaker:\(speaker.id)")
            }
            rows.append(RoomBarMenuEntry(title: speaker, deviceID: "speaker",
                                         answer: model.speakerChoices.first(where: \.isChosen).map { short($0.name) } ?? away,
                                         choices: { outputs }))
        }
        return rows
    }

    private static func camera(_ model: RoomModel, _ actions: RoomActions) -> [RoomBarMenuEntry] {
        var rows: [RoomBarMenuEntry] = []
        let phone = RoomBarMenuEntry(title: RoomSecondCameraRules.phone, startsGroup: !model.cameraChoices.isEmpty,
                                     action: actions.addPhone, deviceID: "phone")
        // A lone camera is no question; the phone is then reached through Second camera.
        if model.cameraChoices.count != 1 {
            let cameras = model.cameraChoices.map { camera in
                RoomBarMenuEntry(title: camera.name, isChosen: camera.isChosen,
                                 action: { actions.chooseCamera(camera.id) }, deviceID: "camera:\(camera.id)")
            }
            rows.append(RoomBarMenuEntry(title: camera, deviceID: "camera",
                                         answer: model.cameraChoices.first(where: \.isChosen).map { short($0.name) } ?? noCamera,
                                         choices: { cameras + [phone] }))
        }
        let second = model.secondCamera
        if !model.cameraChoices.isEmpty || second.chosen != nil {
            var list = [RoomBarMenuEntry(title: RoomSecondCameraRules.off, isChosen: second.chosen == nil,
                                         action: { actions.chooseSecondCamera(nil) }, deviceID: "second:off")]
            list += second.choices.map { camera in
                RoomBarMenuEntry(title: camera.name, isChosen: camera.isChosen,
                                 action: { actions.chooseSecondCamera(camera.id) }, deviceID: "second:\(camera.id)")
            }
            if let waiting = second.waiting {
                list.append(RoomBarMenuEntry(title: waiting, isChosen: true, deviceID: "second:waiting"))
            }
            var add = phone
            add.startsGroup = true
            list.append(add)
            let answer = second.chosen == nil ? RoomSecondCameraRules.off : second.waiting ?? short(second.name)
            rows.append(RoomBarMenuEntry(title: RoomSecondCameraRules.heading, deviceID: "second",
                                         answer: answer, choices: { list }))
        }
        // Only the call takes one picture: in the room each camera has its own tile.
        if second.chosen != nil && model.onCall {
            let segments = RoomCallCameras.allCases.map { call in
                RoomBarMenuSegment(id: call.rawValue, title: call.short, isChosen: second.call == call, call: call,
                                   action: { actions.chooseCallCameras(call) })
            }
            rows.append(RoomBarMenuEntry(title: RoomCallCameras.heading, deviceID: "call", segments: segments))
        }
        // With no camera there is no picture for a background to be behind.
        if model.hasCameraConnected {
            let now = model.room.setup?.background ?? RoomBackground()
            rows.append(RoomBarMenuEntry(title: background, deviceID: "background", answer: backgroundAnswer(now), choices: {
                actions.looks().map { look in
                    RoomBarMenuEntry(title: look.name, isChosen: look.isChosen,
                                     action: { actions.chooseLook(look.id) }, deviceID: "look:\(look.id)")
                } + [RoomBarMenuEntry(title: addPicture, startsGroup: true, action: actions.chooseBackground,
                                      deviceID: "look:add")]
            }))
        }
        if !model.hides.contains(.selfBubble) && model.hasCameraConnected {
            rows.append(RoomBarMenuEntry(title: "Show me in a bubble", startsGroup: true, action: actions.toggleSelfBubble))
        }
        return rows
    }

    static func backgroundAnswer(_ background: RoomBackground) -> String {
        let chosen = RoomSetupRules.backgroundChosen(background)
        if RoomPictureRules.id(ofKey: chosen) != nil { return "A picture" }
        var page = RoomSetupPage(room: SavedRoom(name: ""))
        page.hasOwnPicture = true
        return RoomSetupRules.backgrounds(page).first { $0.id == chosen }?.name ?? "A picture"
    }

    private static func share(_ model: RoomModel, _ actions: RoomActions) -> [RoomBarMenuEntry] {

        let stop = model.iAmSharing ? [RoomBarMenuEntry(title: model.stopShareWords, action: actions.stopShare)] : []
        // What is shared now is ticked, and pressing it again does nothing new. Another window can still be picked.
        let shared = model.sharedKind
        return stop + [
            RoomBarMenuEntry(title: "A whole screen", isChosen: shared == .screen ? true : nil,
                             action: shared == .screen ? {} : actions.share),
            RoomBarMenuEntry(title: "One window", isChosen: shared == .window ? true : nil, action: actions.chooseOneWindow),
            RoomBarMenuEntry(title: "Whiteboard", isChosen: shared == .whiteboard ? true : nil,
                             action: shared == .whiteboard ? {} : actions.shareWhiteboard),
            RoomBarMenuEntry(title: "Presenter\u{2019}s laptop", action: actions.addLaptop),
        ] + peopleSee(model, actions)
    }

    /// The row that opens the lengths. While the room keeps its last minutes, its own heading says so.
    private static func clipRow(_ model: RoomModel, _ actions: RoomActions, _ keys: [RoomKey: String]) -> RoomBarMenuEntry {
        RoomBarMenuEntry(title: RoomClipRules.title, deviceID: "clip", answer: model.keepsClips ? RoomClipRules.kept5 : nil,
                         choices: { clipChoices(actions, keys: keys) })
    }

    /// How much to save.
    static func clipChoices(_ actions: RoomActions, keys: [RoomKey: String] = [:]) -> [RoomBarMenuEntry] {
        RoomClipRules.lengths.map { minutes in
            RoomBarMenuEntry(title: RoomClipRules.choice(minutes), action: { actions.saveClip(minutes) },
                             deviceID: "clip-\(minutes)", key: RoomKey(rawValue: "clip\(minutes)").flatMap { keys[$0] })
        }
    }

    private static func record(_ model: RoomModel, _ actions: RoomActions, _ keys: [RoomKey: String]) -> [RoomBarMenuEntry] {
        var list: [RoomBarMenuEntry] = []
        if let take = model.recording {
            list = [RoomBarMenuEntry(title: take.paused ? "Resume recording" : "Pause recording",
                                     action: take.paused ? actions.resume : actions.pause),
                    clipRow(model, actions, keys),
                    RoomBarMenuEntry(title: "Mark this moment", action: actions.markMoment)]
            if !model.hides.contains(.sections) {
                list.append(RoomBarMenuEntry(title: "Mark a new section", action: actions.markSection))
            }
        } else {
            // The count down is about the next Record, so it is not offered during a recording.
            let segments = RoomSetupRules.countdownSeconds(model.countdownSeconds).map { seconds in
                RoomBarMenuSegment(id: "\(seconds)", title: RoomSetupRules.countdownSegment(seconds),
                                   isChosen: model.countdownSeconds == seconds,
                                   action: { actions.chooseCountdown(seconds) })
            }
            list = [RoomBarMenuEntry(title: countDown, deviceID: "countdown", segments: segments)]
            if model.keepsClips { list.append(clipRow(model, actions, keys)) }
        }
        // Always there, alone too: the layout is chosen before anybody joins. It opens the page, never closes it.
        list.append(RoomBarMenuEntry(title: RoomRecordingViewRules.menuRow, action: {
            if model.iAmSharing && !model.isOut(.recording) { actions.toggleRecordingPanel(in: model) }
            else { actions.showRecordingLayout(in: model) }
        }, answer: model.layoutLine))
        return list
    }

    static func name(_ menu: RoomBarMenu) -> String {
        switch menu {
        case .mic: return "Microphone choices"
        case .camera: return "Camera choices"
        case .share: return "Sharing choices"
        case .record: return "Recording choices"
        }
    }
}

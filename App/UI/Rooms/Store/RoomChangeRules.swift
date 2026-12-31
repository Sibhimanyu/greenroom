//
//  RoomChangeRules.swift
//  Greenroom Rooms
//
//  What a list of `RoomChange`s does to a room, and what the engine has to be told of it. The one place for a
//  setting\u{2019}s rule: the presses, undo and a later chat all come here. Pure.
//

import Foundation

/// What the rules have to know beside the room itself.
struct RoomChangeFacts: Equatable {
    /// Ask for what is really there before doing it: for a chat. A press is made on a screen that only offers that.
    var strict = false
    /// The room is the open one.
    var isOpen = false
    /// The change acts on the open room: what it is using is told of it.
    var onOpenRoom = false
    /// Its call or session is open in the engine.
    var engineOpen = false

    var cameras: [RoomDeviceChoice] = []
    var awayPhones: [RoomDeviceChoice] = []
    var cameraNames: [String: String] = [:]
    /// The first camera: the second cannot be the same one.
    var firstCamera: String? = nil
    var mics: [RoomDeviceChoice] = []
    var speakers: [RoomDeviceChoice] = []
    /// The microphones that can be recorded beside the main one.
    var alsoMics: [RoomDeviceChoice] = []
    /// What is ticked of those while the room has never chosen.
    var extraMics: [String] = []
    /// Set by a press that starts from what is ticked now, not from what the room has kept.
    var extraMicsNow: [String]? = nil
    var appCountdown = 0
    var appBackground = RoomBackground()
    /// The name of this Mac\u{2019}s own picture.
    var ownPicture: String? = nil
    var pictures: [RoomPictureItem] = []
    /// The ids of its own pictures for the room\u{2019}s card.
    var covers: [String] = []
    /// The displays plugged in, for the words that name them.
    var displays: [RoomSpokenDisplay] = []
    /// No audience screen is plugged in.
    var noScreen = false
    var personalLink: RoomGuestLink? = nil
    /// People hold the room\u{2019}s link now, so a new one waits for the next opening.
    var linkWaits = false
    var questionsLost = 0
    var questionsReason: String? = nil
    var guestsCanWork = true

    init() {}

    /// What Room settings shows of the room: the lists a chat may choose from.
    init(page: RoomSetupPage) {
        strict = true
        cameras = page.cameras
        awayPhones = page.awayPhones
        mics = page.mics
        speakers = page.speakers
        alsoMics = page.extraMics
        pictures = page.pictures
        questionsReason = page.questionsReason
        guestsCanWork = page.guestsCanWork
    }

    func cameraName(_ uid: String) -> String? {
        cameraNames[uid] ?? (cameras + awayPhones).first { $0.id == uid }?.name
    }
}

/// What the engine has to be told. The values are read off the room as it is after.
enum RoomEffect: String, CaseIterable, Comparable {
    // Told before the room is saved.
    case camera, microphone, speaker, alsoRecord, countdown, background
    // And after it, in this order.
    case linkHeld, layouts, screens, swapScreens, recording, secondCamera, questions, personalLinkLookUp, sessionName
    static func < (a: RoomEffect, b: RoomEffect) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

struct RoomChangeRefusal: Equatable {
    var change: RoomChange
    var reason: String
    /// Set when it only needs a yes: the question to ask.
    var question: RoomDeleteQuestion? = nil
}

struct RoomChangeResult: Equatable {
    var room: SavedRoom
    var done: [RoomChange] = []
    var refused: [RoomChangeRefusal] = []
    var effects: Set<RoomEffect> = []
    /// Set by `RoomChanger.make` when it saved: what `undo` is asked to take back.
    var mark: Int? = nil
    /// The first question that wants a yes.
    var needsYes: RoomDeleteQuestion? { refused.lazy.compactMap(\.question).first }
}

enum RoomChangeRules {
    static let needsYes = "This needs a yes first"

    /// `confirmed`: the person has said yes to what `needsYes` asked.
    static func apply(_ changes: [RoomChange], to room: SavedRoom, _ facts: RoomChangeFacts,
                      confirmed: Bool = false) -> RoomChangeResult {
        var out = RoomChangeResult(room: room)
        // What others build on goes first, whatever order it was said in.
        let ordered = changes.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
        for change in ordered.map(\.element) {
            var next = out.room
            var effects: Set<RoomEffect> = []
            if let refusal = one(change, &next, facts, &effects, confirmed) {
                out.refused.append(refusal)
                continue
            }
            neverACircle(change.kind, before: out.room.setup ?? RoomSetup(), &next)
            // The open room\u{2019}s screens take any change that is not kept quietly.
            if facts.isOpen, next.setup != nil, !quiet.contains(change.kind) {
                effects.insert(.screens)
                let was = out.room.setup ?? RoomSetup(), now = next.setup ?? RoomSetup()
                if was.ownLayouts != now.ownLayouts { effects.insert(.layouts) }
                if recording(was) != recording(now) { effects.insert(.recording) }
            }
            out.room = next
            out.done.append(change)
            out.effects.formUnion(effects)
        }
        return out
    }

    static let noScreenRole = "There is no screen like that"

    /// The recording and the audience screen never follow each other: the one just chosen follows.
    private static func neverACircle(_ kind: RoomChange.Kind, before: RoomSetup, _ room: inout SavedRoom) {
        guard var setup = room.setup else { return }
        switch kind {
        case .separateRecording, .recordingLayout:
            guard RoomAudienceLayouts.keepAudience(&setup, before: before) else { return }
        case .audienceLayout, .audiencePart, .audiencePicture:
            guard RoomAudienceLayouts.keepRecording(&setup, before: before) else { return }
        default: return
        }
        room.setup = setup
    }

    /// Kept, and done by their own effect: nothing else of the open room is touched.
    private static let quiet: Set<RoomChange.Kind> = [.name, .countdown, .background, .picture, .secondCamera, .callCameras, .personalLink,
                                                      .audienceReactions, .recordingReactions, .shownReactions,
                                                      .onePicture, .pictureLayout]

    private static func rank(_ change: RoomChange) -> Int {
        switch change.kind {
        case .saveLayout, .makeLayout, .duplicateLayout: return 0
        case .renameLayout: return 1
        case .deleteLayout: return 2
        case .camera: return 3
        case .secondCamera: return 4
        case .screenUse, .myScreens: return 5
        default: return 6
        }
    }

    private static func recording(_ setup: RoomSetup) -> [String] {
        ["\(setup.separateRecording)", "\(setup.recordingLayout)", "\(setup.alwaysIncludeMe)"]
    }

    private static func edit(_ room: inout SavedRoom, _ body: (inout RoomSetup) -> Void) {
        var setup = room.setup ?? RoomSetup()
        body(&setup)
        setup.settleScreens()
        room.setup = setup
    }

    /// One change. The refusal, or nil when it is done.
    private static func one(_ change: RoomChange, _ room: inout SavedRoom, _ facts: RoomChangeFacts,
                            _ effects: inout Set<RoomEffect>, _ confirmed: Bool) -> RoomChangeRefusal? {
        func no(_ reason: String) -> RoomChangeRefusal { .init(change: change, reason: reason) }
        func ask(_ question: RoomDeleteQuestion) -> RoomChangeRefusal {
            .init(change: change, reason: needsYes, question: question)
        }
        let strict = facts.strict
        let layouts = room.setup?.ownLayouts ?? []
        let noLayout = "There is no layout like that"

        switch change {
        case .name(let wanted):
            guard !wanted.trimmingCharacters(in: .whitespaces).isEmpty else { return no("A room needs a name") }
            room.name = wanted
            if facts.isOpen { effects.insert(.sessionName) }

        case .camera(let uid):
            if strict, let uid, !uid.isEmpty, facts.cameraName(uid) == nil { return no("That camera is not connected") }
            room.cameraUID = uid
            RoomSecondCameraRules.chooseFirst(uid, &room.setup)
            if facts.onOpenRoom { effects.insert(.camera) }

        case .secondCamera(let uid):
            if strict, let uid {
                if uid == facts.firstCamera { return no("That camera is already the first one") }
                if facts.cameraName(uid) == nil { return no("There is no second camera connected") }
            }
            let name = uid.flatMap(facts.cameraName)
            edit(&room) { $0.secondCamera = uid; $0.secondCameraName = name }
            if facts.isOpen { effects.insert(.secondCamera) }

        case .callCameras(let call):
            if strict, room.setup?.secondCamera == nil { return no("There is no second camera") }
            edit(&room) { $0.callCameras = call.rawValue }
            if facts.isOpen { effects.insert(.secondCamera) }

        case .microphone(let uid):
            if strict, let uid, !uid.isEmpty, !facts.mics.contains(where: { $0.id == uid }) {
                return no("That microphone is not connected")
            }
            room.micUID = uid
            if facts.onOpenRoom { effects.insert(.microphone) }

        case .speaker(let uid):
            if strict, let uid, !uid.isEmpty, !facts.speakers.contains(where: { $0.id == uid }) {
                return no("That speaker is not connected")
            }
            room.speakerUID = uid
            if facts.onOpenRoom { effects.insert(.speaker) }

        case .onlyYouShare(let on): room.onlyYouShare = on

        case .alsoRecord(let mic, let on):
            if strict, on, !facts.alsoMics.contains(where: { $0.id == mic }) { return no("That microphone is not connected") }
            edit(&room) { $0.extraMics = ExtraMicRules.toggled(facts.extraMicsNow ?? $0.extraMics ?? facts.extraMics, uid: mic, on: on) }
            if facts.onOpenRoom { effects.insert(.alsoRecord) }

        case .background(let choice):
            var next = room.setup?.background ?? RoomBackground()
            switch choice {
            case "normal", "blur": next.kind = choice
            case "own":
                guard let picture = facts.ownPicture else { return no("There is no picture of your own on this Mac") }
                next = RoomBackground(kind: "image", picture: picture)
            default:
                if strict, CameraBackgroundPreset(rawValue: choice) == nil,
                   !facts.pictures.contains(where: { RoomPictureRules.key($0.id) == choice }) {
                    return no("There is no background like that")
                }
                next = RoomBackground(kind: "image", picture: choice)
            }
            edit(&room) { $0.background = next }
            if facts.isOpen { effects.insert(.background) }

        case .picture(let choice):
            if let own = RoomArtRules.id(ofKey: choice) {
                if strict, !facts.covers.contains(own) { return no("That picture is not in this room") }
                edit(&room) { $0.cover = own }
            } else {
                guard let art = RoomArtRules.valid(choice) else { return no("There is no picture like that") }
                edit(&room) { $0.art = art; $0.cover = nil }
            }

        case .countdown(let seconds):
            if strict, !(0...60).contains(seconds) { return no("The count down is 0 to 60 seconds") }
            edit(&room) { $0.countdown = seconds }
            if facts.isOpen { effects.insert(.countdown) }

        case .audiencePart(let part, let on):
            edit(&room) { setup in
                if RoomSetupRules.lit(setup).contains(part) != on { RoomSetupRules.press(part, &setup) }
                RoomPictureRules.remember(&setup, facts.pictures)
            }

        case .audiencePicture(let picture):
            guard facts.pictures.contains(where: { $0.id == picture }) else { return no("That picture is not in this room") }
            edit(&room) { setup in
                setup.screenPicture = picture
                RoomPictureRules.putUp(&setup.audience)
                // As a tile\u{2019}s press does with no screen yet: the one connected later starts by itself.
                if let told = RoomAudienceRules.told(setup.uses, choosing: setup.audience.wanted, noScreen: facts.noScreen) {
                    setup.uses = told
                }
            }

        case .audienceLayout(let layout):
            if case .own(let id) = layout, !layouts.contains(where: { $0.id == id }) { return no(noLayout) }
            edit(&room) { setup in
                setup.audience.layout = layout
                RoomPictureRules.remember(&setup, facts.pictures)
                // As a tile\u{2019}s press does with no screen yet: the one connected later starts by itself.
                if let told = RoomAudienceRules.told(setup.uses, choosing: [.room], noScreen: facts.noScreen) {
                    setup.uses = told
                }
            }

        case .secondPiece(let piece, let on):
            edit(&room) { setup in
                if (setup.uses ?? RoomScreenUses()).pieces.contains(piece) != on { RoomSetupRules.press(piece, &setup) }
            }

        case .screenUse(let use, let on):
            guard use != .nothing else { return no("A screen is for the audience or for you") }
            edit(&room) { RoomSetupRules.use(use, on, &$0) }

        case .swapScreens:
            if strict, !RoomSetupRules.canSwap(room.setup ?? RoomSetup()) { return no("There are not two screens to swap") }
            // The open room swaps what is on the screens, and keeps what comes of it.
            if facts.onOpenRoom {
                edit(&room) { _ in }
                effects.insert(.swapScreens)
            } else {
                edit(&room) { RoomSetupRules.swap(&$0.screens) }
            }

        case .askAboutScreen(let screen):
            if strict, !RoomSetupRules.leftAlone(room.setup ?? RoomSetup()).contains(where: { $0.id == screen }) {
                return no("There is no screen like that")
            }
            edit(&room) { $0.screens.removeAll { $0.identity.uuid == screen } }

        case .display(let screen, let show):
            edit(&room) { setup in
                if !setup.screens.contains(where: { $0.identity.uuid == screen.uuid }) {
                    setup.screens.append(ScreenAnswer(identity: screen, show: .nothing, offered: []))
                }
                setup.set(display: screen.uuid, show)
            }

        case .displayRole(let screen, let role):
            if case .mine(let id) = role {
                let mine = (room.setup ?? RoomSetup()).myScreens
                if !mine.contains(where: { $0.id == id }) && id != RoomScreenRoles.nextID(mine) { return no(noScreenRole) }
            }
            edit(&room) { setup in
                if !setup.screens.contains(where: { $0.identity.uuid == screen.uuid }) {
                    setup.screens.append(ScreenAnswer(identity: screen, show: .nothing, offered: []))
                }
                setup.give(display: screen.uuid, role)
            }

        case .myScreens(let list):
            guard !list.isEmpty, list.count <= RoomScreenRoles.most, Set(list.map(\.id)).count == list.count,
                  list.allSatisfy({ RoomScreenRoles.ids.contains($0.id) }) else { return no(noScreenRole) }
            edit(&room) { $0.myScreens = list }

        case .mineLayout(let id):
            guard layouts.contains(where: { $0.id == id }) else { return no(noLayout) }
            edit(&room) { $0.mineLayout = id }

        case .separateRecording(let on): edit(&room) { $0.separateRecording = on }

        case .recordingLayout(let mode):
            if case .own(let id) = mode, !layouts.contains(where: { $0.id == id }) { return no(noLayout) }
            if case .own(let id) = mode, layouts.contains(where: { $0.id == id && $0.audienceOnly }) {
                return no("A layout with the code to ask is for the audience screen")
            }
            edit(&room) { $0.recordingLayout = mode }

        case .includeMe(let on): edit(&room) { $0.alwaysIncludeMe = on }

        case .saveLayout(let layout):
            if strict, !layout.canSave { return no("A layout needs a name and at least one part") }
            edit(&room) { _ = RoomOwnRules.save(layout, in: &$0.ownLayouts) }

        case .makeLayout(let name, let wish, let id):
            switch wish.layout(name: name, id: id) {
            case .failure(let why): return no(why.reason)
            case .success(let layout): edit(&room) { _ = RoomOwnRules.save(layout, in: &$0.ownLayouts) }
            }

        case .renameLayout(let id, let name):
            if strict {
                if !layouts.contains(where: { $0.id == id }) { return no(noLayout) }
                if name.trimmingCharacters(in: .whitespaces).isEmpty { return no("A layout needs a name") }
            }
            edit(&room) { RoomOwnRules.rename(id, to: name, in: &$0.ownLayouts) }

        case .duplicateLayout(let id, let copy):
            if strict, !layouts.contains(where: { $0.id == id }) { return no(noLayout) }
            edit(&room) { setup in
                guard RoomOwnRules.duplicate(id, in: &setup.ownLayouts) != nil else { return }
                setup.ownLayouts[setup.ownLayouts.count - 1].id = copy
            }

        case .deleteLayout(let id):
            guard let found = layouts.first(where: { $0.id == id }) else { return no(noLayout) }
            if !confirmed { return ask(RoomSetupRules.deleteQuestion(found)) }
            edit(&room) { RoomSetupRules.delete(layout: id, &$0) }

        case .questions(let on):
            if strict, on, let reason = facts.questionsReason { return no(reason) }
            if !on, room.questionsOn, facts.isOpen, !confirmed,
               let question = RoomAskFirst.questionsOff(lost: facts.questionsLost) { return ask(question) }
            room.questionsOn = on
            if facts.onOpenRoom && facts.engineOpen { effects.insert(.questions) }

        case .guests(let on):
            if strict, on, !facts.guestsCanWork { return no("Participants cannot join here yet") }
            if !on { room.remotePeople = .nobody }
            else if room.remotePeople == .nobody { room.remotePeople = .askToComeIn }

        case .webControl(let on): room.webControl = on ? nil : false
        case .recordOnOpen(let on): room.recordOnOpen = on
        case .keepsLastFive(let on): room.keepsLastFive = on ? nil : false
        case .autoAdmit(let on): room.autoAdmit = on ? true : nil
        case .saysRunsOn(let on): room.saysRunsOn = on ? true : nil
        case .audienceReactions(let on): edit(&room) { $0.audienceReactions = on }
        case .recordingReactions(let on): edit(&room) { $0.recordingReactions = on }
        case .shownReactions(let shown): edit(&room) { $0.shownReactions = shown.cleaned }
        case .onePicture(let on): edit(&room) { $0.onePicture = on }
        case .pictureLayout(let word):
            if let word, RoomPictureLayout.layout(word, own: layouts) == nil { return no(noLayout) }
            edit(&room) { $0.pictureLayout = word }
        case .shareOnOpen(let on): edit(&room) { $0.share = RoomKeptShare.switched($0.share, on: on) }
        // Turned on: any laptop that can, until one is chosen.
        case .presenterLaptop(let on): edit(&room) { $0.laptop = on ? ($0.laptop ?? "") : nil }

        case .personalLink(let on):
            let found = facts.personalLink
            if on && found == nil { return no("No account with a personal meeting link is connected") }
            if on == (room.personalLink != nil) { return nil }
            // A room that never had a link has nobody to lose.
            if !confirmed, !(on && room.guestLink == nil) {
                return ask(RoomAskFirst.personalLink(on: on, waits: facts.linkWaits, opensStraight: found?.toldOpen == true))
            }
            room.personalLink = on ? found : nil
            if facts.isOpen { effects.insert(.linkHeld) }
            if on { effects.insert(.personalLinkLookUp) }
        }
        return nil
    }

    // MARK: Taking back

    /// `current` with everything the changes made of `before` into `after` put back. What else has happened to the
    /// room since (a recording, a visit, another setting) stays.
    static func restore(_ before: SavedRoom, _ after: SavedRoom, on current: SavedRoom) -> SavedRoom {
        var out = current
        func take<V: Equatable>(_ path: WritableKeyPath<SavedRoom, V>) {
            if before[keyPath: path] != after[keyPath: path] { out[keyPath: path] = before[keyPath: path] }
        }
        take(\.name); take(\.cameraUID); take(\.micUID); take(\.speakerUID); take(\.onlyYouShare); take(\.questionsOn); take(\.remotePeople)
        take(\.webControl); take(\.recordOnOpen); take(\.keepsLastFive); take(\.autoAdmit); take(\.saysRunsOn); take(\.personalLink)
        guard before.setup != after.setup else { return out }
        if before.setup == nil && current.setup == after.setup {
            out.setup = nil
            return out
        }
        let was = before.setup ?? RoomSetup(), made = after.setup ?? RoomSetup()
        var setup = out.setup ?? RoomSetup()
        func put<V: Equatable>(_ path: WritableKeyPath<RoomSetup, V>) {
            if was[keyPath: path] != made[keyPath: path] { setup[keyPath: path] = was[keyPath: path] }
        }
        put(\.uses); put(\.audience); put(\.screens); put(\.separateRecording); put(\.recordingLayout)
        put(\.alwaysIncludeMe); put(\.ownLayouts); put(\.extraMics); put(\.countdown); put(\.background); put(\.laptop)
        put(\.mineID); put(\.mineName); put(\.moreScreens)
        put(\.share); put(\.screenPicture); put(\.onePicture); put(\.pictureLayout); put(\.mineLayout); put(\.secondCamera); put(\.secondCameraName); put(\.callCameras)
        put(\.art); put(\.cover)
        put(\.audienceReactions); put(\.recordingReactions); put(\.shownReactions)
        out.setup = setup
        return out
    }

    /// What the engine has to be told of going from one to the other, as when taking back.
    static func effects(from: SavedRoom, to: SavedRoom, _ facts: RoomChangeFacts) -> Set<RoomEffect> {
        var out: Set<RoomEffect> = []
        let a = from.setup ?? RoomSetup(), b = to.setup ?? RoomSetup()
        if from.personalLink != to.personalLink {
            if facts.isOpen { out.insert(.linkHeld) }
            if to.personalLink != nil { out.insert(.personalLinkLookUp) }
        }
        guard facts.isOpen else { return out }
        if from.name != to.name { out.insert(.sessionName) }
        if from.cameraUID != to.cameraUID { out.insert(.camera) }
        if from.micUID != to.micUID { out.insert(.microphone) }
        if from.speakerUID != to.speakerUID { out.insert(.speaker) }
        if a.extraMics != b.extraMics { out.insert(.alsoRecord) }
        if a.countdown != b.countdown { out.insert(.countdown) }
        if a.background != b.background { out.insert(.background) }
        if a.secondCamera != b.secondCamera || a.callCameras != b.callCameras { out.insert(.secondCamera) }
        if from.questionsOn != to.questionsOn && facts.engineOpen { out.insert(.questions) }
        if a.ownLayouts != b.ownLayouts { out.insert(.layouts) }
        if recording(a) != recording(b) { out.insert(.recording) }
        if to.setup != nil, from.setup != to.setup || from.remotePeople != to.remotePeople { out.insert(.screens) }
        return out
    }
}

//
//  RoomWebControls+Room.swift
//  Greenroom Rooms
//
//  What an operator on the web has besides the room\u{2019}s first controls (plans/rooms/reports/d27-operator-H.md): the
//  layouts drawn, each display and what it may show, what Share can start, and the room\u{2019}s own menus. Pure, like the
//  rest of `RoomWebControls`: each list is the one the Mac\u{2019}s own page has, and a press is checked against it.
//

import CoreGraphics
import Foundation

/// What an operator\u{2019}s page is told that the room\u{2019}s model does not hold.
struct RoomWebMore {
    /// The screens and windows there are now (`RoomActions.shareFacts`).
    var share = RoomShareFacts()
    /// The camera menu\u{2019}s Background (`RoomActions.looks`).
    var looks: [RoomDeviceChoice] = []
}

extension RoomWebControls {
    typealias WebTile = CoHostRules.WebRoom.Tile
    static let mostTiles = 12, mostShares = 24
    static let newDisplay = RoomDisplaysRules.question

    // MARK: Drawings

    private static func tile(_ r: CGRect, _ k: String, round: Bool = false) -> WebTile {
        func part(_ v: CGFloat) -> Double { (min(max(Double(v), 0), 1) * 1000).rounded() / 1000 }
        return WebTile(x: part(r.minX), y: part(r.minY), w: part(r.width), h: part(r.height), k: k, r: round ? "round" : nil)
    }

    private static func tiles(_ own: RoomOwnLayout) -> [WebTile] {
        own.parts.compactMap { part -> WebTile? in
            guard let role = part.known else { return nil }
            let kind: String
            switch role {
            case .me: kind = "you"
            case .screen: kind = "screen"
            case .second, .talking, .next, .everyone: kind = "person"
            case .list, .chat: kind = "chat"
            case .question: kind = "questions"
            case .code, .picture: kind = "picture"
            }
            return tile(CGRect(x: part.rect.x, y: part.rect.y, width: part.rect.w, height: part.rect.h), kind,
                        round: part.drawnShape == .circle)
        }
    }

    private static var auto: [WebTile] { [tile(CGRect(x: 0, y: 0, width: 1, height: 1), "auto")] }

    /// A recording card\u{2019}s drawing.
    private static func tiles(_ card: RoomRecordingViewRules.Card, own: [RoomOwnLayout]) -> [WebTile] {
        if case .own(let id) = card.mode, let layout = own.first(where: { $0.id == id }) { return tiles(layout) }
        return card.tiles.map {
            tile($0.rect, $0.isAuto ? "auto" : $0.isScreen ? "screen" : card.mode == .justMe ? "you" : "person",
                 round: $0.shape == .circle)
        }
    }

    /// The audience screen\u{2019}s parts where the screen would put them (`RoomAudienceLayouts.tiles(parts:)`).
    private static func tiles(parts: Set<RoomAudiencePart>) -> [WebTile] {
        let page = CGSize(width: 1920, height: 1080)
        let made = AudienceScreenLayout.arrange(page: page, parts: parts, people: parts == [.people] ? 9 : 3,
                                                aspect: page.width / page.height)
        func put(_ r: CGRect, _ k: String) -> WebTile {
            tile(CGRect(x: r.minX / page.width, y: r.minY / page.height, width: r.width / page.width,
                        height: r.height / page.height), k)
        }
        var out: [WebTile] = []
        if let rect = made.screen {
            out.append(put(rect, parts.contains(.sharedScreen) ? "screen" : parts.contains(.picture) ? "picture" : "person"))
        }
        out += made.people.map { put($0, "person") }
        if let rect = made.questions { out.append(put(rect, "questions")) }
        if let rect = made.chat { out.append(put(rect, "chat")) }
        if let rect = made.code { out.append(put(rect, "picture")) }
        if made.page != nil {
            out.append(tile(CGRect(x: 0.04, y: 0.06, width: 0.92, height: 0.88),
                            made.page == .questions ? "questions" : "chat"))
        }
        return out
    }

    /// `recorded`: the drawing of what is recorded, where the audience sees that.
    private static func tiles(_ layout: RoomAudienceLayout, own: [RoomOwnLayout], recorded: [WebTile]?) -> [WebTile] {
        switch layout {
        case .auto: return auto
        case .room: return tiles(parts: [.room])
        case .recording: return recorded ?? tiles(parts: [.recording])
        case .parts(let parts): return tiles(parts: parts)
        case .own(let id): return own.first { $0.id == id }.map(tiles) ?? []
        }
    }

    private static func tiles(_ show: DisplayShow, own: [RoomOwnLayout], recorded: [WebTile]?) -> [WebTile] {
        let made: [WebTile]
        switch show {
        case .nothing: made = []
        case .audience(let word): made = tiles(RoomAudienceLayout(word: word) ?? .room, own: own, recorded: recorded)
        case .mine(let pieces, let id):
            if let layout = own.first(where: { $0.id == id }) { made = tiles(layout); break }
            let page = CGSize(width: 1920, height: 1080)
            let places = SecondDisplayLayout.arrange(pieces, in: page).places
            made = pieces.flatMap { piece -> [WebTile] in
                guard let place = places[piece] else { return [] }
                let r = CGRect(x: place.minX / page.width, y: place.minY / page.height,
                               width: place.width / page.width, height: place.height / page.height)
                switch piece {
                // A gallery is many faces.
                case .everyone:
                    return (0..<6).map {
                        tile(CGRect(x: r.minX + CGFloat($0 % 3) * r.width / 3, y: r.minY + CGFloat($0 / 3) * r.height / 2,
                                    width: r.width / 3.1, height: r.height / 2.1), "person")
                    }
                case .speaker, .recording: return [tile(r, "person")]
                case .questions: return [tile(r, "questions")]
                case .list, .chat: return [tile(r, "chat")]
                }
            }
        }
        return Array(made.prefix(mostTiles))
    }

    // MARK: Layouts

    /// Same as my view, then exactly the Recording panel: its cards in its order, then the people "One person" opens.
    /// Never two of one id or one name.
    static func layouts(_ m: RoomModel) -> [CoHostRules.WebRoom.Layout] {
        let view = m.recordingLayoutPanel
        let own = m.room.setup?.ownLayouts ?? []
        var drawing: [RoomRecordingViewRules.Tile]?
        var audience: [WebTile] = []
        if RoomAudienceLayouts.hasScreen(m.room.setup, isOn: m.audience?.isOn == true) {
            let layout = m.audience?.show.layout ?? m.room.setup?.audience.layout ?? .room
            drawing = RoomAudienceLayouts.tiles(for: layout, own: own)
            audience = tiles(layout, own: own, recorded: nil)
        }
        let offer = RoomRecordingViewRules.offer(.of(m), chosen: m.separate?.mode, own: own, people: view?.people.count ?? 0,
                                                 audience: drawing)
        var out: [CoHostRules.WebRoom.Layout] = [.init(id: same, title: RoomRecordingViewRules.same, group: "main", tiles: [])]
        func add(_ id: String, _ title: String, _ group: String, _ drawn: [WebTile]) {
            guard !out.contains(where: { $0.id == id }) else { return }
            // A layout of the room\u{2019}s own, or a guest, may carry a name that is taken.
            var name = cut(title), n = 1
            while out.contains(where: { $0.title == name }) {
                n += 1
                name = cut(title, to: maxName - 4) + " \(n)"
            }
            out.append(.init(id: id, title: name, group: group, tiles: Array(drawn.prefix(mostTiles))))
        }
        for card in RoomRecordingViewRules.inOrder(offer.cards, own: offer.own) {
            add(layoutID(card.mode), card.title, "main", card.mode == .audience ? audience : tiles(card, own: own))
        }
        if offer.person {
            let people = view?.people ?? []
            let one = RoomRecordingViewRules.personDrawing.map { tile($0.rect, "person") }
            for person in people { add(layoutID(.person(person.id)), person.name, people.count == 1 ? "main" : "more", one) }
        }
        return out
    }

    // MARK: Displays

    enum DisplayPress {
        case give(String, RoomScreenRole, now: RoomScreenRole?)
        case laptop(RoomDisplayCard, RoomDisplayChoice)
    }

    struct Displays {
        var displays: [CoHostRules.WebRoom.Display] = []
        var choices: [CoHostRules.WebRoom.Choice] = []
        /// By display, then by choice.
        var presses: [String: [String: DisplayPress]] = [:]

        /// Its id in the table: one entry for each choice and name ("Same as Desk" is the same choice by another
        /// name). Short, as every display lists them all.
        mutating func keep(_ id: String, _ title: String, _ kind: String, _ drawn: [WebTile]) -> String {
            let key = "c." + RoomWebControls.hash(id + "\n" + title)
            if !choices.contains(where: { $0.id == key }) { choices.append(.init(id: key, title: title, kind: kind, tiles: drawn)) }
            return key
        }
    }

    private static func kind(_ show: DisplayShow) -> String {
        switch show {
        case .audience: return "audience"
        case .mine: return "mine"
        case .nothing: return "nothing"
        }
    }

    /// The Displays page: what is plugged in, the one being asked about first, then the presenters\u{2019} laptops.
    static func displays(_ m: RoomModel) -> Displays {
        var out = Displays()
        guard let audience = m.audience else { return out }
        let setup = m.room.setup ?? RoomSetup()
        let own = setup.ownLayouts
        let ready = RoomRecordingViewRules.cards(screen: true) + RoomRecordingViewRules.soloCards()
            + own.map { RoomRecordingViewRules.card($0) }
        let recorded = m.separate.flatMap { now in ready.first { $0.mode == now.mode } }.map { tiles($0, own: own) }
        var here = RoomDisplaysRules.lists(audience.known, plugged: audience.displays, asking: nil).here
        if let ask = audience.ask {
            if let at = here.firstIndex(where: { $0.displayID == ask.id }) { here.insert(here.remove(at: at), at: 0) }
            else { here.insert(RoomDisplayCard(place: .display(ask.id), name: ask.name, isHere: true), at: 0) }
        }
        for card in here {
            guard let id = card.displayID else { continue }
            let key = wire(id)
            var presses: [String: DisplayPress] = [:], offered: [String] = []
            var chosen: String?
            let asked = audience.ask?.id == id
            for option in RoomDisplayOptions.screens(setup, current: card.role) {
                let choice = out.keep(option.id, cut(option.title), kind(option.show),
                                      tiles(option.show, own: own, recorded: recorded))
                presses[choice] = .give(id, option.role, now: asked || card.show == nil ? nil : card.role)
                offered.append(choice)
                if option.chosen && card.show != nil { chosen = choice }
            }
            let shown: CoHostRules.WebRoom.Shown
            if audience.ask?.id == id {
                shown = .init(kind: "new", title: newDisplay, tiles: [])
            } else if let show = card.show {
                shown = .init(kind: kind(show), layout: chosen,
                              title: cut(RoomDisplaysRules.screenTitle(show, card.role, in: setup.myScreens)),
                              tiles: tiles(show, own: own, recorded: recorded))
            } else {
                shown = .init(kind: "nothing", title: RoomDisplaysRules.notChosen, tiles: [])
            }
            out.displays.append(.init(id: key, name: cut(card.name), at: "display", show: shown, choices: offered))
            out.presses[key] = presses
        }
        for card in RoomDisplaysRules.laptopCards(audience) {
            guard case .laptop(let slot) = card.place else { continue }
            let key = "laptop.\(slot)"
            var presses: [String: DisplayPress] = [:], offered: [String] = []
            for option in card.choices {
                let on = option == .audience
                let choice = out.keep(on ? "laptop.audience" : "nothing", option.title, on ? "audience" : "nothing", [])
                presses[choice] = .laptop(card, option)
                offered.append(choice)
            }
            let at = card.chosen == .audience ? 0 : 1
            out.displays.append(.init(id: key, name: cut(card.name), at: "laptop",
                                      show: .init(kind: at == 0 ? "audience" : "nothing", layout: offered[at],
                                                  title: card.chosen.title, tiles: []),
                                      choices: offered))
            out.presses[key] = presses
        }
        return out
    }

    // MARK: Share

    private static func screenID(_ uuid: String) -> String { "screen." + hash(uuid) }
    private static func appID(_ bundle: String) -> String { "app." + hash(bundle) }

    /// A presenter whose screen can be shown, or is.
    private static func laptops(_ m: RoomModel) -> [RoomPerson] {
        m.people.filter {
            ($0.id.hasPrefix("laptop:") || $0.id.hasPrefix("direct:")) && ($0.isSharing || $0.menu?.contains(.showScreen) == true)
        }
    }

    /// What can start with nothing to ask on this Mac. An app is offered by its name: a window\u{2019}s title can hold
    /// private words.
    static func shares(_ m: RoomModel, _ facts: RoomShareFacts) -> [CoHostRules.WebRoom.Shareable] {
        let shared = m.sharedKind
        var out: [CoHostRules.WebRoom.Shareable] = []
        var apps: [CoHostRules.WebRoom.Shareable] = []
        if facts.allowed {
            out += facts.displays.filter { !facts.taken.contains($0.id) }.map {
                .init(id: screenID($0.id), name: cut($0.name), kind: "screen",
                      on: shared == .screen && m.room.setup?.share?.display == $0.id)
            }
            let now = shared == .window ? facts.windows.first { $0.id == facts.sharedWindow }?.appID : nil
            for window in facts.windows where !window.appID.isEmpty && !apps.contains(where: { $0.id == appID(window.appID) }) {
                apps.append(.init(id: appID(window.appID), name: cut(window.app), kind: "window", on: window.appID == now))
            }
        }
        out.append(.init(id: "whiteboard", name: "Whiteboard", kind: "whiteboard", on: shared == .whiteboard))
        out += laptops(m).map { .init(id: wire($0.id), name: cut($0.name), kind: "laptop", on: $0.isSharing) }
        return Array((out + apps).prefix(mostShares))
    }

    // MARK: Into the snapshot

    static func addOperators(_ out: inout CoHostRules.WebRoom, _ m: RoomModel, _ more: RoomWebMore) {
        let shown = displays(m)
        if !shown.displays.isEmpty {
            out.can.append("display")
            out.displays = shown.displays
            out.displayChoices = shown.choices
        }
        guard m.showsControls else { return }
        let shares = shares(m, more.share)
        out.can.append("sharePick")
        out.shares = shares
        if shares.contains(where: \.on) && !out.can.contains("shareStop") { out.can.append("shareStop") }
        if m.recording != nil {
            out.can.append("pause")
        } else if m.countdown == nil {
            out.can.append("countdown")
            out.countdown = .init(seconds: m.countdownSeconds, choices: RoomSetupRules.countdownSeconds(m.countdownSeconds))
        }
        if !m.micBlocked && !m.micChoices.isEmpty { out.can.append("micPick") }
        if !m.cameraChoices.isEmpty {
            out.can.append("cameraPick")
            out.roomCameras = m.cameraChoices.map { .init(id: wire($0.id), name: cut($0.name), on: $0.isChosen) }
        }
        let second = m.secondCamera
        if !m.cameraChoices.isEmpty || second.chosen != nil {
            var list = [CoHostRules.WebRoom.Named(id: "", name: RoomSecondCameraRules.off, on: second.chosen == nil)]
            list += second.choices.map { .init(id: wire($0.id), name: cut($0.name), on: $0.isChosen) }
            if let chosen = second.chosen, let waiting = second.waiting, !list.contains(where: { $0.id == wire(chosen) }) {
                list.append(.init(id: wire(chosen), name: cut(waiting), on: true))
            }
            out.can.append("secondCamera")
            out.secondCameras = list
        }
        if m.hasCameraConnected && !more.looks.isEmpty {
            out.can.append("background")
            out.background = more.looks.map { .init(id: wire($0.id), name: cut($0.name), on: $0.isChosen) }
        }
    }

    // MARK: A press

    /// Nil when done, else why not. `now` is what the page is told as the room is.
    static func performOperators(_ command: CoHostRules.RoomCommand, now: CoHostRules.WebRoom, _ m: RoomModel,
                                 more: RoomWebMore, actions: RoomActions) -> String? {
        switch command {
        case .display(let id, let choice):
            guard let press = displays(m).presses[id]?[choice] else { return changed }
            switch press {
            case .give(let display, let role, let was):
                if role != was { actions.audience.give(display, role) }
            case .laptop(let card, let choice):
                for send in RoomDisplaysRules.press(choice, on: card, m.audience ?? RoomAudience()) {
                    switch send {
                    case .laptop(let slot): actions.audience.useLaptop(slot)
                    case .turnOffLaptop: actions.audience.turnOffLaptop()
                    }
                }
            }
        case .roomShare(let id):
            guard let item = now.shares?.first(where: { $0.id == id }) else { return changed }
            if item.on { return nil }
            switch item.kind {
            case "screen":
                guard let screen = more.share.displays.first(where: { screenID($0.id) == id }) else { return changed }
                actions.shareStep(.screen(screen.id))
            case "window":
                // The app\u{2019}s front window: the list is front to back.
                guard let window = more.share.windows.first(where: { appID($0.appID) == id }) else { return changed }
                actions.shareStep(.window(window.id))
                // Gone in between: "Which window?" is not left up on the Mac.
                actions.closeWindowChooser()
            case "whiteboard":
                actions.shareStep(.whiteboard)
            default:
                guard let person = laptops(m).first(where: { wire($0.id) == id }) else { return changed }
                actions.personMenu(person.id, .showScreen)
            }
        case .countdown(let seconds):
            guard now.countdown?.choices.contains(seconds) == true else { return changed }
            actions.chooseCountdown(seconds)
        case .micPick(let id):
            guard id.isEmpty || m.micChoices.contains(where: { $0.id == id }) else { return changed }
            actions.chooseMic(id)
        case .cameraPick(let id):
            guard let camera = m.cameraChoices.first(where: { wire($0.id) == id }) else { return changed }
            actions.chooseCamera(camera.id)
        case .secondCamera(let id):
            guard let listed = now.secondCameras?.first(where: { $0.id == id }) else { return changed }
            if listed.on { return nil }
            if id.isEmpty { actions.chooseSecondCamera(nil); return nil }
            guard let camera = m.secondCamera.choices.first(where: { wire($0.id) == id }) else { return changed }
            actions.chooseSecondCamera(camera.id)
        case .background(let id):
            guard let look = more.looks.first(where: { wire($0.id) == id }) else { return changed }
            if !look.isChosen { actions.chooseLook(look.id) }
        default:
            return cannot
        }
        return nil
    }

    /// What the host is told a helper did; nil for what has no line.
    static func helperLine(_ command: CoHostRules.RoomCommand, by name: String, model m: RoomModel) -> String? {
        let did: String
        switch command {
        case .layout: did = "changed the recording layout"
        case .display(let id, _):
            let display = displays(m).displays.first { $0.id == id }?.name
            did = "changed what \(display ?? "a display") shows"
        case .audience, .audiencePart, .audienceReactions: did = "changed the audience screen"
        case .recordingReactions: did = "changed the recording"
        case .shownReactions: did = "changed which reactions are shown"
        case .lowerHand: did = "lowered a hand"
        case .roomShare, .shareStart, .shareAgain: did = "changed what is shared"
        case .shareStop: did = "stopped sharing"
        case .countdown: did = "changed the countdown"
        case .micPick: did = "changed the microphone"
        case .cameraPick: did = "changed the camera"
        case .secondCamera: did = "changed the second camera"
        case .stopSecondCamera: did = "stopped the second camera"
        case .background: did = "changed the background"
        default: return nil
        }
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(who.isEmpty ? "A helper" : cut(who, to: 40)) \(did)."
    }
}

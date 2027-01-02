//
//  LiveAudiencePicture.swift
//  Greenroom Rooms
//
//  Keeps what is on the audience screen: decides it from the room's model, draws the page when its words change,
//  and tells `RoomAudienceFeed` whose pictures go where while People is up.
//

import AppKit
import CoreImage
import SwiftUI

@MainActor final class LiveAudiencePicture {
    let coordinator: CoordinatorController
    /// Set on the second one, which draws the picture of Next: the same decisions and the same page, handed here and
    /// to nothing of the screen, the recording or a laptop (`LiveAudienceNext`).
    var next: ((RoomAudienceFeed.Content) -> Void)?
    var isNext: Bool { next != nil }
    /// For Next: its layout has people in it.
    var ownPeople = false
    /// An own layout the screen keeps as it was until Next is taken.
    var held: RoomOwnLayout?
    private var roomID: UUID?
    private(set) var show = RoomAudienceShow()
    /// Blank, and a share that went up by itself: never kept.
    private var now = RoomAudienceNow()
    private var there: Set<RoomAudiencePart> = []
    private var shareHold = RoomAudienceHold()
    private var recordingHold = RoomAudienceHold()
    private var peopleHold = RoomAudienceHold()
    private var holdTimer: Timer?
    var faces = RoomAudienceFaces()
    var auto = RoomAudienceAuto()
    /// What was last up, which a press under Auto starts from.
    private var up: Set<RoomAudiencePart> = []
    /// A held picture's time is up: the page is to be decided again.
    var again: () -> Void = {}
    /// The chat lines that stay off the screen, and those taken off since.
    private var chat = RoomAudienceChat()
    private var chatRemoved: Set<String> = []
    /// The page says the shown question itself, so the overlay adds none (`RoomOverlayRules`).
    private(set) var layoutShowsQuestion = false
    private(set) var pageGround: String?
    var drawn: AudienceScreenContent?
    var under: CIImage?
    var over: CIImage?
    /// Everything on its way from where it was: the page under it fades across as it goes.
    var glide: (from: AudienceScreenContent, under: CIImage, started: Date, time: TimeInterval)?
    var glideClock: Timer?, chatArrives = LiveAudienceChat()
    /// Reactions rising over the page; empty while the screen\u{2019}s Reactions switch is off.
    private var floats = RoomFloats()
    private var floatsGone: Timer?
    private let painter = RoomFloatPainter()
    var wantsPeople = false
    let laptopOut: RoomLaptopOut

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        laptopOut = RoomLaptopOut(coordinator: coordinator)
    }

    /// Room settings changed what is wanted.
    func set(_ wanted: RoomAudienceShow) {
        if wanted.layout != show.layout { auto = RoomAudienceAuto() }
        show = wanted
        now.blank = false
    }

    /// Next\u{2019}s picture starts from where the screen is: what has been said and heard, and what is held.
    func adopt(_ screen: LiveAudiencePicture, show got: RoomAudienceShow, first: Bool) {
        roomID = screen.roomID
        show = got
        now = RoomAudienceNow()
        (chat, chatRemoved, faces) = (screen.chat, screen.chatRemoved, screen.faces)
        (shareHold, recordingHold, peopleHold) = (screen.shareHold, screen.recordingHold, screen.peopleHold)
        if first { auto = screen.auto }
        if hall == nil { hall = screen.hall }
    }

    func open(_ id: UUID, show kept: RoomAudienceShow) {
        roomID = id
        show = kept
        rest()
    }

    func close() {
        stopGlide(); chatArrives.clear()
        tapRecording(false)
        tapRoom(false)
        askForPeople(false)
        if isNext {
            coordinator.setRoomAudienceNext(nil)
        } else {
            RoomAudienceFeed.shared.content = nil
            coordinator.setAudienceLayout(nil)
            laptopOut.end()
        }
        auto = RoomAudienceAuto(); up = []
        roomID = nil; drawn = nil; under = nil; over = nil
        floats = RoomFloats(); ownContent = nil; floatsGone?.invalidate(); floatsGone = nil
        chat = RoomAudienceChat(); chatRemoved = []
        holdTimer?.invalidate(); holdTimer = nil
        shareHold = RoomAudienceHold(); recordingHold = RoomAudienceHold(); peopleHold = RoomAudienceHold()
        faces = RoomAudienceFaces()
        decoded = nil
        hall = nil; hallAsked = false
    }

    func press(_ part: RoomAudiencePart) {
        // Auto and an own layout have no parts of their own: what is up is what a press changes.
        if show.pick != nil { show.wanted = up; show.pick = nil }
        RoomAudienceRules.press(part, &show, &now, there: there)
    }

    /// Blank and Turn it off are for now only; this undoes Blank.
    func rest() { now = RoomAudienceNow() }
    func blank() { now.blank = true; now.brought = false }

    func takeOff(_ id: String) { chatRemoved.insert(id) }
    /// Back in its own place in time: the lines are the chat\u{2019}s, less these.
    func putBack(_ id: String) { chatRemoved.remove(id) }

    /// The reactions that are to rise now (`RoomReactionsOut`).
    func rise(_ floats: RoomFloats) {
        guard floats != self.floats else { return }
        self.floats = floats
        if !now.blank { laptopOut.rise(floats) }
        if drawn != nil { put() } else if let own = ownContent { RoomAudienceFeed.shared.content = withFloats(own.content, own.parts) }
    }

    /// An own layout\u{2019}s page, kept so reactions can be put over it between the room\u{2019}s draws.
    var ownContent: (content: RoomAudienceFeed.Content, parts: RoomFloatParts)?

    /// `content` with them over it while any is up, and one timer to take them off again.
    func withFloats(_ content: RoomAudienceFeed.Content, _ parts: RoomFloatParts) -> RoomAudienceFeed.Content {
        var out = content
        floatsGone?.invalidate()
        floatsGone = nil
        let time = ProcessInfo.processInfo.systemUptime
        guard !now.blank, let until = floats.until(after: time) else { return out }
        let (painter, floats, page) = (painter, floats, content.size)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        out.rising = { base in
            painter.draw(floats, at: ProcessInfo.processInfo.systemUptime, page: page, parts: parts, still: still, over: base)
        }
        floatsGone = Timer.scheduledTimer(withTimeInterval: until - time + 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.drawn != nil { self.put() }
                else if let own = self.ownContent { RoomAudienceFeed.shared.content = self.withFloats(own.content, own.parts) }
            }
        }
        return out
    }

    /// Decides what goes up, fills the card's part of `audience`, and puts it on the screen while `on`.
    func write(into audience: inout RoomAudience, from m: RoomModel, facts raw: RoomAudienceFacts, on: Bool,
               talking: Set<String> = [], laptopChat: Bool = false, display: CGSize? = nil, laptop: RoomLaptopTake? = nil) {
        let size = AudienceScreenLayout.page(for: display ?? laptop?.shape ?? .zero)
        // Up on a display of this Mac, or on a presenter\u{2019}s laptop that is sent the picture.
        let live = on || laptop != nil
        laptopOut.take = laptop
        audience.chatRemoved = chatRemoved
        audience.pageShape = size.width / size.height
        let time = ProcessInfo.processInfo.systemUptime
        var facts = raw
        facts.sharing = shareHold.holds(raw.sharing, at: time)
        facts.separateRecording = recordingHold.holds(raw.separateRecording, at: time) && m.separate != nil
        facts.people = peopleHold.holds(raw.people, at: time)
        lookAgain(at: time)
        there = RoomAudienceRules.there(facts)
        RoomAudienceRules.follow(&now, show.wanted, there, board: facts.board)
        // A share goes up by itself only where the choice is a set of parts.
        if show.pick != nil { now.brought = false }
        let layout = show.layout
        var layouts = m.room.setup?.ownLayouts ?? []
        if let held, let at = layouts.firstIndex(where: { $0.id == held.id }) { layouts[at] = held }
        var own: RoomOwnLayout?
        /// What is chosen and there, Blank aside: what a recording that follows this screen records.
        var chosen = RoomAudienceRules.shown(show.wanted, there, RoomAudienceNow(brought: now.brought))
        switch layout {
        case .auto:
            var seen = facts
            if facts.board && now.boardHeld { seen.sharing = false }
            let remote = Set(m.participants.filter { !$0.isYou }.map(\.id))
            chosen = auto.parts(seen, talking: talking.intersection(remote), question: facts.questionUp,
                                now: time, present: remote).intersection(there)
        case .own(let id):
            own = layouts.first { $0.id == id }
            chosen = own == nil ? there.intersection([.room]) : []
        default: break
        }
        lookAgain(at: time)
        let picked = show.pick != nil
        let lit = picked ? (now.blank ? [] : chosen) : RoomAudienceRules.shown(show.wanted, there, now)
        up = lit
        if now.blank { own = nil }
        let takes = own == nil && RoomAudienceRules.questionTakesPage(lit, facts)
        audience.facts = facts
        audience.sentence = RoomAudienceLayouts.sentence(layout, lit: lit, own: layouts, separate: m.separate != nil,
                                                         talker: m.onStage.first { $0.id == auto.person }?.name)
        if !isNext { follow(layout, chosen, layouts, facts, m) }
        audience.show = show
        audience.lit = lit
        (audience.offered, audience.waiting) = RoomAudienceRules.tiles(show.wanted, there, now, separate: m.separate != nil)
        pageGround = own?.ground
        layoutShowsQuestion = RoomOverlayRules.layoutShowsQuestion(
            lit: lit, takesPage: takes, ownHolds: own?.parts.contains { $0.known == .question || $0.known == .list } == true,
            innerHolds: coordinator.program?.questionParts ?? (false, false))
        audience.questionIsUp = facts.questionUp && layoutShowsQuestion

        // Beside the slides on a presenter\u{2019}s big screen it is the chat alone.
        let ownChat = own?.parts.contains { $0.known == .chat } == true
        let beside = laptopChat && show.laptopChat(own: layouts)
        let chatUp = (live && (lit.contains(.chat) || ownChat)) || beside
        chat.follow(wantedOnScreen: (live && (show.wanted.contains(.chat) || ownChat)) || beside, m.chat)
        let host = coordinator.zoomChatClient.myName ?? coordinator.roomFaces.ownerName
        var lines = chatUp ? RoomFaceRules.named(RoomAudienceRules.screenLines(m.chat, before: chat.before ?? [], removed: chatRemoved), host: host) : []
        audience.chatLines = lines
        audience.chatShown = chatUp

        tapRecording(live && lit.contains(.recording))
        tapRoom(live && lit.contains(.room))
        roomTap.hold(facts.board && now.boardHeld)

        // Every time: the program drops what it has when the layout goes.
        if isNext {
            coordinator.setRoomAudienceNext(own, chat: lines, code: facts.askReason == nil, roomName: m.room.name, page: size)
        } else {
            coordinator.setAudienceLayout(live ? own : nil, chat: lines, code: facts.askReason == nil, roomName: m.room.name)
        }

        guard live else {
            askForPeople(false)
            RoomAudienceFeed.shared.content = nil
            drawn = nil; ownContent = nil
            chatArrives.clear(); laptopOut.end()
            stopGlide()
            return
        }
        // The board was up before there was a picture of the room without it: nothing of the room goes up.
        let parts = facts.board && now.boardHeld && roomTap.newest == nil ? lit.subtracting([.room]) : lit
        // A ready-made set that was chosen keeps its places (`RoomPlaceholder`); Auto and the whole pictures follow.
        var kept = parts
        if case .parts(let wanted) = layout, !now.blank { kept = RoomPlaceholder.kept(wanted, lit: parts) }
        var page = AudienceScreenContent(parts: kept, questionTakesPage: takes, roomName: m.room.name)
        page.empty = kept.subtracting(parts)
        page.page = size
        if let own {
            put(own, page: page)
            if !isNext { laptopOut.show(nil, parts: RoomFloatParts(), page: page.page, onlyScreen: false, preview: !on) }
            return
        }
        if facts.askReason == nil {
            page.link = QuestionsService.shared.joinLink
            page.code = m.code
            page.address = QuestionsService.shared.joinAddress
        }
        if lit.contains(.people) { page.people = people(m, lit, talking: talking, at: time) }
        if case .parts = layout, !now.blank {
            if page.parts.contains(.code), page.link == nil { page.empty.insert(.code) }
            if page.parts.contains(.people), page.people.isEmpty { page.empty.insert(.people) }
        }
        page.question = m.questionOnScreen
        page.questions = m.questions.sorted { ($0.isOnScreen ? 1 : 0, $0.votes) > ($1.isOnScreen ? 1 : 0, $1.votes) }
        page.tints = Dictionary(m.people.map { ($0.name, $0.tint) }, uniquingKeysWith: { first, _ in first })
        for line in lines where line.mine { page.tints[line.name] = RoomPersonColours.you }
        if !parts.isDisjoint(with: [.recording, .room]) {
            page.screenAspect = DirectorRules.programSize.width / DirectorRules.programSize.height
        } else if parts.contains(.picture), !kept.contains(.sharedScreen),
                  let picture = screenPicture(audience.pictures.first { $0.id == audience.picture }) {
            page.picture = picture
            page.screenAspect = CGFloat(picture.image.width) / CGFloat(max(picture.image.height, 1))
        } else if lit.contains(.sharedScreen) {
            let old = drawn.flatMap { $0.parts.contains(.sharedScreen) ? $0.screenAspect : nil }
            if let screen = coordinator.program?.projectorScreen()?.extent, screen.width > 0, screen.height > 0 {
                page.screenAspect = (screen.width / screen.height * 100).rounded() / 100
            }
            // A change of shape under 2% is not worth moving for, and a dropped picture keeps its shape.
            if let old, coordinator.program?.projectorScreen() == nil || abs(old - page.screenAspect) < old * 0.02 {
                page.screenAspect = old
            }
        }
        let places = page.places
        lines = lines.suffix(AudienceText.chatMost)
        audience.chatShown = places.page == .chat || places.chat != nil || beside
        page.chat = lines; page.chatApart = !lines.isEmpty
        page.faces = RoomFaceShelf.shared.revision
        if case .parts = layout, lines.isEmpty, page.parts.contains(.chat) { page.empty.insert(.chat) }
        if page.isResting { page.hall = restingHall() }
        if page != drawn {
            let old = drawn, oldUnder = under
            chatArrives.follow(page) { [weak self] in self?.put() }; drawn = page
            under = Self.render(page, .under)
            // Only the names are over the live pictures.
            over = places.people.isEmpty ? nil : Self.render(page, .over)
            startGlide(from: old, under: oldUnder, to: page)
            put()
        }
        // Only those in view are offered to take off.
        audience.chatLines = places.page == .chat || places.chat != nil ? lines.filter { chatArrives.inView.contains($0.id) } : lines
        // The room\u{2019}s picture wants its people too, with the room\u{2019}s own window out of sight.
        askForPeople(!page.people.isEmpty || parts.contains(.room))
        if !isNext { tellLaptop(preview: !on) }
    }

    /// The page of parts as it was last put up, and for the laptop that has it.
    var made: RoomAudienceFeed.Content?

    private func tellLaptop(preview: Bool) {
        guard let drawn, let made else { return }
        laptopOut.show(made, parts: RoomAudienceRising.parts(drawn, program: coordinator.program), page: drawn.page,
                       onlyScreen: drawn.parts == [.sharedScreen], preview: preview)
    }

    /// The recording that follows this screen is given its layout; with none, your view.
    private func follow(_ layout: RoomAudienceLayout, _ showing: Set<RoomAudiencePart>, _ own: [RoomOwnLayout],
                        _ facts: RoomAudienceFacts, _ m: RoomModel) {
        // Got ready counts too: Next draws that layout.
        guard coordinator.roomRecordingMode == .audience || coordinator.roomRecordingNext == .audience else { return }
        let picture = m.room.setup?.screenPicture.map(RoomPictureRules.key)
        // Auto has the one who is talking beside the screen.
        let made = RoomAudienceLayouts.recorded(layout, showing: showing, own: own, picture: picture,
                                                people: layout == .auto && facts.sharing ? 1 : 9)
        // Not while the room is being drawn: the engine publishes.
        DispatchQueue.main.async { [weak coordinator = self.coordinator] in
            MainActor.assumeIsolated { coordinator?.roomFollowedLayout = made }
        }
    }

    private var hall: RoomScreenPicture?
    private var hallAsked = false

    /// The empty hall behind the room's name. Read off the main thread: the page is the plain one until it is here.
    private func restingHall() -> RoomScreenPicture? {
        if hall == nil, !hallAsked {
            hallAsked = true
            Task { [weak self] in
                let image = await RoomsArt.auditorium.decoded(longSide: RoomsArt.widest)
                guard let self, self.hallAsked, let image else { return }
                self.hall = RoomScreenPicture(id: RoomsArt.auditorium.rawValue, image: image)
                self.again()
            }
        }
        return hall
    }

    private var decoded: RoomScreenPicture?

    /// Decoded once, at no more than a big page needs.
    private func screenPicture(_ item: RoomPictureItem?) -> RoomScreenPicture? {
        guard let item else { return nil }
        if decoded?.id != item.id {
            decoded = RoomPictureStore.picture(at: item.url, longSide: 2560).map { RoomScreenPicture(id: item.id, image: $0) }
        }
        return decoded
    }

    private func lookAgain(at time: TimeInterval) {
        holdTimer?.invalidate()
        holdTimer = nil
        let holding = shareHold.isWaiting(at: time) || recordingHold.isWaiting(at: time) || peopleHold.isWaiting(at: time)
        let waits = [holding ? RoomAudienceHold.seconds : nil, auto.wakes(after: time).map { $0 - time }].compactMap { $0 }
        guard let wait = waits.min() else { return }
        holdTimer = Timer.scheduledTimer(withTimeInterval: wait + 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.again() }
        }
    }

    private static let glideTime: TimeInterval = 0.4

    /// Something added, taken off or of another shape: what stays glides to its new place and what is new fades in.
    /// With Reduce Motion the feed cross-fades instead.
    private func startGlide(from old: AudienceScreenContent?, under: CIImage?, to new: AudienceScreenContent) {
        stopGlide()
        guard !isNext, let old, let under, old.page == new.page,
              old.places != new.places || old.parts != new.parts || old.empty != new.empty
                || old.questionTakesPage != new.questionTakesPage,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // Something starting in its own place only fades in, quicker than a move.
        glide = (old, under, Date(), old.places == new.places && old.parts == new.parts ? 0.25 : Self.glideTime)
        glideClock = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.put() }
        }
    }

    let recordingTap = RoomRecordingTap()
    /// The program the tap is on: a room that reopens as a call has another.
    private weak var tapped: ProgramCompositor?

    /// Takes the recorder's own picture while the screen is to show it, and lets it go when not.
    private func tapRecording(_ wanted: Bool) {
        let program = wanted ? coordinator.program : nil
        guard program !== tapped else { return }
        tapped?.removeSink(recordingTap)
        recordingTap.drop()
        program?.addSink(recordingTap)
        tapped = program
    }

    let roomTap = RoomViewTap()
    private weak var roomTapped: ProgramCompositor?

    /// The room\u{2019}s own picture, the same way.
    private func tapRoom(_ wanted: Bool) {
        let program = wanted ? coordinator.program : nil
        guard program !== roomTapped else { return }
        roomTapped?.removeMyViewSink(roomTap)
        roomTap.drop()
        program?.addMyViewSink(roomTap)
        roomTapped = program
    }

    func stopGlide() {
        glideClock?.invalidate()
        glideClock = nil
        glide = nil
    }

    private static func render(_ page: AudienceScreenContent, _ layer: AudienceScreenView.Layer) -> CIImage? {
        RoomAudienceFeed.picture(of: AudienceScreenView(content: page, layer: layer), size: page.page)
    }

    /// People up: their pictures are asked of the meeting. The projector takes each newest one as it draws.
    func askForPeople(_ wanted: Bool) {
        // Next asks for its people itself, behind everyone on air.
        guard !isNext, wanted != wantsPeople else { return }
        wantsPeople = wanted
        if wanted { RoomPeopleScreenDemand.askers.insert("audience screen") }
        else { RoomPeopleScreenDemand.askers.remove("audience screen") }
        coordinator.syncDirectorFeed()
    }
}

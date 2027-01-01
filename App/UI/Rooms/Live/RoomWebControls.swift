//
//  RoomWebControls.swift
//  Greenroom Rooms
//
//  The room's controls on the web (plans/rooms/reports/d26-web-controls.md), pure: what the snapshot says is made
//  from the room as it is on screen, and a web press is checked against that same snapshot, then done with the
//  room's own `RoomActions`. So the web is offered only what the Mac offers, and presses it the same way.
//  Tests: `Tests/RoomWebControlsTests.swift`.
//

import Foundation

/// What Share would start, or what is shared now.
struct RoomWebShare: Equatable {
    var id: String
    var name: String
    var on = false
    var step: RoomShareStep? = nil
}

enum RoomWebControls {
    static let cannot = "The Mac can\u{2019}t do that right now."
    static let changed = "That changed. Press again."
    static let hostOnly = "Only the host can do that."
    static let operatorOnly = "Only an operator can do that."
    static let hostRemoves = "Only the host can remove an operator."
    static let gone = "They are not in the room any more."
    static let nobodyWaiting = "Nobody is waiting any more."
    static let same = "same"

    static let maxPeople = 100, maxDoor = 50, maxChatLines = 40, maxName = 80

    /// An id as the service reads one; anything else stands as its hash.
    static func wire(_ id: String) -> String {
        let plain = !id.isEmpty && id.utf8.count <= 64
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_.:-".contains($0)) }
        return plain ? id : "x." + hash(id)
    }

    static func hash(_ text: String) -> String {
        String(text.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }, radix: 16)
    }

    // MARK: Share

    /// What the room last shared, when it could start now with nothing to ask on this Mac; or what is shared.
    static func share(_ m: RoomModel, facts: RoomShareFacts) -> RoomWebShare? {
        let kept = m.room.setup?.share
        if m.iAmSharing {
            let name = RoomKeptShare.line(kept)
            return RoomWebShare(id: "on." + hash(name), name: name, on: true)
        }
        guard let kept, !facts.trouble, !facts.choosing else { return nil }
        if kept.what == .whiteboard {
            return RoomWebShare(id: "whiteboard", name: "Whiteboard", step: .whiteboard)
        }
        guard facts.allowed else { return nil }
        switch kept.what {
        case .screen:
            guard let screen = facts.screen(kept.display) else { return nil }
            return RoomWebShare(id: "screen." + hash(screen.id), name: screen.name, step: .screen(screen.id))
        case .window:
            guard let window = RoomShareAsk.window(kept, in: facts.windows) else { return nil }
            let name = window.title.isEmpty ? window.app : "\(window.app): \(window.title)"
            return RoomWebShare(id: "window." + hash(window.id + "\n" + name), name: name, step: .window(window.id))
        case .whiteboard: return nil
        }
    }

    // MARK: The snapshot

    static func make(_ m: RoomModel, hostName: String, share: RoomWebShare?, more: RoomWebMore = .init()) -> CoHostRules.WebRoom {
        var out = CoHostRules.WebRoom()
        let up = m.phase != .opening
        func can(_ word: String) { out.can.append(word) }

        if up && !m.micBlocked && m.showsControls {
            can("mic")
            out.micOn = m.micOn
        }
        let door = atTheDoor(m).prefix(maxDoor).map {
            CoHostRules.WebRoom.Waiting(id: wire($0.knock.id), name: cut($0.knock.name), waiting: $0.waiting ? true : nil)
        }
        if up && !door.isEmpty { can("door"); out.door = Array(door) }
        if up && m.room.autoAdmit == true { out.straightIn = true }
        if up && m.offersMuteEveryone { can("muteEveryone") }
        if up && m.offersSecurity {
            can("lock"); can("whoShares")
            out.locked = m.locked
            out.onlyHostShares = m.onlyYouShare
        }

        // Hands first, in the order they went up.
        let others = byHand(listed(m)).map { person in
            let menu = up && !person.isAway && !person.isYourDevice ? person.menu ?? [] : []
            // Your own gear, and somebody still on the way in, are only listed.
            let listedOnly = person.isYourDevice || person.place == RoomHelperCodeRules.joining
            return CoHostRules.WebRoom.Person(
                id: wire(person.id), name: cut(person.name),
                role: listedOnly ? "" : person.helperRole.map { $0 == .operatorRole ? CoHostRules.roleOperator : CoHostRules.roleModerator } ?? "",
                micOn: person.micOn, remove: up && !listedOnly && person.menu?.contains(.remove) == true ? true : nil,
                away: person.isAway ? true : nil,
                sound: menu.contains(.mute) ? "mute" : menu.contains(.askUnmute) ? "ask" : nil,
                video: menu.contains(.stopVideo) ? "stop" : menu.contains(.askVideo) ? "ask" : nil,
                tier: person.tier == .team ? "team" : nil,
                device: device(person, in: m),
                // The Mac\u{2019}s own "Stop using this camera", where the row has it.
                stop: up && device(person, in: m) == "camera" && person.menu?.contains(.stopCamera) == true ? true : nil,
                reaction: person.reaction, hand: person.hand,
                lowerHand: menu.contains(.lowerHand) ? true : nil)
        }
        if !others.isEmpty {
            var you = CoHostRules.WebRoom.Person(id: "you", name: cut(hostName), you: true, micOn: m.micOn)
            you.reaction = m.people.first(where: \.isYou)?.reaction
            out.people = Array(([you] + others).prefix(maxPeople))
            if out.people?.contains(where: { $0.remove == true }) == true { can("remove") }
            if out.people?.contains(where: { $0.sound != nil || $0.video != nil }) == true { can("personMedia") }
            if out.people?.contains(where: { $0.stop == true }) == true { can("stopSecondCamera") }
        }

        if up && m.showsControls, let share {
            can(share.on ? "shareStop" : "shareStart")
            out.share = .init(id: share.id, name: cut(share.name), on: share.on)
        }

        let layouts = layouts(m)
        if up && layouts.count > 1 {
            can("layout")
            out.layouts = layouts
            out.layout = m.separate.map { layoutID($0.mode) } ?? same
        }

        if up, let audience = m.audience {
            let live = audience.isOn || onLaptop(audience)
            // Turned on only where the Mac would not ask which screen, or what for.
            // A display not met yet is answered on this Mac; one that was the audience\u{2019}s may be turned on from here.
            var wasAudience = false
            if case .audience = audience.ask?.last { wasAudience = true }
            let turnsOn = audience.displays.count == 1 && (audience.ask == nil || wasAudience)
            let parts = live || !audience.displays.isEmpty ? audience.offered.map {
                CoHostRules.WebRoom.Part(id: $0.rawValue, title: $0.title,
                                              on: audience.lit.contains($0) || audience.waiting.contains($0))
            } : []
            if live || turnsOn { can("audience") }
            if !parts.isEmpty { can("audiencePart") }
            if live || turnsOn || !parts.isEmpty { out.audience = .init(on: live, parts: parts) }
        }

        if up {
            can("chat")
            // By `toEveryone`, never by the lack of a name: a panelist-only or waiting-room line has none (n2-V12, 1).
            out.chat = m.chat.filter { $0.toEveryone && $0.privateWith == nil }.suffix(maxChatLines).map {
                CoHostRules.WebRoom.Line(
                    id: wire($0.id), name: cut($0.name),
                    text: cut($0.text.isEmpty ? $0.file?.name ?? "" : $0.text, to: CoHostRules.RoomCommand.maxChatText),
                    at: $0.at.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0, mine: $0.mine)
            }
        }
        if up && m.questionsSignIn == nil { can("questions") }
        if m.countdown != nil { can("cancelCountdown") }
        if up && m.isRecording && m.showsControls { can("mark") }

        out.alert = (m.problem?.away ?? (m.notice?.kind == .cameraBlocked ? m.notice?.title : nil)).map { cut($0, to: 200) }
        if up, m.asksShare, let card = m.shareAsk, let ask = ask(card, share: share) {
            can("shareAsk")
            out.ask = ask
        }
        out.saved = saved(m)
        // The room\u{2019}s own offer, read off its message place: said here only while it is said there.
        if up, let toast = m.toast, toast.button == RoomShareAgain.button {
            can("shareAgain")
            out.again = cut(toast.text, to: CoHostRules.RoomCommand.maxAgain)
        }

        if up { addOperators(&out, m, more) }
        out.previews = CoHostRules.previews(audienceDrawnHere: up && m.audience?.drawnHere == true)
        if up { addReactions(&out, m) }

        can("close")
        let words = m.closeSheet
        out.close = .init(token: "c." + hash(words.title + "\n" + words.text + "\n" + words.button),
                          title: words.title, text: words.text, button: words.button)
        return out
    }

    /// The waiting card, with only the answers that ask nothing more at the Mac: no window to choose, and no share
    /// macOS or anything else is in the way of.
    private static func ask(_ card: RoomShareCard, share: RoomWebShare?) -> CoHostRules.WebRoom.Ask? {
        let records = card.title == RoomShareAsk.recordTitle
        let choices = ([card.main].compactMap { $0 } + card.others).filter {
            switch $0 {
            case .chooseWindow: return false
            case .share, .start: return records || share?.step != nil
            case .recordWithout, .notNow, .wholeScreen: return true
            }
        }
        guard !choices.isEmpty else { return nil }
        let buttons = choices.map {
            CoHostRules.WebRoom.Ask.Button(id: "\($0)", title: $0.title, main: $0 == card.main ? true : nil)
        }
        let what = cut(card.what, to: 200), note = card.note.map { cut($0, to: 200) }
        let id = "q." + hash([card.title, what, note ?? ""].joined(separator: "\n") + buttons.map(\.id).joined())
        return .init(id: id, title: card.title, what: what, note: note, record: card.owes, buttons: buttons)
    }

    /// Only once the Mac has its file, read how long it plays, and nothing newer is rolling.
    private static func saved(_ m: RoomModel) -> CoHostRules.WebRoom.Saved? {
        guard !m.isRecording, m.countdown == nil else { return nil }
        if m.notSaved { return .init(id: "none", seconds: 0, failed: true) }
        // A file that has since been moved or deleted is not news: nothing is said of it.
        guard let take = m.justSaved, take.problem != .missing else { return nil }
        return .init(id: "s." + hash(take.id), seconds: take.seconds, failed: take.problem == .damaged ? true : nil)
    }

    /// Cut the way the service counts (UTF-16), never through a character.
    static func cut(_ text: String, to limit: Int = maxName) -> String {
        var out = "", length = 0
        for character in text {
            length += character.utf16.count
            if length > limit { break }
            out.append(character)
        }
        return out
    }

    /// People at the call\u{2019}s door and the link\u{2019}s. A laptop asking to present and a helper asking to help are not.
    private static func atTheDoor(_ m: RoomModel) -> [(knock: RoomKnock, waiting: Bool)] {
        (m.knocks.map { ($0, false) } + m.waiting.map { ($0, true) })
            // Being let in: the page has no busy button, so their row goes until it is done or has failed.
            .filter { !$0.0.lettingIn && $0.0.turningAway == nil && ($0.0.id.hasPrefix("zoom:") || $0.0.id.hasPrefix("direct:")) }
    }

    /// What a row of your own gear is: the second camera, chosen whether or not its picture is there yet (your phone
    /// by the code is nothing else), or a paired phone that is not it.
    private static func device(_ person: RoomPerson, in m: RoomModel) -> String? {
        if person.isSecondCamera || person.id == RoomSecondCameraRules.person || m.secondCamera.chosen == person.id { return "camera" }
        guard person.isYourDevice, !person.isCrew else { return nil }
        return person.id.hasPrefix("direct:") ? "camera" : "phone"
    }

    /// Everyone but you, the team included: your own console on the web is you.
    private static func listed(_ m: RoomModel) -> [RoomPerson] {
        m.people.filter {
            !$0.isYou && !($0.isCrew && !$0.isAway && $0.menu == [.remove] && $0.place != RoomHelperCodeRules.joining)
        }
    }

    static func onLaptop(_ audience: RoomAudience) -> Bool {
        audience.laptop?.live != nil || audience.laptop?.lost != nil
    }

    static func layoutID(_ mode: RoomRecordingMode) -> String {
        if case .person(let id) = mode { return "person.\(id)" }
        return mode.kept
    }

    private static func layoutMode(_ id: String) -> RoomRecordingMode {
        if id.hasPrefix("person."), let n = UInt32(id.dropFirst("person.".count)) { return .person(n) }
        return RoomRecordingMode(kept: id)
    }

    // MARK: A press

    /// Checked again against the room as it is now, then done the way the same press on the Mac is. A destructive
    /// one was confirmed on the web page, so nothing is asked here.
    static func perform(_ command: CoHostRules.RoomCommand, from sender: CoHostRules.RoomSender, model m: RoomModel,
                        hostName: String, share: RoomWebShare?, more: RoomWebMore = .init(), actions: RoomActions,
                        after: () -> RoomModel? = { nil }) -> CoHostRules.RoomOutcome {
        let needs = command.needs
        if needs.who == .owner && !sender.owner { return .refused(hostOnly) }
        if needs.who == .operatorRole && !sender.owner && sender.role != CoHostRules.roleOperator { return .refused(operatorOnly) }
        let now = make(m, hostName: hostName, share: share, more: more)
        guard now.can.contains(needs.can) else { return .refused(cannot) }

        switch command {
        case .mic(let on):
            actions.setMic(on)
        case .door(let allow, let ids):
            // Only those the page showed, never whoever came since.
            let there = atTheDoor(m).map(\.knock.id).filter { ids.contains(wire($0)) }
            guard !there.isEmpty else { return .refused(nobodyWaiting) }
            if !allow { there.forEach(actions.notNow) }
            else if there.count == 1 { actions.letIn(there[0]) }
            else { actions.letAllIn(there) }
        case .muteEveryone:
            actions.muteEveryone()
        case .lock(let on):
            actions.setLocked(on)
        case .onlyHostShares(let on):
            actions.setOnlyYouShare(on)
        case .remove(let id):
            guard let person = listed(m).first(where: { wire($0.id) == id }), !person.isYourDevice,
                  person.place != RoomHelperCodeRules.joining, person.menu?.contains(.remove) == true
            else { return .refused(gone) }
            if person.helperRole == .operatorRole && !sender.owner { return .refused(hostRemoves) }
            actions.removeConfirmed(person.id)
        case .personMedia(let id, let what):
            guard let person = listed(m).first(where: { wire($0.id) == id }), !person.isYourDevice else { return .refused(gone) }
            let entries: [String: RoomPersonMenu] = ["mute": .mute, "askUnmute": .askUnmute, "stopVideo": .stopVideo, "askVideo": .askVideo]
            guard let entry = entries[what], person.menu?.contains(entry) == true else { return .refused(changed) }
            actions.personMenu(person.id, entry)
        case .stopSecondCamera:
            guard let row = now.people?.first(where: { $0.stop == true }),
                  let person = listed(m).first(where: { wire($0.id) == row.id }) else { return .refused(changed) }
            actions.personMenu(person.id, .stopCamera)
        case .lowerHand(let id):
            guard let person = listed(m).first(where: { wire($0.id) == id }), person.menu?.contains(.lowerHand) == true
            else { return .refused(changed) }
            actions.personMenu(person.id, .lowerHand)
        case .audienceReactions(let on):
            actions.setAudienceReactions(on)
        case .recordingReactions(let on):
            actions.setRecordingReactions(on)
        case .shownReactions(let list, let everything):
            actions.setShownReactions(RoomShownReactions(list: list, everything: everything))
        case .shareStart(let id):
            guard let share, share.id == id, let step = share.step else { return .refused(changed) }
            actions.shareStep(step)
        case .shareStop:
            actions.stopShare()
        case .layout(let id):
            guard now.layouts?.contains(where: { $0.id == id }) == true else { return .refused(changed) }
            guard id != now.layout else { break }
            if id == same { actions.recordSeparately(false) } else { actions.chooseRecordingMode(layoutMode(id)) }
        case .audience(let on):
            guard let audience = m.audience, on != now.audience?.on else { break }
            if on {
                guard let screen = audience.displays.first else { return .refused(cannot) }
                actions.audience.turnOn(screen.id)
            } else if onLaptop(audience) {
                actions.audience.turnOffLaptop()
            } else {
                actions.audience.turnOff()
            }
        case .audiencePart(let id, let on):
            guard let part = RoomAudiencePart(rawValue: id), let shown = now.audience?.parts.first(where: { $0.id == id })
            else { return .refused(changed) }
            if shown.on != on { actions.audience.press(part) }
        case .chat(let text):
            // A helper\u{2019}s line carries their name; yours from the web is yours.
            let author = sender.owner ? nil : authorName(sender)
            let sent = author.map { actions.sayToEveryoneAs(text, $0) } ?? actions.sayToEveryone(text)
            if !sent { return .refused(RoomChatRules.notSentWords) }
        // Answered later, once the presenter has it: `CoHostService.roomPresenterSay`.
        case .presenterChat:
            return .refused(cannot)
        case .questions(let on):
            actions.setQuestionsConfirmed(on)
        case .cancelCountdown:
            actions.cancelCountdown()
        case .mark:
            actions.markMoment()
        case .shareAnswer(let ask, let choice):
            // The card\u{2019}s own presses (`RoomShareKeptPresses`), and only for the card the page showed.
            guard now.ask?.id == ask,
                  let answer = [RoomShareChoice.share, .start, .recordWithout, .notNow, .wholeScreen]
                    .first(where: { "\($0)" == choice }),
                  now.ask?.buttons.contains(where: { $0.id == choice }) == true else { return .refused(changed) }
            actions.shareAsk(answer)
        // The message place\u{2019}s own two buttons (`LiveRoomShareKept`), for the line the page showed.
        case .shareAgain(let words):
            guard now.again == words else { return .refused(changed) }
            actions.toastButton()
        case .shareAgainNotNow(let words):
            guard now.again == words else { return .refused(changed) }
            actions.toastSecondButton()
        case .close(let token):
            guard token == now.close?.token else { return .refused(changed) }
            return .close
        case .display, .roomShare, .countdown, .micPick, .cameraPick, .secondCamera, .background:
            if let why = performOperators(command, now: now, m, more: more, actions: actions) { return .refused(why) }
        }
        // The press is done: what the Mac says it could not do of it is the answer.
        if let now = after(), let why = failure(command, before: m, after: now) { return .refused(why) }
        return .done
    }

    /// "Maya (Moderator)": who wrote a helper\u{2019}s line. The role is never cut off.
    static func authorName(_ sender: CoHostRules.RoomSender) -> String {
        let role = " (\((sender.role == CoHostRules.roleOperator ? RoomRole.operatorRole : .moderator).word))"
        let name = sender.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return cut(name.isEmpty ? "Helper" : name, to: 40 - role.utf16.count) + role
    }

    // MARK: What a press could not do

    /// The words the Mac said for this press; nil when nothing says it failed.
    static func failure(_ command: CoHostRules.RoomCommand, before: RoomModel, after: RoomModel) -> String? {
        switch command {
        case .chat, .close, .shareStop, .shareAgainNotNow: return nil
        default: break
        }
        if after.toastsSaid > before.toastsSaid, let said = after.lastToast, isRefusal(said, of: command) { return said.text }
        switch command {
        case .mic:
            if let line = after.problem, [.stillHeard, .notHeard].contains(line.kind), line != before.problem { return line.text }
        case .door(true, let ids):
            // Someone on the link who needs the call, which this Mac cannot start: only its own screen says so.
            let asked = atTheDoor(before).map(\.knock).filter { $0.id.hasPrefix("direct:") && ids.contains(wire($0.id)) }
            if !asked.isEmpty && before.add == nil && after.add != nil {
                return RoomLetAll.said(failed: asked.map(\.name)) ?? cannot
            }
            return newLine(.remoteLost, before: before, after: after)
        case .shareStart, .shareAnswer, .shareAgain, .roomShare:
            return newLine(.shareRefused, before: before, after: after)
        case .audience(let on):
            guard before.audience != nil, let audience = after.audience else { break }
            if on != (audience.isOn || onLaptop(audience)) { return audience.note ?? cannot }
        case .cancelCountdown:
            if after.countdown != nil { return cannot }
        default: break
        }
        return nil
    }

    /// A short message that is not good news, an offer or a passing word.
    private static func isRefusal(_ toast: RoomToast, of command: CoHostRules.RoomCommand) -> Bool {
        if toast.passes || [RoomShareAgain.button, "Undo", "Turn off"].contains(toast.button) { return false }
        if command == .mark { return !toast.text.hasPrefix("Marked at") }
        return true
    }

    private static func newLine(_ kind: RoomProblem.Kind, before: RoomModel, after: RoomModel) -> String? {
        // One with a button: "Participants can\u{2019}t hear you. Trying again." is nobody\u{2019}s press.
        guard let line = after.problem, line.kind == kind, !line.button.isEmpty, line.text != before.problem?.text else { return nil }
        return line.text
    }

    /// What is only known after the answer has gone: who could not be let in, a screen nobody can see.
    static func lateFailure(_ command: CoHostRules.RoomCommand, before: RoomModel, after: RoomModel) -> String? {
        switch command {
        case .door(true, _):
            if after.toastsSaid > before.toastsSaid, let said = after.lastToast,
               said.text == RoomLetAll.presentersFull || said.text.hasSuffix("couldn\u{2019}t be let in. Try again.") { return said.text }
            return newLine(.remoteLost, before: before, after: after)
        case .shareStart, .shareAnswer, .shareAgain, .roomShare:
            return newLine(.shareRefused, before: before, after: after)
        default: return nil
        }
    }
}

/// A failure that came after its press was answered: on the web page until the next press.
struct RoomWebSaid {
    static let waits: TimeInterval = 60
    private var waiting: (command: CoHostRules.RoomCommand, before: RoomModel, until: TimeInterval)?
    private(set) var words: String?

    mutating func pressed(_ command: CoHostRules.RoomCommand, before: RoomModel, outcome: CoHostRules.RoomOutcome,
                          at now: TimeInterval) {
        words = nil
        waiting = outcome == .done ? (command, before, now + Self.waits) : nil
    }

    mutating func follow(_ model: RoomModel, at now: TimeInterval) -> String? {
        if let waiting {
            if now > waiting.until {
                self.waiting = nil
            } else if let why = RoomWebControls.lateFailure(waiting.command, before: waiting.before, after: model) {
                (words, self.waiting) = (String(why.prefix(200)), nil)
            }
        }
        return words
    }
}

// Here and not beside `RoomPeopleHere`: the sample app and the renders compile that file without the web's types.
extension RoomPeopleHere {
    /// Your own web page is you: it never makes Close ask and is never named in a question.
    static func helpers(_ people: [CoHostRules.Person]) -> [String] { people.filter { !$0.isOwner }.map(\.name) }
}

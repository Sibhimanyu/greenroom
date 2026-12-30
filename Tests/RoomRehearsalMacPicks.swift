import Combine
import XCTest

/// Somebody in the call made a Moderator or an Operator, on the rehearsal\u{2019}s Mac. Real: `RoomEntrance`\u{2019}s presses,
/// `RoomHelperCodeLink`, `RoomPickRules`, `RoomPickChat`, `RoomHelperChat` and `CrewRules`. Stand-ins for what only the
/// app compiles: `LiveRoomPicks` (`followPicks`), `LiveRoomChat` (`hostWrites` and the call\u{2019}s private line) and the
/// two calls `CoordinatorController` makes for `RoomHelperLine`.
extension RehearsalMac {
    func wirePicks() {
        world.entrance.tell = { [unowned self] row, text in
            privately.append((row, text))
            return true
        }
        world.entrance.tellPage = { [unowned self] seat, text in talk.send(text, to: "crew:" + seat) { [unowned self] in logged.append($0) } }
        world.entrance.copy = { [unowned self] in copied.append($0) }
        talk.name = { [unowned self] id in crew?.people.first { $0.id == id }?.name }
    }

    /// As `LiveRoomStore.pickedHelpers`, with a call that has private chat.
    func followPicks(_ m: inout RoomModel) {
        let facts = lastFacts
        var refs: [String: String] = [:]
        for guest in facts.isCall ? facts.callGuests : [] {
            refs["zoom:\(guest.id)"] = RoomPickRules.ref(persistentID: guest.persistentID, userID: guest.id)
        }
        let can = world.current?.room.webControl != false && facts.isUp
        let seats = (facts.crewAsked ? facts.crew : []).filter { !$0.isOwner }.map {
            RoomPickSeat(id: $0.id, connected: $0.connected, isOperator: $0.role == CoHostRules.roleOperator)
        }
        RoomPickRules.apply(&m.people, picks: facts.helperCode?.picks ?? [], seats: seats,
                            refs: refs, offers: can ? Set(refs.keys) : [], runTaken: facts.runTaken)
    }

    /// What you write in somebody\u{2019}s conversation goes where `LiveRoomChat` sends it.
    func hostWrites(_ text: String, to ref: String) -> RoomChatWay {
        var picks = RoomPickChat()
        let people = (world.current?.people ?? []).filter { $0.presence?.picked == true }
        _ = picks.follow(world.current?.people ?? [])
        let present = people.map { RoomChatPerson(id: picks.one($0.id), name: $0.name, role: ($0.helperRole ?? .participant).word) }
        let known = Dictionary(present.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let way = picks.way(open: RoomPickRules.chatID(ref), known: known, present: present)
        switch way {
        case .page(let row): talk.send(text, to: row) { [unowned self] in logged.append($0) }
        case .call(let userID): privately.append(("zoom:\(userID)", text))
        default: break
        }
        return way
    }

    // MARK: RoomHelperLine (as `CoordinatorController`)

    var roomHelperRefusals: AnyPublisher<String, Never> { Empty().eraseToAnyPublisher() }

    func roomHelperRecords(after: Int) async -> (records: [CrewRules.Record], last: Int)? {
        guard let crew, crew.ready, let url = CoHostRules.url(origin: origin, code: crew.teamCode, path: ["records"],
                                                              query: CrewRules.recordsQuery(after: after)),
              let answer = await crew.send(url, method: "GET", json: nil), answer.ok else { return nil }
        return CrewRules.decodeRecords(answer.data)
    }

    func roomHelperSend(cid: String, to: String, text: String, inZoom: Bool) async -> (message: CrewRules.Message?, why: String?) {
        guard let crew, crew.ready, let body = CrewRules.messageBody(cid: cid, to: to, text: text),
              let answer = await crew.call(["message"], json: body) else { return (nil, nil) }
        guard (200..<300).contains(answer.status), case .message(let message)? = CrewRules.decodeRecordAnswer(answer.data)
        else { return (nil, "Not sent. \(answer.status)") }
        return (message, nil)
    }
}

//
//  DirectLine.swift
//  Greenroom Rooms
//
//  The direct kind of `GuestLine`: the room's permanent address at the service (server/questions/appsail/guests.js),
//  the pages that try it, and one `DirectPeer` for each. The Mac says the room is open every 20 seconds and reads what
//  pages send once a second. A page that only tries gets a connection with no media; Let in is what allows the rest.
//
import CoreMedia
import CoreVideo
import Foundation

/// A room's address: the id is in the link; the key never leaves this Mac and the service keeps only its hash.
struct GuestRoomAddress: Equatable {
    var id: String
    var key: String
}

@MainActor
final class DirectLine: GuestLine {
    var changed: () -> Void = {}
    /// A guest was let in and their connection is up: the room makes itself ready for them.
    var arrived: (GuestPerson) -> Void = { _ in }
    var left: (GuestPerson) -> Void = { _ in }
    var said: (GuestChatMessage) -> Void = { _ in }
    var picture: (UInt32, CVPixelBuffer, Bool) -> Void = { _, _, _ in }
    /// The service no longer knows this address: another one is needed.
    var gone: () -> Void = {}
    /// Let in was pressed with no room left; the guest has been told.
    var full: (String) -> Void = { _ in }
    /// Once a second, for what the room watches.
    var ticked: () -> Void = {}
    /// Guests sent to the call who are not in it yet.
    var move = GuestLinkRules.Move()
    let sound = GuestSound()
    /// The code now on this Mac for one phone, and the one the service was told.
    private var phoneCode: GuestLinkRules.PhoneCode?
    /// Pictures and videos with the pages (`GuestFiles.swift`).
    var files = GuestFileDesk.shared
    /// True once the service has said the room is open: only then is its link shown.
    private(set) var isOpen = false

    private(set) var chat: [GuestChatMessage] = []
    /// The room's questions code while the host takes questions; the guests who are in are told of each change.
    var questionsCode: String? {
        didSet {
            guard questionsCode != oldValue else { return }
            for guest in guests.values where guest.person != nil { tellRoom(guest.peer) }
        }
    }
    /// The host is recording: said to those in the room at once, and on every change.
    var recording = false {
        didSet {
            guard recording != oldValue else { return }
            for guest in guests.values where guest.person != nil { tellRoom(guest.peer) }
        }
    }
    /// The room keeps its last five minutes. Said to the service (the page before anybody is in), to those waiting,
    /// and to those in the room.
    var keeps = false {
        didSet {
            guard keeps != oldValue else { return }
            for guest in guests.values {
                if guest.person != nil { tellRoom(guest.peer) } else { tellKeeps(guest.peer) }
            }
            if loop != nil { Task { await sayOpen() } }
        }
    }
    private func tellKeeps(_ peer: DirectPeer) { peer.send(["type": "keeps", "on": keeps]) }
    /// `host` names who a private line goes to; a page told none offers no private line.
    private func tellRoom(_ peer: DirectPeer) {
        peer.send(["type": "room", "questions": questionsCode ?? "", "recording": recording, "keeps": keeps, "files": true,
                   "host": hostNames.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Host"])
    }
    /// The guests who are in. Your phone is not one of them (`phone`).
    var people: [GuestPerson] {
        guests.values.filter { !$0.here }.compactMap { guest in
            var person = guest.person
            person?.takesAsks = guest.takesAsks
            return person
        }.sorted { $0.id < $1.id }
    }
    /// A new code for one phone, told to the service: the link to show, or nil when it could not be told.
    func phoneLink(camera: String?) async -> String? {
        guard isOpen else { return nil }
        let code = GuestLinkRules.newPhoneCode()
        phoneCode = GuestLinkRules.PhoneCode(code: code, until: Date().addingTimeInterval(GuestLinkRules.phoneCodeSeconds))
        guard await ask("here", ["code": code]).0 == 200 else { return nil }
        return GuestLinkRules.phonePage(page, code: code, camera: camera)
    }
    /// The phone that scanned the code here and is your second camera. One at a time.
    var phone: GuestPerson? { guests.values.first { $0.here && $0.person != nil }?.person }
    var phoneUID: String? { guests.values.first { $0.here && $0.person != nil }?.cameraKey.map(GuestLinkRules.phoneUID) }
    /// A phone that has just come in, until the room has taken it as its second camera.
    private(set) var arrival: RoomPhoneArrival?
    func takeArrival() -> RoomPhoneArrival? {
        defer { arrival = nil }
        return arrival
    }
    /// The keys given to phones that were your second camera, kept by the room (`keysChanged`).
    var phoneKeys: [String] = []
    var keysChanged: ([String]) -> Void = { _ in }
    var waiting: [GuestAtDoor] {
        guests.values.filter { $0.person == nil && !$0.name.isEmpty && !$0.coming && !$0.here }.sorted { $0.id < $1.id }
            .map { GuestAtDoor(key: $0.ticket, name: $0.name, away: $0.away) }
    }
    /// Let in, and waiting for the call to be up. In the room's list, so nobody is out of sight between the two.
    var coming: [GuestAtDoor] {
        guests.values.filter(\.coming).sorted { $0.id < $1.id }.map { GuestAtDoor(key: $0.ticket, name: $0.name, away: $0.away) }
    }

    private struct Guest {
        var ticket: String
        var id: UInt32
        var name = ""
        var person: GuestPerson?
        var peer: DirectPeer
        /// Both in seconds the Mac has been awake: a sleep or a changed clock does not count against a guest.
        var lostAt: TimeInterval?
        var since = ProcessInfo.processInfo.systemUptime
        var away = false
        /// Let in while away: the call is being brought up for them.
        var coming = false
        var takesPrivate = false
        var takesAsks = false
        /// Scanned the code on this Mac.
        var here = false
        /// What it was given as your second camera.
        var cameraKey: String?
        /// Their page shows pictures and videos.
        var takesFiles = false
        /// Their newest screen picture (`GuestLinkRules.keptScreen`); gone with them.
        var screen: CVPixelBuffer?
        var arriving = GuestArriving()
    }

    /// Who is in and whose sound or picture has stopped arriving.
    var stoppedArriving: [(name: String, sound: Bool, picture: Bool)] {
        guests.values.filter { $0.person != nil && !$0.here && ($0.arriving.soundStopped || $0.arriving.pictureStopped) }
            .sorted { $0.id < $1.id }
            .map { (name: $0.name, sound: $0.arriving.soundStopped, picture: $0.arriving.pictureStopped) }
    }

    private func lookArriving() {
        for (key, guest) in guests where guest.person != nil && !guest.here {
            guest.peer.arrived { [weak self] sound, picture in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, var guest = self.guests[key], let person = guest.person else { return }
                    let before = guest.arriving
                    guest.arriving.look(sound: person.micOn ? sound : nil, picture: person.cameraOn ? picture : nil,
                                        now: ProcessInfo.processInfo.systemUptime)
                    guard guest.arriving != before else { return }
                    let said = (before.soundStopped, before.pictureStopped)
                    self.guests[key] = guest
                    if said != (guest.arriving.soundStopped, guest.arriving.pictureStopped) { self.changed() }
                } }
            }
        }
    }

    private var guests: [String: Guest] = [:]
    private var nextID = GuestLinkRules.firstID
    let origin: String
    private let address: GuestRoomAddress
    private var title = ""
    /// Names no guest may go by, besides "Host" and "You".
    var hostNames: [String] = []
    private var meetingURL: String?
    private var inCall: [String] = []
    private var loop: Task<Void, Never>?
    private var after = 0
    private var spoken = 0
    private let session = URLSession(configuration: .ephemeral)

    init(origin: String, address: GuestRoomAddress) {
        self.origin = origin
        self.address = address
    }

    var page: String { GuestLinkRules.page(origin: origin, roomID: address.id) }

    /// The service's answer to "make a room".
    static func address(_ data: Data) -> GuestRoomAddress? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = o["id"] as? String, let key = o["hostKey"] as? String else { return nil }
        return GuestRoomAddress(id: id, key: key)
    }

    /// A trial service on this Mac, which has no sign-in.
    static func makeAddress(origin: String) async -> GuestRoomAddress? {
        guard let url = URL(string: "\(origin)/api/guests/room") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/plain;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        GreenroomServerVersion.add(to: &request)
        request.httpBody = Data("{}".utf8)
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 201 else { return nil }
        return address(data)
    }

    func open(title: String, meetingURL: String?) {
        self.title = title
        self.meetingURL = meetingURL
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var beat = 0
            while !Task.isCancelled {
                guard let self else { return }
                if beat % 20 == 0 || !self.isOpen { await self.sayOpen() }
                await self.read()
                self.dropLost()
                self.lookArriving()
                self.files.tick()
                self.ticked()
                beat += 1
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// The call came up (or its link changed, or it stopped being up). Once it is up everyone goes to it: nobody is
    /// mixed across a direct connection and the call. `alreadyThere`: who is in the call at this moment.
    func use(meetingURL: String?, alreadyThere: [String] = []) {
        inCall = alreadyThere
        guard meetingURL != self.meetingURL else { return }
        let was = self.meetingURL
        self.meetingURL = meetingURL
        Task { await sayOpen() }
        if was == nil, let url = meetingURL { sendEveryone(to: url) }
    }

    /// The call is over and the room carries on: direct works again, and nobody is awaited.
    func callEnded() {
        guard !move.people.isEmpty else { return }
        move.clear()
        changed()
    }

    /// The call would not start: nobody moves, and whoever was waiting for it is told.
    func callFailed() {
        for (key, guest) in guests where guest.coming {
            guests[key]?.coming = false
            deliver("signal", ["to": key, "type": "nocall"])
        }
        changed()
    }

    /// Those the host let in. Anyone still waiting goes on waiting: only Let in gives them the call's address.
    private func sendEveryone(to url: String) {
        for (key, guest) in guests where !guest.here && (guest.person != nil || guest.coming) {
            move.add(key: key, name: guest.name, at: Date(), alreadyThere: inCall)
            send(key, to: url)
        }
        changed()
    }

    /// The page leaves by itself; told on its channel and, should that be gone, through the service.
    private func send(_ key: String, to url: String) {
        deliver("signal", ["to": key, "type": "move", "data": ["url": url]])
        drop(key, telling: ["type": "move", "url": url])
    }

    private func sayOpen() async {
        // `fresh` until the service first says yes: nobody of an earlier opening comes in without Let in.
        let (status, _) = await ask("open", ["title": title, "meetingURL": meetingURL ?? "", "fresh": !isOpen, "keeps": keeps])
        if status == 404, loop != nil { return gone() }
        if status == 200, !isOpen, loop != nil { isOpen = true; changed() }
    }

    /// The Mac is quitting: the guests and the service are told before it goes. At most a second.
    func farewell() async {
        // The beat stops first, or it would say the room is open again.
        loop?.cancel()
        loop = nil
        for guest in guests.values { guest.peer.send(["type": "bye"]) }
        guard var request = request("close", [:]) else { return }
        request.timeoutInterval = 1
        _ = try? await session.data(for: request)
    }

    /// Sent again while the service is busy or out of reach; a clear refusal is final. `untilHeard`: a removal or a
    /// lost guest, tried on after that for as long as the room is open. The task returned covers only the first tries.
    @discardableResult
    private func deliver(_ leaf: String, _ body: [String: Any], untilHeard: Bool = false) -> Task<Void, Never> {
        let first = Task { () -> Bool in
            for wait in [1, 2, 3, 0] {
                if await reached(leaf, body) { return true }
                try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
            }
            return false
        }
        if untilHeard {
            Task {
                if await first.value { return }
                while loop != nil {
                    if await reached(leaf, body) { return }
                    try? await Task.sleep(nanoseconds: GuestLinkRules.retryNanoseconds)
                }
            }
        }
        return Task { _ = await first.value }
    }

    private func reached(_ leaf: String, _ body: [String: Any]) async -> Bool {
        GuestLinkRules.wasHeard(status: await ask(leaf, body).0)
    }

    /// `newLink`: the room is still open, under another address, so the pages are not told it closed.
    func close(newLink: Bool = false) {
        loop?.cancel()
        loop = nil
        isOpen = false
        move.clear()
        for key in Array(guests.keys) { drop(key, telling: newLink ? ["type": "bye", "newLink": true] : ["type": "bye"]) }
        sound.stop()
        Task { [self] in _ = await ask("close", [:]) }
    }

    // MARK: GuestLine

    func admit(_ key: String) {
        // A phone here is let in by its own code (`admitPhone`), never from the door.
        guard var guest = guests[key], guest.person == nil, !guest.here else { return }
        // A call is up: let in is let into the call.
        if let url = meetingURL {
            move.add(key: key, name: guest.name, at: Date(), alreadyThere: inCall)
            send(key, to: url)
            return changed()
        }
        // Away, or one more than may come directly: they come by the call, which the room brings up. Nothing to admit
        // here, and they keep their place until it is up (`coming`) or could not start (`callFailed`).
        let over = !guest.away && people.count >= GuestLinkRules.maximum
        if guest.away || over {
            guest.coming = true
            guests[key] = guest
            if over { full(GuestLinkRules.fullWords) }
            return changed()
        }
        guest.person = GuestPerson(id: guest.id, key: key, name: guest.name, cameraOn: true)
        guest.peer.admit()
        // On the channel too: the page need not wait for its next look at the service.
        guest.peer.send(["type": "allowed"])
        tellRoom(guest.peer)
        guests[key] = guest
        deliver("admit", ["ticket": key, "allow": true])
        if let person = guest.person { arrived(person) }
        changed()
    }

    // MARK: Your phone

    /// The phone is your second camera at once: no knock, its microphone off, and any phone before it lets go.
    /// `again`: the key it brought back, so it is the same camera as before.
    private func admitPhone(_ key: String, again: String?, byCode: Bool) {
        guard var guest = guests[key], guest.person == nil else { return }
        for other in guests.keys where other != key && guests[other]?.here == true {
            // The same phone back before its dead connection was noticed: it goes quietly, and keeps its key.
            let same = again != nil && guests[other]?.cameraKey == again
            end(other, telling: same ? ["type": "bye"] : ["type": "bye", "stopped": true], forgetting: !same)
        }
        let kept = again ?? GuestLinkRules.newPhoneCode()
        phoneKeys = GuestLinkRules.keptPhoneKeys(phoneKeys, adding: kept)
        keysChanged(phoneKeys)
        guest.cameraKey = kept
        guest.person = GuestPerson(id: guest.id, key: key, name: guest.name, micOn: false, cameraOn: true, here: true)
        sound.mark(guest.id, here: true)
        sound.silence(guest.id, true)
        guest.peer.pairSoundWithPicture()
        guest.peer.admit()
        guest.peer.send(["type": "allowed"])
        guest.peer.send(["type": "camera", "key": kept])
        tellRoom(guest.peer)
        guests[key] = guest
        deliver("admit", ["ticket": key, "allow": true])
        arrival = RoomPhoneArrival(uid: GuestLinkRules.phoneUID(kept), name: guest.name, remembered: !byCode)
        if let person = guest.person { arrived(person) }
        changed()
    }

    /// Stop using this camera, another one chosen, or Off: it is told, and does not come back by itself.
    func stopPhone(uid: String) {
        let count = phoneKeys.count
        phoneKeys.removeAll { GuestLinkRules.phoneUID($0) == uid }
        if phoneKeys.count != count { keysChanged(phoneKeys) }
        for (key, guest) in guests where guest.here && guest.cameraKey.map(GuestLinkRules.phoneUID) == uid {
            end(key, telling: ["type": "bye", "stopped": true], forgetting: true)
            changed()
        }
    }

    /// The ticket ends with nothing held against the phone, so another scan starts over.
    private func end(_ key: String, telling words: [String: Any], forgetting: Bool) {
        if forgetting, let old = guests[key]?.cameraKey {
            phoneKeys.removeAll { $0 == old }
            keysChanged(phoneKeys)
        }
        let heard = deliver("signal", ["to": key, "type": "rescan"], untilHeard: true)
        drop(key, telling: words, after: heard)
    }

    /// From this Mac, on or off: it is your own phone, so it does it without being asked.
    func setPhoneMic(_ on: Bool) {
        for (key, var guest) in guests where guest.here && guest.person?.hasMic == true {
            guest.peer.send(["type": "mic", "on": on])
            if !on {
                guest.person?.micOn = false
                sound.silence(guest.id, true)
                guests[key] = guest
                changed()
            }
        }
    }

    // The page answers what it is told with "bye", which would forget it before the service had counted the refusal:
    // so it is told on its channel only once the service has answered.
    func refuse(_ key: String) {
        let heard = deliver("admit", ["ticket": key, "allow": false])
        drop(key, telling: ["type": "declined"], after: heard)
        changed()
    }

    func remove(_ key: String) {
        // The service too, so the ticket is finished and the call's address is not theirs.
        let heard = guests[key] != nil ? deliver("admit", ["ticket": key, "allow": false, "reason": "removed"], untilHeard: true) : nil
        drop(key, telling: ["type": "bye", "removed": true], after: heard)
        changed()
    }

    func mute(_ key: String) {
        guard var guest = guests[key], guest.person != nil else { return }
        guest.person?.micOn = false
        guest.peer.send(["type": "muted"])
        if let id = guest.person?.id { sound.silence(id, true) }
        guests[key] = guest
        changed()
    }

    /// Asks them to unmute. Nothing of theirs comes on without their own press on their page.
    func askUnmute(_ key: String) {
        guard let guest = guests[key], guest.takesAsks, guest.person?.micOn == false, guest.person?.hasMic == true else { return }
        guest.peer.send(["type": "ask", "what": "mic"])
    }

    func askVideo(_ key: String) {
        guard let guest = guests[key], guest.takesAsks, guest.person?.cameraOn == false, guest.person?.hasCamera == true else { return }
        guest.peer.send(["type": "ask", "what": "camera"])
    }

    /// Their camera goes out of the picture at once, and their page turns it off.
    func stopVideo(_ key: String) {
        guard var guest = guests[key], guest.takesAsks, guest.person?.cameraOn == true else { return }
        guest.person?.cameraOn = false
        guest.peer.send(["type": "stopvideo"])
        guests[key] = guest
        changed()
    }

    func screen(of id: UInt32) -> CVPixelBuffer? { guests.values.first { $0.id == id }?.screen }

    /// The screen the room shows (nil: nobody\u{2019}s). Each page that shares is told whether it is seen.
    func showScreen(_ id: UInt32?) {
        for (key, var guest) in guests {
            guard let person = guest.person, person.shown != (person.id == id) else { continue }
            guest.person?.shown = person.sharing && person.id == id
            guests[key] = guest
            if person.sharing { guest.peer.send(["type": "screen", "shown": person.id == id]) }
        }
        changed()
    }

    /// The host\u{2019}s Stop sharing: their page stops and says so.
    func stopSharing(_ key: String) {
        guard var guest = guests[key], guest.person?.sharing == true else { return }
        guest.person?.sharing = false
        guest.person?.shown = false
        guest.screen = nil
        guest.peer.send(["type": "stopshare"])
        guests[key] = guest
        changed()
    }

    func send(_ text: String) { send(text, answering: nil) }
    func send(_ text: String, answering: GuestQuote?) { relay(name: "Host", text: text, except: nil, answering: answering, fromHost: true) }

    /// A helper\u{2019}s line, under their own name.
    func send(_ text: String, by author: String) { relay(name: author, text: text, except: nil) }

    /// A line for one guest alone, over their own connection and nowhere else. False when it could not go: not in,
    /// their connection down, or a page that could not show it as private.
    func sendPrivately(_ text: String, to key: String, answering: GuestQuote? = nil) -> Bool {
        guard let guest = guests[key], guest.person != nil, guest.takesPrivate, guest.lostAt == nil else { return false }
        var words: [String: Any] = ["type": "private", "name": "Host", "text": text, "at": Int(Date().timeIntervalSince1970 * 1000), "host": true]
        if let answering { words["reply"] = ["name": answering.name, "text": answering.text] }
        guest.peer.send(words)
        return true
    }

    /// A file was sent that a page from before can't show: it gets the words instead. `to` nil is everyone, else
    /// only that guest; `from` is left out.
    func tellOlderPages(to person: String?, from sender: String?, name: String, kind: RoomChatMediaKind) {
        let words = GuestLinkRules.olderPageWords(name, kind)
        if let person {
            guard sender == nil, person.hasPrefix("direct:") else { return }
            let key = String(person.dropFirst("direct:".count))
            if guests[key]?.takesFiles == false { _ = sendPrivately(words, to: key) }
            return
        }
        for (key, guest) in guests where guest.person != nil && !guest.here && !guest.takesFiles && sender != "direct:\(key)" {
            guest.peer.send(["type": "chat", "name": sender == nil ? "Host" : GuestLinkRules.guestName(name, hostNames: hostNames),
                             "text": words, "at": Int(Date().timeIntervalSince1970 * 1000), "host": sender == nil])
        }
    }

    /// A line from someone else in the room (a guest of the call, or another direct one).
    /// `fromHost` is what marks the host's lines: a name never does.
    func relay(name: String, text: String, except: String?, at: Date = Date(), answering: GuestQuote? = nil, fromHost: Bool = false) {
        let shown = fromHost ? name : GuestLinkRules.guestName(name, hostNames: hostNames)
        var words: [String: Any] = ["type": "chat", "name": shown, "text": text, "at": Int(at.timeIntervalSince1970 * 1000)]
        if fromHost { words["host"] = true }
        if let answering { words["reply"] = ["name": answering.name, "text": answering.text] }
        for (key, guest) in guests where guest.person != nil && !guest.here && key != except { guest.peer.send(words) }
    }

    /// What the connection to your phone says of its delays now; nothing is said when there is no phone.
    func phoneTiming(_ done: @escaping @Sendable (PhoneTiming.Sample) -> Void) {
        guests.values.first { $0.here && $0.person != nil }?.peer.timing(done)
    }

    func show(_ frame: CVPixelBuffer, at nanoseconds: Int64) {
        for guest in guests.values where guest.person != nil && !guest.here { guest.peer.show(frame, at: nanoseconds) }
    }

    // MARK: Signals

    private func read() async {
        let (status, answer) = await ask("signals?after=\(after)", nil)
        if status == 404, loop != nil { return gone() }
        guard let answer, let signals = answer["signals"] as? [[String: Any]] else { return }
        for signal in signals {
            after = max(after, signal["seq"] as? Int ?? after)
            guard let ticket = signal["from"] as? String, let type = signal["type"] as? String else { continue }
            let data = signal["data"] as? [String: Any] ?? [:]
            switch type {
            case "offer": if let sdp = data["sdp"] as? String { peer(ticket)?.take(offer: sdp) }
            case "ice": guests[ticket]?.peer.add(candidate: data)
            case "knock":
                // Waiting, call or no call: nothing is theirs until the host says Let in.
                if peer(ticket) != nil {
                    guests[ticket]?.name = GuestLinkRules.guestName(data["name"] as? String ?? "", hostNames: hostNames)
                    let here = data["here"] as? Bool ?? false
                    guests[ticket]?.here = here
                    guests[ticket]?.away = !here && data["away"] as? Bool ?? false
                    // The service's word that they were let in before and dropped: no second Let in.
                    let back = data["back"] as? Bool == true
                    if here {
                        let byCode = GuestLinkRules.mayEnterByCode(data["once"] as? String, current: phoneCode, now: Date())
                        if byCode { phoneCode = nil }
                        let offered = data["again"] as? String
                        let inUse = guests.values.first { $0.here && $0.person != nil }?.cameraKey
                        // A phone never waits at the door: it comes in as your camera, or is told why not.
                        switch GuestLinkRules.phoneKnock(byCode: byCode, offered: offered, keys: phoneKeys, back: back, inUse: inUse) {
                        case .camera:
                            admitPhone(ticket, again: offered.flatMap { phoneKeys.contains($0) ? $0 : nil }, byCode: byCode)
                        case .scan: end(ticket, telling: ["type": "rescan"], forgetting: false)
                        case .taken:
                            phoneKeys.removeAll { $0 == offered }
                            keysChanged(phoneKeys)
                            end(ticket, telling: ["type": "bye", "stopped": true], forgetting: false)
                        }
                    } else if back { admit(ticket) }
                    changed()
                }
            case "bye": drop(ticket, telling: nil); changed()
            default: break
            }
        }
    }

    private func peer(_ ticket: String) -> DirectPeer? {
        if let guest = guests[ticket] { return guest.peer }
        // Strangers with the link only get so many connections, and so many places at the door. Beyond that they are
        // told to try again, never left waiting for someone who can't see them.
        guard guests.count < GuestLinkRules.connectionCap,
              guests.values.filter({ !$0.name.isEmpty }).count < GuestLinkRules.namedCap else {
            deliver("signal", ["to": ticket, "type": "busy"])
            return nil
        }
        let id = nextID
        nextID += 1
        let peer = DirectPeer()
        let sound = self.sound
        peer.device.toGuest = { sound.mix(for: id) }
        peer.device.fromGuest = { sound.heard(id, $0, at: CMClockGetTime(CMClockGetHostTimeClock()).seconds) }
        peer.onEvent = { [weak self] event in
            if case .picture(let buffer, let screen) = event {
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, let guest = self.guests[ticket] else { return }
                    if screen {
                        self.guests[ticket]?.screen = GuestLinkRules.keptScreen(guest.screen, arrived: buffer,
                                                                                sharing: guest.person?.sharing == true)
                    }
                    self.picture(id, buffer, screen)
                } }
                return
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(event, from: ticket) } }
        }
        guests[ticket] = Guest(ticket: ticket, id: id, peer: peer)
        return peer
    }

    private func handle(_ event: DirectPeer.Event, from ticket: String) {
        guard var guest = guests[ticket] else { return }
        switch event {
        case .answer(let sdp):
            // Over the page's own channel once it is there, else through the service.
            guest.peer.send(["type": "answer", "sdp": sdp])
            deliver("signal", ["to": ticket, "type": "answer", "data": ["sdp": sdp]])
        case .candidate(let candidate):
            deliver("signal", ["to": ticket, "type": "ice", "data": candidate])
        case .message(.offer(let sdp)): guest.peer.take(offer: sdp)
        // Your phone writes to you alone.
        case .message(.chat(let text)): if !guest.here { take(text, answering: nil, from: guest, ticket: ticket) }
        case .message(.reply(let text, let quote)): if !guest.here { take(text, answering: quote, from: guest, ticket: ticket) }
        case .message(.privately(let text, let quote)): takePrivately(text, answering: quote, from: guest)
        case .message(.takesPrivate):
            guest.takesPrivate = true
            guests[ticket] = guest
        case .message(.takesAsks):
            guest.takesAsks = true
            guests[ticket] = guest
            changed()
        case .message(.media(let mic, let camera, let hasMic, let hasCamera)):
            guard guest.person != nil else { return }
            guest.person?.micOn = mic
            if let id = guest.person?.id { sound.silence(id, !mic) }
            guest.person?.cameraOn = camera
            guest.person?.hasMic = hasMic
            guest.person?.hasCamera = hasCamera
            guests[ticket] = guest
            changed()
        case .message(.screen(let on)):
            guest.person?.sharing = on
            if !on { guest.person?.shown = false }
            guest.screen = GuestLinkRules.keptScreen(guest.screen, arrived: nil, sharing: on)
            guests[ticket] = guest
            changed()
        case .message(.takesFiles):
            guest.takesFiles = true
            guests[ticket] = guest
        case .filesOpen:
            let peer = guest.peer
            files.open(ticket, .init(name: { [weak self] in self?.guests[ticket]?.person?.name },
                                     takesPrivate: { [weak self] in self?.guests[ticket]?.takesPrivate == true },
                                     everyone: { [weak self] in self?.guests[ticket]?.here != true },
                                     send: { peer.sendFile($0, binary: $1) }, buffered: { peer.filesBuffered }))
            changed()
        case .fileFrame(let data, let binary): files.hear(ticket, data, binary: binary)
        case .filesDrained: files.pump(ticket)
        case .filesClosed: files.leave(ticket); changed()
        case .connection(let up):
            guest.lostAt = up ? nil : (guest.lostAt ?? ProcessInfo.processInfo.systemUptime)
            guests[ticket] = guest
        case .channelOpen, .picture: break
        }
    }

    private func take(_ text: String, answering: GuestQuote?, from guest: Guest, ticket: String) {
        guard let person = guest.person else { return }
        spoken += 1
        let line = GuestChatMessage(id: "\(person.key):\(spoken)", name: person.name, text: text, at: Date(), answers: answering)
        chat.append(line)
        if chat.count > 200 { chat.removeFirst(chat.count - 200) }
        relay(name: person.name, text: text, except: ticket, answering: answering)
        said(line)
        changed()
    }

    /// To the host and no further: not relayed, and marked so that nothing passes it on.
    private func takePrivately(_ text: String, answering: GuestQuote?, from guest: Guest) {
        guard let person = guest.person else { return }
        spoken += 1
        let line = GuestChatMessage(id: "\(person.key):\(spoken)", name: person.name, text: text, at: Date(),
                                    answers: answering, isPrivate: true)
        chat.append(line)
        if chat.count > 200 { chat.removeFirst(chat.count - 200) }
        said(line)
        changed()
    }

    private func dropLost() {
        // Someone who comes by the call has no connection to lose.
        for (key, guest) in guests where !guest.away && guest.lostAt.map({ ProcessInfo.processInfo.systemUptime - $0 > GuestLinkRules.lostSeconds }) == true {
            deliver("signal", ["to": key, "type": "lost"], untilHeard: true)
            drop(key, telling: nil)
            changed()
        }
        for (key, guest) in guests where guest.name.isEmpty && guest.person == nil
            && ProcessInfo.processInfo.systemUptime - guest.since > GuestLinkRules.unnamedSeconds {
            deliver("signal", ["to": key, "type": "busy"])
            drop(key, telling: nil)
        }
    }

    /// Off the list and out of the sound at once; `after` is waited for before the page is told and closed.
    private func drop(_ key: String, telling words: [String: Any]?, after: Task<Void, Never>? = nil) {
        guard let guest = guests.removeValue(forKey: key) else { return }
        sound.forget(guest.id)
        files.leave(key)
        let peer = guest.peer
        let close = {
            if let words { peer.send(words) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { peer.close() }
        }
        if let after { Task { await after.value; close() } } else { close() }
        if let person = guest.person { left(person) }
    }

    private func request(_ leaf: String, _ body: [String: Any]?) -> URLRequest? {
        // The room's id is a header, never part of the path.
        guard let url = URL(string: "\(origin)/api/guests/desk/\(leaf)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue(address.id, forHTTPHeaderField: "X-Room")
        request.setValue(address.key, forHTTPHeaderField: "X-Host-Key")
        // The service turns away a Mac that does not say its version (mac-version.js).
        GreenroomServerVersion.add(to: &request)
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    /// Status 0: the service was not reached.
    private func ask(_ leaf: String, _ body: [String: Any]?) async -> (Int, [String: Any]?) {
        guard let request = request(leaf, body), let (data, response) = try? await session.data(for: request) else { return (0, nil) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { return (status, nil) }
        return (status, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
    }

    /// False only when the service answers that it knows no such room.
    static func stillThere(origin: String, id: String) async -> Bool {
        guard let url = URL(string: "\(origin)/api/guests/desk") else { return true }
        var request = URLRequest(url: url)
        request.setValue(id, forHTTPHeaderField: "X-Room")
        guard let (_, response) = try? await URLSession(configuration: .ephemeral).data(for: request) else { return true }
        return (response as? HTTPURLResponse)?.statusCode != 404
    }

    /// The address stops working for good.
    /// True once the service says it is shut, or knows no such room.
    static func retire(origin: String, address: GuestRoomAddress) async -> Bool {
        guard let url = URL(string: "\(origin)/api/guests/desk/retire") else { return false }
        var request = URLRequest(url: url)
        request.setValue(address.id, forHTTPHeaderField: "X-Room")
        request.httpMethod = "POST"
        request.setValue(address.key, forHTTPHeaderField: "X-Host-Key")
        GreenroomServerVersion.add(to: &request)
        request.httpBody = Data("{}".utf8)
        let answer = try? await URLSession(configuration: .ephemeral).data(for: request)
        return GuestLinkRules.isShut(status: (answer?.1 as? HTTPURLResponse)?.statusCode)
    }
}

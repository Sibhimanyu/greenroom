//
//  CoordinatorController+OneLink.swift
//  Greenroom Rooms
//
//  One link for everybody (plans/rooms/briefs/step20-L-design.md): the open room's direct line, and what the room
//  does with its guests. Their pictures go to the program as the call's people's do, their voices to the recording,
//  and the room's picture goes back. Everything is behind `rooms.oneLink`: off, nothing here starts and every value
//  it hands out is empty.
//
import AppKit
import Combine
import CoreMedia
import CoreVideo
import Foundation

@MainActor
private final class OneLinkState {
    static var current: OneLinkState?
    /// The room whose own address could not be made.
    static var gaveUp: UUID?
    static var phoneTiming = PhoneTiming.Take()
    var line: DirectLine?
    var room: UUID
    var making = false
    /// Direct guests (and the host, `GuestSound.hostID`) talking now.
    var talking: [UInt32] = []
    var picture: GuestPictureSink?
    var chat: AnyCancellable?
    var forwarded: Set<String> = []
    /// The open room\u{2019}s chat, which makes a guest\u{2019}s answer an answer in the call.
    static var answers: ((GuestChatMessage, String, (String) -> Void) -> Bool)?
    /// The call guest\u{2019}s share that was up when a direct guest\u{2019}s screen was put up over it.
    var overCall: UInt32?
    var mute: AnyCancellable?
    var recording: AnyCancellable?
    var microphone: AnyCancellable?
    /// Direct guests' lines as they were put in the call's chat, so the room does not show them a second time.
    static var echoes: [String] = []
    init(room: UUID) { self.room = room }
}

/// The room's picture on its way back to the guests.
private final class GuestPictureSink: StagePictureSink {
    var deliver: (CVPixelBuffer, Int64) -> Void = { _, _ in }
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        deliver(frame, Int64(DispatchTime.now().uptimeNanoseconds))
    }
}

extension CoordinatorController {

    private var oneLink: DirectLine? { roomIsOpen ? OneLinkState.current?.line : nil }
    /// The room keeps its last minutes: said to those who came by the link.
    func tellOneLinkKeeps(_ on: Bool) { OneLinkState.current?.line?.keeps = on }

    private var oneLinkOrigin: String? {
        #if DEBUG
        return GuestLinkRules.origin(isDebug: true, localTrial: defaults.string(forKey: "rooms.oneLink.origin"),
                                     development: QuestionsRules.developmentOrigin)
        #else
        return GuestLinkRules.origin(isDebug: false, localTrial: nil, development: QuestionsRules.developmentOrigin)
        #endif
    }

    /// Called while a room is up: starts its line once and keeps the meeting's link with it.
    func followOneLink(roomID: UUID, name: String, meetingURL: String?) {
        tellLaptopsTheTake()
        // The personal meeting link is what people are given: the room's own page is shut while it is.
        if openRoomPersonalLink != nil { return stopOneLink(newLink: true) }
        guard GuestLinkRules.isOn(defaults), roomIsOpen, roomIsLive else { return }
        let url = GuestLinkRules.callAddress(callUp: roomIsCall && zoomChatClient.isJoined, joinURL: meetingURL)
        if let state = OneLinkState.current, state.room == roomID {
            if !roomIsCall { state.line?.callEnded() }
            state.line?.use(meetingURL: url, alreadyThere: url == nil ? [] : oneLinkCallNames)
            // The guests' page asks questions on the site's own page, with this code.
            state.line?.questionsCode = roomQuestionsOn ? QuestionsService.shared.code : nil
            return
        }
        stopOneLink()
        guard let origin = oneLinkOrigin else { return }
        let state = OneLinkState(room: roomID)
        OneLinkState.current = state
        state.making = true
        Task { @MainActor [weak self] in
            let address = await self?.oneLinkAddress(roomID: roomID, origin: origin)
            guard let self, OneLinkState.current === state else { return }
            state.making = false
            guard let address else {
                self.log("The room\u{2019}s own address couldn\u{2019}t be made; the room keeps today\u{2019}s link.")
                self.roomLinkSay = "The room\u{2019}s own link couldn\u{2019}t be made. Participants get the call link instead."
                OneLinkState.gaveUp = roomID
                self.objectWillChange.send()
                // Tried again while the room stays open.
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if OneLinkState.current === state { OneLinkState.current = nil; self.objectWillChange.send() }
                return
            }
            OneLinkState.gaveUp = nil
            self.startOneLinkLine(state, DirectLine(origin: origin, address: address), name: name, meetingURL: url)
        }
    }

    /// This room's address at this service: the kept one while the service still knows it, else a new one.
    private func oneLinkAddress(roomID: UUID, origin: String) async -> GuestRoomAddress? {
        // night 6, 4: one at a time, so opening and copying together make one address.
        (try? await Self.roomLinkTurns.take(GuestLinkRules.bookKey(origin: origin, room: roomID)) { [weak self] in
            await self?.findOneLinkAddress(roomID: roomID, origin: origin)
        }) ?? nil
    }

    private func findOneLinkAddress(roomID: UUID, origin: String) async -> GuestRoomAddress? {
        if let kept = keptOneLinkAddress(roomID: roomID, origin: origin),
           await DirectLine.stillThere(origin: origin, id: kept.id) { return kept }
        let made: GuestRoomAddress?
        // The service makes a room only for a signed-in Mac; the account's own client carries the token, and only to
        // the account's own service.
        if origin != QuestionsRules.serviceOrigin { made = await DirectLine.makeAddress(origin: origin) }
        else if case .ok(let data) = await AccountStore.shared.service.call("/api/guests/room", method: "POST", json: Data("{}".utf8)) {
            made = DirectLine.address(data)
        } else { made = nil }
        guard let made else { return nil }
        SecretStore.set(made.key, forKey: GuestLinkRules.secretName(origin: origin, room: roomID))
        var book = defaults.dictionary(forKey: "rooms.oneLink.addresses") as? [String: String] ?? [:]
        book[GuestLinkRules.bookKey(origin: origin, room: roomID)] = made.id
        defaults.set(book, forKey: "rooms.oneLink.addresses")
        return made
    }

    private func keptOneLinkAddress(roomID: UUID, origin: String) -> GuestRoomAddress? {
        let book = defaults.dictionary(forKey: "rooms.oneLink.addresses") as? [String: String] ?? [:]
        guard let id = book[GuestLinkRules.bookKey(origin: origin, room: roomID)],
              let key = SecretStore.get(GuestLinkRules.secretName(origin: origin, room: roomID)), !key.isEmpty else { return nil }
        return GuestRoomAddress(id: id, key: key)
    }

    /// The room's one link, for copying from the list. Nil with the feature off, or when it can't be made.
    func oneLinkPage(for roomID: UUID) async -> String? {
        guard GuestLinkRules.isOn(defaults), roomLinks?.personal(roomID) == nil, let origin = oneLinkOrigin else { return nil }
        return await oneLinkAddress(roomID: roomID, origin: origin)
            .map { GuestLinkRules.page(origin: origin, roomID: $0.id) }
    }

    /// The room was deleted, or given a new link: its address stops working. Nothing to do for a room with none.
    /// False when the service did not hear it: the address is kept, so it can be shut another time.
    @discardableResult
    func retireOneLink(_ roomID: UUID) -> Task<Bool, Never> {
        guard let origin = oneLinkOrigin, let address = keptOneLinkAddress(roomID: roomID, origin: origin) else { return Task { true } }
        if OneLinkState.current?.room == roomID { stopOneLink(newLink: roomIsOpen) }
        return Task { @MainActor [weak self] in
            guard await DirectLine.retire(origin: origin, address: address) else { return false }
            guard let self else { return true }
            let book = self.defaults.dictionary(forKey: "rooms.oneLink.addresses") as? [String: String] ?? [:]
            self.defaults.set(GuestLinkRules.forgetting(book, origin: origin, room: roomID), forKey: "rooms.oneLink.addresses")
            SecretStore.remove(GuestLinkRules.secretName(origin: origin, room: roomID))
            return true
        }
    }

    private func startOneLinkLine(_ state: OneLinkState, _ line: DirectLine, name: String, meetingURL: String?) {
        state.line = line
        line.ticked = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.watchOneLinkMove(); self?.watchPhoneTiming() } }
        }
        line.changed = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self?.refreshRoomSecondCamera()
                self?.syncProgramInputs()
                self?.objectWillChange.send()
            } }
        }
        line.picture = { [weak self] id, buffer, isScreen in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                // Your phone is the second camera and nothing else: never one of the people in the picture.
                if self.oneLink?.phone?.id == id { return self.offerPhonePicture(buffer) }
                // The program has one place for a shared screen: only the screen that is shown goes into it.
                if isScreen && self.oneLinkShare?.userID != id { return }
                self.offerOneLinkPicture(id, buffer, isScreen: isScreen)
            } }
        }
        line.arrived = { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.oneLinkGuestsChanged() } } }
        line.left = { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.oneLinkGuestsChanged() } } }
        line.said = { [weak self] message in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                // night 6, 6: kept under their own name, whether or not there is a call to pass it on to.
                self?.keepOneLinkChat(id: message.id, from: message.name, text: message.text, at: message.at ?? Date(), fromMe: false,
                                      isPrivate: message.isPrivate)
                // A private line goes no further: the call's chat is everyone's.
                guard let self, !message.isPrivate, self.roomIsCall else { return }
                let words = "\(message.name): \(message.text)"
                let echo: (String) -> Void = { OneLinkState.echoes = Array((OneLinkState.echoes + [$0]).suffix(200)) }
                if OneLinkState.answers?(message, words, echo) != true {
                    // No chat of the room\u{2019}s to find the line in: it still says it is an answer.
                    let body = message.answers == nil ? words : "\(ChatReplyRules.earlier)\n\(words)"
                    echo(body)
                    _ = self.zoomChatClient.sendRoomChat(body)
                }
            } }
        }
        // What the call's guests write reaches the direct ones. Our own lines do not come back.
        state.chat = zoomChatBridge.$messages.sink { [weak state] messages in
            MainActor.assumeIsolated {
                guard let state else { return }
                for message in messages where message.toEveryone && GuestLinkRules.mayForward(outgoing: message.isOutgoing, privatePartner: message.privatePartnerID)
                    && state.forwarded.insert(message.id).inserted {
                    // Its quote only when the line it answers went to everyone too; else only that it answers one.
                    let answering = message.quote.flatMap { quote -> GuestQuote? in
                        guard !quote.sender.isEmpty else { return GuestQuote(name: "", text: quote.snippet) }
                        return quote.open ? GuestQuote(name: quote.sender == "You" ? "Host" : quote.sender, text: quote.snippet) : nil
                    }
                    state.line?.relay(name: message.senderName, text: message.words, except: nil, at: message.timestamp,
                                      answering: answering)
                }
            }
        }
        line.gone = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                // Forgotten here; the next look makes another.
                guard let self, let room = OneLinkState.current?.room else { return }
                self.stopOneLink()
                self.log("The room\u{2019}s address was no longer known; another is being made (\(room.uuidString.prefix(8))).")
                self.objectWillChange.send()
            } }
        }
        line.full = { [weak self] words in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self?.roomLinkSay = words
                self?.objectWillChange.send()
            } }
        }
        // Muted here is silence to the guests, from the same press; a room already muted starts that way.
        line.sound.setMuted(!roomMicIsOn)
        state.mute = $roomMicMuted.dropFirst().sink { [weak line] muted in
            MainActor.assumeIsolated { line?.sound.setMuted(muted) }
        }
        // Guests are told of a recording from the same fact the take runs on.
        state.recording = $isRecording.sink { [weak line] on in
            MainActor.assumeIsolated { line?.recording = on }
        }
        state.microphone = $micDeviceUID.sink { [weak line] uid in
            MainActor.assumeIsolated {
                line?.sound.follow(microphone: uid)
            }
        }
        line.hostNames = [AccountStore.shared.profile.flatMap(AccountRules.hostName) ?? "", userDisplayName, NSFullUserName()]
        let keys = GuestLinkRules.secretName(origin: line.origin, room: state.room) + ".phones"
        line.phoneKeys = (SecretStore.get(keys) ?? "").split(separator: " ").map(String.init)
        line.keysChanged = { SecretStore.set($0.joined(separator: " "), forKey: keys) }
        line.open(title: name, meetingURL: meetingURL)
        objectWillChange.send()
    }

    func answerOneLinkGuests(_ how: @escaping (GuestChatMessage, String, (String) -> Void) -> Bool) {
        OneLinkState.answers = how
    }

    /// Quit: said here, while the app still waits. `applicationWillTerminate` leaves the process at once.
    func tellOlderOneLinkPages(to person: String?, from sender: String?, name: String, kind: RoomChatMediaKind) {
        oneLink?.tellOlderPages(to: person, from: sender, name: name, kind: kind)
    }

    func farewellOneLink() async { await OneLinkState.current?.line?.farewell() }

    func stopOneLink(newLink: Bool = false) {
        OneLinkState.gaveUp = nil
        guard let state = OneLinkState.current else { return }
        OneLinkState.current = nil
        if let sink = state.picture { program?.removeSink(sink) }
        state.line?.close(newLink: newLink)
        // Your phone is gone with the line.
        refreshRoomSecondCamera()
    }

    private func offerOneLinkPicture(_ id: UInt32, _ buffer: CVPixelBuffer, isScreen: Bool) {
        program?.offer(PeopleFrame(userID: id, isShare: isScreen, pixelBuffer: buffer,
                                   hostTime: CMClockGetTime(CMClockGetHostTimeClock()),
                                   width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)))
    }

    /// Asked of the room\u{2019}s own choice, not of the cameras there are: this is once a frame.
    private func offerPhonePicture(_ buffer: CVPixelBuffer) {
        if !cameraIsOff, !roomSecond.pick.uid.isEmpty, roomSecond.pick.uid == oneLink?.phoneUID { secondCamera.sendPhoneFrame(buffer) }
    }

    /// Every direct guest whose screen is arriving, shown or waiting.
    var roomGuestScreens: [RoomLaptopShows.Laptop] {
        (oneLink?.people ?? []).filter(\.sharing).map { RoomLaptopShows.Laptop(slot: Int($0.id), name: $0.name) }
    }
    private var callShareSource: UInt32? { roomIsCall ? roomReading.share?.sourceID : nil }

    /// The guest\u{2019}s screen the room shows (`GuestLinkRules.guestInPicture`).
    var roomGuestShown: Int? { oneLinkShare.map { Int($0.userID) } }

    /// nil: no guest\u{2019}s screen is shown. Shown or taken down as a laptop\u{2019}s is (`shareRoomLaptop`).
    func showRoomGuest(_ slot: Int?) {
        guard let line = oneLink else { return }
        let id = slot.flatMap { UInt32(exactly: $0) }
        OneLinkState.current?.overCall = id == nil ? nil : callShareSource
        line.showScreen(id)
        if let id, let kept = line.screen(of: id) { offerOneLinkPicture(id, kept, isScreen: true) }
        // In a call the call\u{2019}s own scenes show a share. Another share of the host\u{2019}s keeps its place.
        if !roomIsCall && shareTarget.kind == .nothing {
            setStageScreenOn(id != nil)
            RoomSettingsSnapshot.mark(["stageLayoutState"], in: defaults)
        }
        syncProgramInputs(tick: true)
        objectWillChange.send()
    }

    /// The first guest brings the sound and the picture's way back with them; the last takes them away.
    private func oneLinkGuestsChanged() {
        guard let state = OneLinkState.current, let line = state.line else { return }
        refreshRoomSecondCamera()
        // Your phone alone needs the recording\u{2019}s side of the sound, and no microphone of this Mac\u{2019}s.
        line.sound.hearsHost = !line.people.isEmpty
        if line.people.isEmpty && line.phone == nil {
            line.sound.stop()
            if let sink = state.picture { program?.removeSink(sink); state.picture = nil }
        } else {
            let recorder = self.recorder
            line.sound.recordGuest = { [weak recorder] id, samples, time in recorder?.appendTrack(.user(id), samples, at: time) }
            line.sound.recordMix = { [weak recorder] samples, time in recorder?.appendMix(.guests, samples, at: time) }
            // Its own voice file, and a lane of its own in the mix. Named and keyed by the camera, so a phone that drops
            // and comes back goes on in the same file. Read here: the sound thread must not ask the line.
            let track = line.phoneUID ?? "here"
            let trackName = RoomSecondCameraRules.trackName(line.phone?.name ?? "Phone")
            line.sound.recordHere = { [weak recorder] _, samples, time in
                recorder?.appendTrack(.phoneMic(id: track, name: trackName), samples, at: time, mono: true)
                recorder?.appendPhoneMix(track, samples, at: time)
            }
            line.sound.talkingChanged = { [weak self] ids in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.oneLinkTalked(ids) } }
            }
            line.sound.cannotHear = { [weak self] out in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, self.roomGuestsCannotHear != out else { return }
                    self.roomGuestsCannotHear = out
                    if out { self.log("Participants can\u{2019}t hear you: no microphone could be read. Trying again.") }
                } }
            }
            line.sound.start()
            if isRecording {
                if saveChatWithRecording { recorder?.openChatLog() }   // night 6, 6
                if !line.people.isEmpty { recorder?.openMeetingLane() }
            }
            if line.people.isEmpty {
                if let sink = state.picture { program?.removeSink(sink); state.picture = nil }
            } else if state.picture == nil, let program {
                let sink = GuestPictureSink()
                sink.deliver = { [weak line] buffer, time in
                    DispatchQueue.main.async { MainActor.assumeIsolated { line?.show(buffer, at: time) } }
                }
                state.picture = sink
                program.addSink(sink)
            }
        }
        syncProgramInputs(tick: true)
        objectWillChange.send()
    }

    /// As the call's `onActiveAudio`: the picture follows whoever talks, and they are marked in the room.
    private func oneLinkTalked(_ ids: [UInt32]) {
        guard let state = OneLinkState.current, oneLink != nil else { return }
        let before = Set(state.talking)
        state.talking = ids
        program?.noteActiveSpeakers(ids.map { $0 == GuestSound.hostID ? SpeakerDwell.owner : $0 }, judged: true)
        if before != Set(ids) { objectWillChange.send() }
    }

    /// The room's ids of the direct guests talking now.
    var oneLinkTalking: Set<String> {
        let ids = Set(OneLinkState.current?.talking ?? [])
        return Set((oneLink?.people ?? []).filter { ids.contains($0.id) && $0.micOn }.map { "direct:\($0.key)" })
    }

    // MARK: What the engine asks

    var oneLinkMembers: [RoomMember] {
        (oneLink?.people ?? []).map { RoomMember(id: $0.id, name: $0.name, videoOn: $0.cameraOn, isMyself: false) }
    }

    var oneLinkShare: RoomRemoteShare? {
        // A guest\u{2019}s screen is in the picture only once it is shown.
        guard GuestLinkRules.guestInPicture(hostShares: shareTarget.kind != .nothing, callShare: callShareSource,
                                            over: OneLinkState.current?.overCall) else { return nil }
        return oneLink?.people.first(where: { $0.sharing && $0.shown }).map { RoomRemoteShare(userID: $0.id, sourceID: $0.id) }
    }

    var oneLinkGuestCount: Int { oneLink?.people.count ?? 0 }
    var oneLinkStoppedArriving: [(name: String, sound: Bool, picture: Bool)] { oneLink?.stoppedArriving ?? [] }

    /// The one link is what this build and this Mac use: guests connect directly, and no call is started for them.
    var oneLinkIsInUse: Bool { GuestLinkRules.isOn(defaults) && oneLinkOrigin != nil && openRoomPersonalLink == nil }

    private var oneLinkCallNames: [String] {
        guard roomIsCall, zoomChatClient.isJoined else { return [] }
        return zoomChatClient.meetingRoster().filter { !$0.isMyself }.map(\.name)
            + zoomChatClient.waitingRoomNames().map(\.name)
    }

    /// One log line a take, for your phone as the second camera: how late its picture and sound were. No names.
    private func watchPhoneTiming() {
        guard isRecording else {
            if let line = OneLinkState.phoneTiming.line { log(line) }
            OneLinkState.phoneTiming = PhoneTiming.Take()
            return
        }
        oneLink?.phoneTiming { sample in
            DispatchQueue.main.async { MainActor.assumeIsolated { OneLinkState.phoneTiming.add(sample) } }
        }
    }

    /// Once a second: who of those sent to the call has arrived, and who has had their minute.
    private func watchOneLinkMove() {
        guard let line = oneLink, !line.move.people.isEmpty else { return }
        // Waiting at the call's door counts as arrived: the host sees them there, with Let in.
        var changed = line.move.arrived(oneLinkCallNames)
        let late = line.move.overdue(at: Date())
        if !late.isEmpty {
            roomLinkSay = GuestLinkRules.lateWords(GuestLinkRules.movedNames(late))
            changed = true
        }
        if changed { objectWillChange.send() }
    }

    /// The call that was to take the room would not start.
    func oneLinkCallFailed() { oneLink?.callFailed() }

    /// With no call, direct guests are the room's picture: the design the Stage's layout gives way to.
    func oneLinkScene(screen: Bool) -> ShotDesign? {
        RoomPeopleRules.directScene(guests: oneLinkGuestCount,
                                    screen: screen || stageLayoutState.screenOn)
    }

    /// A line of the call's chat that is a direct guest's own, already shown once.
    func oneLinkEchoes(_ text: String, mine: Bool) -> Bool {
        GuestLinkRules.isEcho(mine: mine, text: text, echoes: OneLinkState.echoes)
    }
    /// The open room's own address could not be made: guests are sent the call's link.
    var oneLinkGaveUp: Bool { roomIsOpen && OneLinkState.gaveUp != nil }
    var oneLinkMovingNames: [String] { (oneLink?.move.people ?? []).map(\.name) }
    var oneLinkGuestNames: [String] { (oneLink?.people ?? []).map(\.name) }
    var oneLinkWaitingNames: [String] { ((oneLink?.waiting ?? []) + (oneLink?.coming ?? [])).map(\.name) + (oneLink?.move.people ?? []).map(\.name) }

    func oneLinkID(_ key: String) -> UInt32? { oneLink?.people.first { $0.key == key }?.id }

    func oneLinkName(_ id: UInt32) -> String? { oneLink?.people.first { $0.id == id }?.name }

    /// Direct guests are not the call's: nothing is asked of the call for them.
    func withoutDirectGuests(_ demand: PeopleFeedRules.Demand) -> PeopleFeedRules.Demand {
        guard oneLinkGuestCount > 0 else { return demand }
        var out = demand
        out.onCamera.removeAll(where: GuestLinkRules.isDirect)
        out.present = out.present.filter { !GuestLinkRules.isDirect($0) }
        out.speakers.removeAll(where: GuestLinkRules.isDirect)
        out.onAir.removeAll { GuestLinkRules.isDirect($0.id) }
        out.next.removeAll { GuestLinkRules.isDirect($0.id) }
        out.previews.removeAll { GuestLinkRules.isDirect($0.id) }
        return out
    }

    // MARK: Phones that scanned the code here

    /// A new code for one phone, as the link to draw. Nil without the room\u{2019}s own link: the camera\u{2019}s own code then.
    func roomPhoneLink(camera: String?) async -> String? { await oneLink?.phoneLink(camera: camera) }
    var roomPhoneLinkPossible: Bool { oneLink?.isOpen == true }
    /// The phone that came by that code, for the card to close on the next one.
    var roomHerePhones: Set<String> { Set(oneLink?.phone.map { [$0.key] } ?? []) }

    /// The second camera while it is your phone: there with its camera on, and the one the room chose.
    func roomPhoneSecondUID(_ picked: String) -> String? {
        oneLink?.phone?.cameraOn == true && oneLink?.phoneUID == picked ? picked : nil
    }
    func roomGuestCameraName(_ uid: String) -> String? { oneLink?.phoneUID == uid ? oneLink?.phone?.name : nil }
    /// Offered among the second camera\u{2019}s choices, never the first\u{2019}s.
    var roomHerePhoneChoices: [RoomDeviceChoice] {
        guard let phone = oneLink?.phone, let uid = oneLink?.phoneUID else { return [] }
        return [RoomDeviceChoice(id: uid, name: phone.name)]
    }
    func takeRoomPhoneArrival() -> RoomPhoneArrival? { oneLink?.takeArrival() }
    func stopRoomPhone(uid: String) { oneLink?.stopPhone(uid: uid) }
    func roomHerePhoneUID(person: String) -> String? {
        guard let phone = oneLink?.phone, person == "direct:\(phone.key)" else { return nil }
        return oneLink?.phoneUID
    }

    // MARK: What the room shows and presses

    /// Direct guests in the one list, with the same row as anyone else, and the room's one link.
    func writeOneLink(into model: inout RoomModel, linkCopied: Bool) {
        guard let line = oneLink else { return }
        // Your phone, in your own tier: a camera with a microphone, never one of the people.
        if let phone = line.phone {
            var row = RoomPerson(id: "direct:\(phone.key)", name: phone.name, tint: .oat, place: RoomSecondCameraRules.heading,
                                 isYourDevice: true, micOn: phone.micOn, cameraOn: phone.cameraOn,
                                 menu: GuestLinkRules.phoneMenu(hasMic: phone.hasMic, micOn: phone.micOn, takesPrivate: true))
            row.isSecondCamera = !cameraIsOff && phone.cameraOn && line.phoneUID == roomSecond.pick.uid
            let after = model.people.firstIndex(where: \.isYou).map { $0 + 1 } ?? model.people.endIndex
            model.people.insert(row, at: after)
        }
        for person in line.people {
            let shown = oneLinkShare?.userID == person.id
            model.people.append(RoomPerson(id: "direct:\(person.key)", name: person.name, tint: RoomPersonColours.shared.tint(for: person.name),
                                           place: RoomRole.participant.word, isRemote: true, micOn: person.micOn,
                                           cameraOn: person.cameraOn, isSharing: shown,
                                           menu: GuestLinkRules.menu(micOn: person.micOn, sharing: person.sharing, shown: shown,
                                                                     cameraOn: person.cameraOn, takesAsks: person.takesAsks,
                                                                     hasMic: person.hasMic, hasCamera: person.hasCamera)))
        }
        model.knocks += line.waiting.map {
            RoomKnock(id: "direct:\($0.key)", name: $0.name,
                      detail: $0.away && !roomIsCall ? GuestLinkRules.awayDetail(others: line.people.count) : "Waiting to come in")
        }
        // On their way to the call: still in the room, never gone.
        for person in line.coming {
            model.people.append(RoomPerson(id: "moving:\(person.key)", name: person.name, tint: RoomPersonColours.shared.tint(for: person.name),
                                           place: "Joining the call", isRemote: true, micOn: false, cameraOn: false, menu: [.remove]))
        }
        for person in line.move.people {
            model.people.append(RoomPerson(id: "moving:\(person.key)", name: person.name, tint: RoomPersonColours.shared.tint(for: person.name),
                                           place: person.late ? "Hasn\u{2019}t arrived" : "Joining the call",
                                           isRemote: true, micOn: false, cameraOn: false, menu: [.remove]))
        }
        model.chat += line.chat.map { said in
            var shown = RoomChatLine(id: "direct:\(said.id)", name: said.name, text: said.text)
            shown.at = said.at
            shown.quote = said.answers.map { "\($0.name): \($0.text)" }
            shown.canReply = true
            if said.isPrivate { shown.privateWith = said.name }
            shown.toEveryone = !said.isPrivate
            return shown
        }
        guard line.isOpen else { return }
        model.joinLink = GuestLinkRules.shownLink(on: true, roomPage: line.page, todays: model.joinLink)
        // The room's link is all a guest needs: no call has to be up to hand it out.
        model.linkCopied = linkCopied
        if model.add != nil { model.add?.guest = .ready(link: line.page, copied: linkCopied) }
    }

    /// `needsCall`: someone who can only come by the call was let in; the room adds guests as it always does.
    enum OneLinkAnswer { case notOurs, done, needsCall }

    func answerOneLink(_ knock: String, allow: Bool) -> OneLinkAnswer {
        guard knock.hasPrefix("direct:"), let line = oneLink else { return .notOurs }
        let key = String(knock.dropFirst("direct:".count))
        if allow { line.admit(key) } else { line.refuse(key) }
        return allow && !roomIsCall && line.coming.contains { $0.key == key } ? .needsCall : .done
    }

    func actOnOneLink(_ person: String, _ entry: RoomPersonMenu) -> Bool {
        if person.hasPrefix("moving:"), let line = oneLink {
            let key = String(person.dropFirst("moving:".count))
            // Not yet sent: they still have a place here to be taken out of.
            if entry == .remove { if line.coming.contains(where: { $0.key == key }) { line.remove(key) } else { line.move.dismiss(key) } }
            return true
        }
        guard person.hasPrefix("direct:"), let line = oneLink else { return false }
        let key = String(person.dropFirst("direct:".count))
        if key == line.phone?.key {
            switch entry {
            case .turnMicOn: line.setPhoneMic(true)
            case .turnMicOff, .mute: line.setPhoneMic(false)
            case .stopCamera, .remove: if let uid = line.phoneUID { line.stopPhone(uid: uid) }
            default: break
            }
            return true
        }
        switch entry {
        case .remove: line.remove(key)
        case .mute: line.mute(key)
        case .askUnmute: line.askUnmute(key)
        case .stopVideo: line.stopVideo(key)
        case .askVideo: line.askVideo(key)
        case .stopSharing: line.stopSharing(key)
        default: break
        }
        return true
    }

    /// `author`: a helper\u{2019}s line, shown to direct guests under their name and never as the host\u{2019}s.
    func sayToOneLink(_ text: String, answering: GuestQuote? = nil, by author: String? = nil) {
        if let author { oneLink?.send(text, by: author) } else { oneLink?.send(text, answering: answering) }
        // night 6, 6: with a call's chat attached the line is sent there too, and kept from there.
        if oneLinkGuestCount > 0 && !zoomChatBridge.isAttached {
            keepOneLinkChat(id: "own-\(UUID().uuidString)", from: author ?? "You", text: text, at: Date(), fromMe: author == nil)
        }
    }

    /// `person` is the room's id, "direct:<key>". False when it could not be sent to them alone.
    func sayPrivatelyToOneLink(_ text: String, to person: String, name: String, answering: GuestQuote? = nil) -> Bool {
        guard person.hasPrefix("direct:"), let line = oneLink,
              line.sendPrivately(text, to: String(person.dropFirst("direct:".count)), answering: answering) else { return false }
        keepOneLinkChat(id: "own-\(UUID().uuidString)", from: "You", text: text, at: Date(), fromMe: true,
                        isPrivate: true, recipient: name)
        return true
    }

    /// A line of the direct chat, kept as a line of the call's chat is (`forwardChat`).
    func keepOneLinkChat(id: String, from: String, text: String, at: Date, fromMe: Bool,
                                 isPrivate: Bool = false, recipient: String? = nil) {
        // On the picture's chat as a call guest's line is; a private one is turned away there.
        noteOverlayChat(id: "direct:\(id)", sender: fromMe ? userDisplayName : from, content: text, isPrivate: isPrivate)
        SessionLibrary.shared.publicChat(id: "direct:\(id)", from: from, text: text, at: at, isPrivate: isPrivate)
        guard RoomPrivateLines.mayKeep(isPrivate: isPrivate, inRoom: roomIsOpen) else { return }
        recorder?.appendChat(ChatLogEntry(id: "direct:\(id)", sender: from, fromMe: fromMe, isPrivate: isPrivate,
                                          recipient: recipient, text: text, files: [], time: at, positionMs: 0))
    }
}

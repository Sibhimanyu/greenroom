//
//  RoomModelMaking+Recording.swift
//  Greenroom Rooms
//
//  What goes into the take, what is wrong, and the one line that says it.
//

import Foundation

extension RoomModel {
    /// Another microphone to offer: the Mac's own first.
    static func otherMic(_ microphones: [RoomDeviceChoice], chosen: String, system: String?) -> RoomDeviceChoice? {
        let now = chosen.isEmpty ? system ?? "" : chosen
        let others = microphones.filter { $0.id != now }
        return others.first { $0.name.localizedCaseInsensitiveContains("MacBook") } ?? others.first
    }

    /// The picture on air, and where the sound router is really sending each sound.
    static func recordingInfo(_ facts: RoomScreenFacts, callVideo: Bool) -> RoomRecordingInfo {
        // Both ways in: the call's people, and guests on the direct line, who are recorded without any call.
        let inCall = facts.isCall ? facts.callGuests.map(\.name) : []
        let guests = inCall + facts.directNames
        let routes = SoundRoutes.routes(facts.sound)
        // The room's own picture says why it is as it is; that is what is recorded.
        let sentence = facts.recordingSentence
        let picture: RoomRecordingRules.Picture =
            !sentence.isEmpty ? .layout(sentence) : guests.isEmpty ? .layout(nil) : .everyone

        let mic: RoomRecordingRules.Mic
        switch facts.soundVerdict {
        case .permissionOff, .notAskedYet: mic = .noPermission
        case .noDevice: mic = .noDevice
        case .notSendingSound: mic = .silent
        case .failed: mic = .notRecording
        case .ready, .silent:
            if let flow = facts.micFlow {
                mic = !flow.gotSamples && flow.secondsWithoutSamples > 3
                    ? .silent : .recording(level: RoomRecordingRules.level(decibels: flow.levelDB))
            } else {
                mic = .notRecording
            }
        }
        let screenSound: String?
        if facts.sharing && routes[.ownShare]?.contains(.mixShare) == true {
            screenSound = "Sound from your screen"
        } else if let theirs = facts.othersShareName, routes[.othersShare]?.contains(.mixShare) == true {
            screenSound = "Sound from \(theirs)\u{2019}s screen"
        } else {
            screenSound = nil
        }
        return RoomRecordingInfo(
            picture: RoomRecordingRules.picture(picture, guests: guests),
            sounds: RoomRecordingRules.sounds(
                mic: mic, muted: !facts.micIsOn, guests: guests,
                guestsRecorded: RoomRecordingRules.guestsRecorded(
                    inCall: inCall.count, callSoundTaken: routes[.meeting]?.contains(.mixMeeting) == true
                        && !facts.guestSoundRefused),
                macSound: routes[.macSound]?.contains(.mixMac) == true, screenSound: screenSound) + phoneSounds(facts),
            // The card takes the stand-in away, so it says why the picture just changed.
            differs: callVideo)
    }

    /// The phones whose microphone is on, each with what it is really sending.
    private static func phoneSounds(_ facts: RoomScreenFacts) -> [RoomSoundLine] {
        facts.phones.filter(\.micTurnedOn).map { phone in
            let mine = facts.phoneVoice == PhoneMicRules.voiceName(cardName: phone.name)
            return RoomRecordingRules.phone(id: phone.uid, name: shortDevice(phone.name),
                                            level: RoomRecordingRules.level(decibels: mine ? facts.phoneLevel : nil),
                                            sending: mine, muted: !facts.micIsOn)
        }
    }

    /// What `RoomTrouble` is asked about. `camera` is the chosen camera's name, kept for after it has gone.
    static func troubleFacts(_ room: SavedRoom, _ facts: RoomScreenFacts,
                             camera: inout (id: String, name: String)) -> RoomTrouble.Facts {
        guard facts.isUp else { return .init() }
        var f = RoomTrouble.Facts()
        f.up = true
        f.now = facts.now
        f.guests = facts.peopleHere.guests
        f.moving = facts.directMovingNames
        f.guestStopped = facts.guestStoppedWords
        f.echoedPresenter = facts.echoedPresenter
        f.presenter = presenterLines(facts)
        f.recording = facts.isRecording
        f.inCall = facts.onCallAndJoined
        f.online = facts.online
        f.reconnecting = facts.isCall && facts.reconnecting
        f.hasGuests = facts.isCall || facts.directCount > 0
        f.takesParticipants = room.remotePeople != .nobody
        f.micBlocked = facts.micBlocked
        f.micSilent = facts.soundVerdict == .notSendingSound
            || facts.micFlow.map { !$0.gotSamples && $0.secondsWithoutSamples > 3 } == true
            || facts.isRecording && facts.micLost != nil && facts.micNow == nil
        f.muted = !facts.micIsOn
        f.otherMic = otherMic(facts.microphones, chosen: facts.chosenMicUID, system: facts.systemMicUID)
            .map { shortDevice($0.name) }
        let wanted = room.cameraUID ?? facts.engineCameraUID ?? ""
        if let found = facts.knownCameras.first(where: { $0.id == wanted }) {
            camera = (wanted, shortDevice(found.name))
            if !facts.cameraIsOff && facts.phones.contains(where: { $0.uid == wanted && !$0.connected }) {
                f.cameraWaiting = camera.name
            }
        } else if !wanted.isEmpty && !facts.cameraIsOff && !facts.phonesWaited.contains(wanted) {
            if wanted == camera.id { f.cameraGone = camera.name }
            // Gone before the room opened, so its name was never read.
            else if room.cameraUID == wanted && !facts.knownCameras.isEmpty { f.cameraGone = "This room\u{2019}s camera" }
        }
        if f.cameraGone != nil || f.cameraWaiting != nil {
            f.cameraInstead = facts.cameras.first { $0.id == facts.mainCameraID && $0.id != wanted }
                .map { shortDevice($0.name) }
        }
        return f
    }

    /// The one line along the top of the picture. `trouble` is what `RoomTrouble` says now; `battery` is a copy
    /// that the store keeps.
    static func problemLine(_ room: SavedRoom, _ facts: RoomScreenFacts, guests: RoomGuests, guestsWhy: String?,
                            trouble: [RoomProblem], battery: inout RoomBattery,
                            ended: RoomCallEnd = .other) -> RoomProblem? {
        problemLines(room, facts, guests: guests, guestsWhy: guestsWhy, trouble: trouble, battery: &battery, ended: ended).line
    }

    /// The one line that is said, and the others that are still true: behind it, or put away (`putAway`: the trouble
    /// lines that were).
    static func problemLines(_ room: SavedRoom, _ facts: RoomScreenFacts, guests: RoomGuests, guestsWhy: String?,
                             trouble: [RoomProblem], putAway: [RoomProblem] = [], battery: inout RoomBattery,
                             ended: RoomCallEnd = .other) -> (line: RoomProblem?, others: [RoomProblem]) {
        let recording = facts.isRecording
        var lines = RoomLines()
        if facts.micOff == .unconfirmed {
            lines.stillLive = RoomProblem(kind: .stillHeard, text: "Participants may still hear you.", button: "Try again")
        } else if facts.cameraOff == .unconfirmed {
            lines.stillLive = RoomProblem(kind: .stillSeen, text: "Participants may still see you.", button: "Try again")
        } else if facts.micReturn == .unconfirmed {
            lines.stillLive = RoomProblem(kind: .notHeard, text: "Participants can\u{2019}t hear you.", button: "Try again")
        }
        if var problem = guests.problem(after: ended) {
            // Its fixed words hold no name, so helpers are told them too; the reason below is for this Mac.
            problem.away = problem.text
            if let why = guestsWhy, guests == .failed { problem.text = why }
            if let why = guestsWhy, guests == .notBack { problem.text += " " + why }
            lines.guests = problem
        } else if facts.isUp, case .wanted = guests {
            lines.guests = RoomPeopleRules.guestsShutOut(waiting: true, hasLink: room.linkGiven != nil,
                                                         accountReady: facts.accountReady, signedIn: facts.signedIn)
        } else if facts.isUp, room.remotePeople != .nobody {
            lines.guests = RoomPeopleRules.directLineDown(gaveUp: facts.directGaveUp, isCall: facts.isCall,
                                                          hasLink: room.linkGiven != nil, accountReady: facts.accountReady)
        }
        if let why = facts.takeFailure {
            lines.takeFailed = RoomProblem(kind: .recordFailed,
                                           text: "Recording didn\u{2019}t start." + (RoomQuiet.names(why) ? "" : " \(why)"),
                                           button: "Try again", second: "OK")
            // The reason can be macOS\u{2019}s own words, with a path in them: only the one known line goes further.
            lines.takeFailed?.away = "Recording didn\u{2019}t start." + (why == "The microphone sends no sound." ? " \(why)" : "")
        }
        // These hold no name, so they may be told as they are.
        if var still = lines.stillLive { still.away = still.text; lines.stillLive = still }
        lines.trouble = trouble
        if recording, let lost = facts.micLost, let now = facts.micNow, now != lost {
            lines.micLost = RoomProblem(kind: .recordFailed,
                                        text: RoomTakeRules.micLostWords(shortDevice(lost), using: shortDevice(now)), button: "OK",
                                        away: "The microphone was disconnected. Recording with another one.")
        }
        if let words = facts.wakeWords, recording {
            lines.woke = RoomProblem(kind: .recordFailed, text: words, button: "OK", away: words)
        }
        if let words = facts.guestsCannotHear ? "Participants can\u{2019}t hear you. Trying again."
            : facts.sharedSoundOut ? RoomPeopleRules.sharedSoundUnheard : nil {
            let retry = words == RoomPeopleRules.sharedSoundUnheard && facts.sharedSoundStopped
            lines.unheard = RoomProblem(kind: .remoteLost, text: words, button: retry ? "Try again" : "", away: words)
        }
        // It stays while the recording runs: there is nothing to press.
        if facts.guestSoundRefused && recording {
            lines.guestSound = RoomProblem(kind: .recordFailed, text: RoomTakeRules.guestSoundWords, button: "",
                                           away: RoomTakeRules.guestSoundWords)
        }
        if let words = facts.stoppedWords {
            lines.stopped = facts.stoppedForSpace
                ? RoomProblem(kind: .diskNearlyFull, text: words, button: "Free up space", second: "OK")
                : RoomProblem(kind: .recordFailed, text: words, button: "OK")
            if facts.stoppedOffersDocuments {
                lines.stopped = RoomProblem(kind: .recordFailed, text: words, button: RoomsFolderRules.recordInDocuments, second: "OK")
            }
        }
        if facts.stoppedOffersDocuments, let words = facts.stoppedWords {
            // These name the folder or the drive: only what became of the recording goes further.
            let end = ["What you recorded is saved.", "Nothing usable was saved.", "What was recorded until then is on it."]
                .first { words.hasSuffix($0) }
            lines.stopped?.away = "Recording stopped: the recording folder can\u{2019}t be used." + (end.map { " \($0)" } ?? "")
        } else {
            lines.stopped?.away = facts.stoppedWords
        }
        if let words = facts.folderWords {
            lines.folder = RoomProblem(kind: .recordFailed, text: words, button: "OK",
                                       away: "This recording is saved in Documents.")
        }
        if let minutes = facts.spaceMinutes, recording {
            var line = RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.nearlyFullWords(minutes), button: "Free up space")
            line.second = "Later"
            line.away = line.text
            lines.nearlyFull = line
        }
        if let words = battery.line(recording: recording, onBattery: recording && facts.onBattery,
                                    percent: recording ? facts.batteryPercent : nil) {
            lines.battery = RoomProblem(kind: .batteryLow, text: words, button: "OK")
        }
        var held = RoomLines(trouble: putAway)
        if facts.micLostPutAway { (held.micLost, lines.micLost) = (lines.micLost, nil) }
        if facts.folderPutAway { (held.folder, lines.folder) = (lines.folder, nil) }
        if facts.spacePutAway { (held.nearlyFull, lines.nearlyFull) = (lines.nearlyFull, nil) }
        held.battery = battery.held.map { RoomProblem(kind: .batteryLow, text: $0, button: "OK") }
        let line = lines.first
        return (line, lines.ordered.filter { $0 != line } + held.ordered)
    }
}

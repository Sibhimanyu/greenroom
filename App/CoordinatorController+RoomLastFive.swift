//
//  CoordinatorController+RoomLastFive.swift
//  Greenroom Rooms
//
//  "Keep the last 5 minutes": from the moment an open room has its picture until it closes, the recorder's clip
//  buffer holds what a recording would hold, in memory only, and a clip can be saved with or without a recording.
//  This keeps the buffer as the room is (switch, sleep, a new recorder, a call), tells those Zoom does not tell, and
//  makes a saved clip into a recording of its own. The keeping is `SessionRecorder`; the words `RoomClipRules`.
//

import AppKit
import Foundation

@MainActor
private enum LastFiveState {
    static var timer: Timer?
    static var observers: [NSObjectProtocol] = []
    static var asleep = false
    /// What the pages were last told.
    static var told = false
    static var callTried = Date.distantPast
}

extension Notification.Name {
    /// A clip of the last minutes is a recording now: the lists read their folders again.
    static let roomClipSaved = Notification.Name("greenroom.roomClipSaved")
}

extension CoordinatorController {

    /// The room keeps the last five minutes, and its buffer is running.
    var roomKeepsLastFive: Bool { roomIsOpen && recorder?.isClipBufferArmed == true && recorder?.bufferKeepsThroughTakes == true }

    /// A room is open: looked at twice a second until it closes.
    func startRoomLastFive() {
        guard RoomsSurface.isOn, LastFiveState.timer == nil else { return }
        LastFiveState.asleep = false
        LastFiveState.callTried = .distantPast
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followRoomLastFive() }
        }
        RunLoop.main.add(timer, forMode: .common)
        LastFiveState.timer = timer
        let center = NSWorkspace.shared.notificationCenter
        LastFiveState.observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { LastFiveState.asleep = true; self?.followRoomLastFive() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { LastFiveState.asleep = false; self?.followRoomLastFive() }
            },
        ]
    }

    /// The room has closed: nothing of it is left.
    func endRoomLastFive() {
        LastFiveState.timer?.invalidate()
        LastFiveState.timer = nil
        LastFiveState.observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        LastFiveState.observers = []
        recorder?.disarmClipBuffer()
        tellOfLastFive(false)
    }

    /// Makes the buffer what the open room says it should be. Cheap when nothing has changed.
    func followRoomLastFive() {
        guard RoomsSurface.isOn, roomIsOpen, !roomIsHushed, let recorder else { return tellOfLastFive(false) }
        // Not known yet: nothing is kept before the room's own choice is.
        guard let room = LiveRoomStore.shared(self).current?.room else { return }
        guard room.keepsLastFive != false, !LastFiveState.asleep, !isStopping, phase.isSessionUp, stage != nil else {
            if recorder.isClipBufferArmed {
                recorder.disarmClipBuffer()
                if !isRecording, zoomChatClient.audioFeed.isRunning { stopMeetingAudio() }
                refreshSoundRoutes()
            }
            return tellOfLastFive(false)
        }
        recorder.bufferKeepsThroughTakes = true
        // While a take rolls its own settings stand; between takes the recorder hears what a room's take would.
        if !isRecording && !takeBusy && recordingCountdown == nil { readyForLastFive(recorder) }
        if !recorder.isClipBufferArmed {
            recorder.clipBufferFolder = nil
            recorder.armClipBuffer(seconds: SessionFolders.clipBufferSeconds)
            refreshSoundRoutes()
        }
        hearTheCall(recorder)
        tellOfLastFive(true)
    }

    private func readyForLastFive(_ recorder: SessionRecorder) {
        recorder.keepsSoundTrack = true
        recorder.mixesExtraMics = true
        recorder.recordsSystemAudio = recordsMacSound
        recorder.recordsMeetingAudio = true
        recorder.recordsShareSound = true
        recorder.keepExtraMics(extraMicPicks())
        var take = soundTake
        take.recordsMacSound = recordsMacSound
        take.includeMeetingAudio = true
        take.saveEachVoice = true
        take.meetingLive = roomIsCall
        take.recordOnly = !roomIsCall
        if take != soundTake {
            soundTake = take
            refreshSoundRoutes()
        }
    }

    /// The call\u{2019}s own sound, once the room is one. As host, or once allowed: the buffer never asks a host for it.
    private func hearTheCall(_ recorder: SessionRecorder) {
        guard roomIsCall, zoomChatClient.isJoined, !zoomChatClient.audioFeed.isRunning, !reconnectingMeeting,
              recordPermission.feedsMayRun || zoomChatClient.endsForAll,
              Date().timeIntervalSince(LastFiveState.callTried) > 15 else { return }
        LastFiveState.callTried = Date()
        launchMeetingAudio(for: recorder)
    }

    /// The browser guests, their phone, the camera page and the presenters\u{2019} pages are not told by Zoom: they are
    /// told by their own page.
    private func tellOfLastFive(_ on: Bool) {
        tellOneLinkKeeps(on)
        wifiCamera.setKeeps(on)
        guard LastFiveState.told != on else { return }
        LastFiveState.told = on
        objectWillChange.send()
        if roomIsOpen { tellLaptopsTheTake() }
    }

    // MARK: A clip

    /// What a clip can be made of in an open room, for the menus and the web\u{2019}s tile.
    var roomClipAvailability: ClipRules.Availability {
        roomKeepsLastFive || isRecording ? .ready : ClipRules.Availability(available: false, reason: ClipRules.roomOffReason)
    }

    /// A clip in an open room. A recording long enough to hold it all is marked, and cut from it afterwards, under
    /// it. Otherwise it comes from the buffer and is a recording of its own.
    func roomClip(minutes: Int) async -> ClipOutcome? {
        guard roomIsOpen, RoomClipRules.lengths.contains(minutes) else { return nil }
        if isRecording, let position = recorder?.elapsedMilliseconds, position >= minutes * 60_000 { return nil }
        guard roomKeepsLastFive, let recorder else {
            // A recording and no buffer: what the recording has is marked, as before.
            return isRecording ? nil : .bufferOff
        }
        // A recording that already holds all the buffer does is marked, not copied.
        if isRecording, let position = recorder.elapsedMilliseconds,
           Double(position) / 1000 >= recorder.clipBufferSeconds { return nil }
        return await saveLastFive(minutes: minutes, recorder: recorder)
    }

    private func saveLastFive(minutes: Int, recorder: SessionRecorder) async -> ClipOutcome {
        let now = Date()
        let folder = RoomRecordingFolder.next(held: nil, name: className, now: now, in: roomPlace().folder)
        let manager = FileManager.default
        RoomRecordingFolder.beingMade.insert(folder)
        defer { RoomRecordingFolder.beingMade.remove(folder) }
        do {
            // Made before anything is waited for, so two clips asked at once get a folder each.
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let saved = try await recorder.saveRoomClip(lastSeconds: minutes * 60, into: folder)
            let file = try await RoomClipFile.finish(saved.file, wanted: minutes * 60, covered: saved.seconds,
                                                     madeAt: now, reactions: saved.reactions)
            let seconds = min(minutes * 60, max(1, Int(saved.seconds.rounded())))
            SessionMetadata.setName(RoomClipRules.name(seconds: seconds), for: file)
            SessionLibrary.shared.sessionBegan(folder: folder, mode: .record,
                                               typedTitle: SessionFolders.sanitizedClassName(className), startedAt: now)
            SessionLibrary.shared.sessionEnded(folder: folder, closesRow: true)
            // The room keeps it, the lists read it, and it is copied to the cloud only as recordings are.
            if roomIsOpen { roomTakeFolder = folder }
            NotificationCenter.default.post(name: .roomClipSaved, object: file)
            announceFinished(folder)
            log("Saved the last \(seconds) s: \(folder.lastPathComponent)/\(file.lastPathComponent).")
            return .keptLast(seconds: seconds)
        } catch {
            try? manager.removeItem(at: folder)
            log("Couldn\u{2019}t clip \u{2014} \(error.localizedDescription)")
            return .failed(error.localizedDescription)
        }
    }
}

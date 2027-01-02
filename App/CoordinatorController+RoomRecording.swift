//
//  CoordinatorController+RoomRecording.swift
//  Greenroom Rooms
//
//  In a room every Record to Stop is its own recording: its own folder (`RoomRecordingFolder`), its own row in the
//  account's library, while the room, its guests, the share and the screens carry on. The folder is made at Record and
//  let go of once the file is saved; between two recordings the room holds none. All of it behind `roomIsOpen`,
//  whether the room is a call or not, and also when it becomes one while recording.
//
import AppKit
import AVFoundation

extension CoordinatorController {

    /// The folder the next recording goes into, held as the session folder.
    func roomRecordingFolder() -> URL {
        let now = Date()
        let place = roomPlace()
        roomNextInDocuments = false
        (roomFolderWords, roomFolderPutAway) = (place.words, false)
        let held = sessionFolder.flatMap {
            $0.deletingLastPathComponent().standardizedFileURL == place.folder.standardizedFileURL ? $0 : nil
        }
        let folder = RoomRecordingFolder.next(held: held, name: className, now: now, in: place.folder)
        if folder == sessionFolder { return folder }
        if let old = sessionFolder { endRoomRecording(old) }
        holdSessionFolder(folder, startedAt: now)
        roomStoppedForSpace = false
        watchRoomSpace(folder)
        watchRoomWake()
        roomStoppedWords = nil
        roomStoppedOffersDocuments = false
        roomWakeWords = nil
        (roomMicLost, roomMicLostPutAway) = (nil, false)
        roomNothingRecorded = false
        SessionLibrary.shared.sessionBegan(folder: folder, mode: .record,
                                           typedTitle: SessionFolders.sanitizedClassName(className), startedAt: now)
        pointOutputsAtSessionFolder()
        return folder
    }

    /// Where the next recording goes.
    func roomPlace() -> (folder: URL, words: String?) {
        if roomNextInDocuments { return (AppIdentity.defaultRecordingsFolder, nil) }
        return RoomsFolderRules.place(chosen: SessionFolders.recordingsDirectory,
                                      needs: SessionRecorder.minimumFreeBytes * 3)
    }

    /// The recording is over: its row gets its end and the room lets go of the folder. One that got no recording goes.
    func endRoomRecording(_ folder: URL) {
        guard roomIsOpen, sessionFolder == folder else { return }
        if RoomsFolderRules.canLookAt(folder), !RoomRecordingFolder.holdsRecording(folder), SessionFolderRules.holdsNothingRecorded(folder) {
            SessionLibrary.shared.folderRemoved(path: folder.path, link: SessionMetadata.load(in: folder).library)
            try? FileManager.default.removeItem(at: folder)
            dropHeldSessionFolder()
        } else {
            releaseSessionFolder()
        }
        // Nothing that arrives now belongs to a recording.
        zoomChatBridge.saveDirectory = nil
        recorder?.clipBufferFolder = nil
    }

    // MARK: A phone's microphone

    /// The host turns a phone's microphone on or off. Off: nothing of it is saved.
    func setRoomPhoneMic(_ uid: String, on: Bool) {
        guard roomIsOpen, let id = Camera2Rules.wifiDeviceID(fromUID: uid) else { return }
        if on { roomPhoneMics.insert(id) } else { roomPhoneMics.remove(id) }
    }

    func roomPhoneMicIsOn(_ uid: String) -> Bool {
        Camera2Rules.wifiDeviceID(fromUID: uid).map(roomPhoneMics.contains) ?? false
    }

    /// A phone that stopped being a camera, or left, has its microphone turned off. Asked with each block of a
    /// phone's sound, and twice a second.
    func followRoomPhones() {
        guard roomIsOpen else { return }
        noteRoomHere()
        // A phone that is only waited for (a short drop, a locked screen) keeps its microphone as it was.
        let waiting = Set(wifiCamera.waitedFor.compactMap(Camera2Rules.wifiDeviceID(fromUID:)))
        let here = Set(wifiCamera.state.devices.filter { $0.link != .notConnected }.map(\.id)).union(waiting)
        let second = roomOwnsSecondCamera ? effectiveCamera2UID : nil
        let used = Set((stageCameraIDs + [second].compactMap { $0 }).compactMap(Camera2Rules.wifiDeviceID(fromUID:)))
            .union(roomPhoneCameras.intersection(waiting)).intersection(here)
        let on = RoomMute.stillOn(roomPhoneMics, usedBefore: roomPhoneCameras, usedNow: used, here: here)
        roomPhoneCameras = used
        if on != roomPhoneMics { roomPhoneMics = on }
    }

    /// While a recording rolls, its folder keeps who was there, for a recording with nobody else's voice.
    private func noteRoomHere() {
        guard isRecording, let folder = sessionFolder, abs(Date().timeIntervalSince(roomHereLooked)) > 2 else { return }
        roomHereLooked = Date()
        let here = roomPeopleHere
        if RoomRecordingFolder.holdsRecording(folder) {
            RoomSessionsScan.keepHere(here.guests + here.laptops, in: folder)
        }
    }

    // MARK: Disk space

    /// A room's Record on a full Mac: refused here, before the count down (`RoomTaking.swift`).
    func roomRefusesTakeForSpace() -> Bool {
        guard roomIsOpen, !isRecording, recordingCountdown == nil else { return false }
        let refused = refusesTakeForSpace(into: roomPlace().folder)
        if refused { roomStoppedOffersDocuments = false }
        return refused
    }

    /// The low space line as the take starts; `watchRoomSpace` then measures.
    private func roomSpaceAtStart(_ folder: URL) -> Int? {
        guard let free = RoomsFolderRules.freeBytes(for: folder) else { return nil }
        let settings = StorageEstimateRules.Settings(kind: .record)
        return RoomsFolderRules.lowAtStart(freeBytes: free, stopsAt: SessionRecorder.minimumFreeBytes,
                                           bytesPerSecond: StorageEstimateRules.configuredBytesPerSecond(settings))
    }

    /// The recorder is ending a take by itself. The room says so once the file is closed (`sayWhyItStopped`).
    func noteRoomStoppedItself() {
        guard roomIsOpen else { return }
        roomStoppedFile = recorder?.recordingURL
        let free = roomStoppedFile.flatMap { RoomsFolderRules.Probe.real.freeBytes($0.deletingLastPathComponent()) }
        roomStoppedForSpace = (free ?? .max) < SessionRecorder.minimumFreeBytes * 3
        if roomStoppedForSpace { roomSpaceMinutes = nil }
    }

    /// Looks at the closed file before calling it saved.
    private func sayWhyItStopped() {
        guard let file = roomStoppedFile else { return }
        roomStoppedFile = nil
        let full = roomStoppedForSpace
        Task { @MainActor [weak self] in
            let length = (try? await AVURLAsset(url: file).load(.duration))?.seconds ?? 0
            guard let self, self.roomIsOpen else { return }
            // The folder above the recording's own is the one that was chosen.
            let inChosen = RoomsFolderRules.stoppedWords(folder: file.deletingLastPathComponent().deletingLastPathComponent(),
                                                         needs: SessionRecorder.minimumFreeBytes * 3, saved: length > 0)
            self.roomStoppedOffersDocuments = inChosen != nil
            self.roomFolderWords = nil
            self.roomStoppedWords = inChosen ?? RoomTakeRules.stoppedWords(full: full, saved: length > 0)
        }
    }

    /// Stop before anything arrived, or nothing could be written: said on the line that says why a take stopped.
    private func sayNothingRecorded() {
        guard roomNothingRecorded else { return }
        roomNothingRecorded = false
        guard roomIsOpen, roomStoppedWords == nil, roomStoppedFile == nil else { return }
        roomStoppedForSpace = false
        roomStoppedOffersDocuments = false
        roomStoppedWords = RoomTakeRules.nothingRecordedWords
    }

    // MARK: The microphone

    func noteRoomMicLost(_ name: String) {
        if roomIsOpen, isRecording { (roomMicLost, roomMicLostPutAway) = (name, false) }
    }

    /// What a finished file plays; 0 when it cannot be read. `RoomTakeRules.plays` decides what that means.
    static func playableSeconds(_ file: URL) async -> Double {
        (try? await AVURLAsset(url: file).load(.duration))?.seconds ?? 0
    }

    // MARK: A folder whose recording is still being written

    /// Asked wherever the session's folder is let go. While its recording rolls or is being saved, a room sets it
    /// aside instead: no new recording goes into it, and it is finished once the file is closed (`takeClosed`).
    func holdRoomFolderUntilClosed() -> Bool {
        guard let folder = sessionFolder, RoomTakeRules.keepsFolderUntilClosed(
            roomIsOpen: roomIsOpen, recording: recorder?.isRecording == true, saving: phase.isSavingRecording)
        else { return false }
        roomClosingFolders.insert(folder)
        dropHeldSessionFolder()
        zoomChatBridge.saveDirectory = nil
        recorder?.clipBufferFolder = nil
        return true
    }

    private func finishRoomFolder(_ folder: URL) {
        // Its drive has gone: the row stays, and the recording is finished when the drive is seen again.
        guard RoomsFolderRules.canLookAt(folder) else { return }
        if !RoomRecordingFolder.holdsRecording(folder), SessionFolderRules.holdsNothingRecorded(folder) {
            SessionLibrary.shared.folderRemoved(path: folder.path, link: SessionMetadata.load(in: folder).library)
            try? FileManager.default.removeItem(at: folder)
        } else {
            SessionLibrary.shared.sessionEnded(folder: folder, closesRow: true)
            announceFinished(folder)
        }
    }

    // MARK: Sleep

    private func watchRoomWake() {
        guard roomWakeObserver == nil else { return }
        roomSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.roomSleptAt = self?.isRecording == true ? Date() : nil }
        }
        roomWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.roomMacWoke() }
        }
    }

    /// The picture and the sound carry on by themselves where they can. A microphone that does not is opened again;
    /// what still sends nothing is said.
    func roomMacWoke() {
        let asleep = roomSleptAt.map { Date().timeIntervalSince($0) }
        roomSleptAt = nil
        guard roomIsOpen, isRecording else { return }
        // The recording's clock stops with the Mac, so that time is cut out of the file.
        let slept = asleep.flatMap(RoomTakeRules.sleptWords)
        if let slept { roomWakeWords = slept }
        Task { @MainActor [weak self] in
            for attempt in 1...2 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.roomIsOpen, self.isRecording else { return }
                let flow = self.recorder?.micFlow()
                let heard = self.recorder?.microphoneUID == nil || flow.map { $0.secondsWithoutSamples < 3 } == true
                if !heard, attempt == 1 { self.recorder?.reopenMic(); continue }
                if let trouble = RoomTakeRules.wakeWords(camera: !self.firstCameraSilent, microphone: heard) {
                    self.roomWakeWords = [trouble, slept].compactMap { $0 }.joined(separator: " ")
                } else if slept == nil {
                    self.roomWakeWords = nil
                }
                return
            }
        }
    }

    /// Looks every 15 s while the folder is the room's: warns when about 15 minutes are left at this recording's rate.
    private func watchRoomSpace(_ folder: URL) {
        roomSpaceWatch?.cancel()
        roomSpaceMinutes = roomSpaceAtStart(folder)
        roomSpaceDismissed = false
        var saidNearEnd = (roomSpaceMinutes ?? .max) <= RoomsFolderRules.lastSpaceWarningMinutes
        roomSpaceWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, let self, self.sessionFolder == folder else { return }
                guard self.isRecording, let seconds = self.recordingElapsed(),
                      let free = RoomsFolderRules.Probe.real.freeBytes(folder) else { continue }
                let written = await Task.detached { TakeFolder.bytes(in: folder) }.value
                guard self.sessionFolder == folder,
                      let minutes = StorageEstimateRules.minutesUntilStop(
                        freeBytes: free, stopsAt: SessionRecorder.minimumFreeBytes, recordedBytes: written,
                        recordedSeconds: seconds) else { continue }
                let warns = minutes <= StorageEstimateRules.roomWarnMinutes || free < RoomsFolderRules.lowBelow
                // Near the end it is said again. Put away, the minutes are still kept: the toolbar\u{2019}s mark needs them.
                if warns { _ = RoomsFolderRules.spaceShows(minutes: max(minutes, 1), dismissed: &self.roomSpaceDismissed,
                                                          saidNearEnd: &saidNearEnd) }
                self.roomSpaceMinutes = warns ? max(minutes, 1) : nil
            }
        }
    }

    // MARK: SessionRunHost

    func readyTakeFolder() {
        if roomIsOpen { _ = roomRecordingFolder() }
    }

    func takeDidNotStart() {
        if roomIsOpen, let sessionFolder { endRoomRecording(sessionFolder) }
    }

    func takeClosed(in folder: URL) {
        sayNothingRecorded()
        sayWhyItStopped()
        if roomClosingFolders.remove(folder) != nil { return finishRoomFolder(folder) }
        guard roomIsOpen, sessionFolder == folder else { return }
        roomSpaceWatch?.cancel()
        roomSpaceMinutes = nil
        endRoomRecording(folder)
    }
}

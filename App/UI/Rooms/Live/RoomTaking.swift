//
//  RoomTaking.swift
//  Greenroom Rooms
//
//  A take in the open room: Record and its countdown, pause, stop, the card for what was saved, and the line that
//  says why a take stopped. What it remembers is the visit's. Foundation only, so the tests drive it with a fake.
//

import Foundation

/// What a take needs of the engine.
@MainActor protocol RoomTakingEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    var recordingCountdownSeconds: Int { get }
    func chooseRoomCountdown(_ seconds: Int)
    func cancelRecordingCountdown()
    func togglePauseRecording()
    /// Asks before it stops.
    func requestStopRecording()
    func confirmExitAsk()
    func forgetTakeFailure()
    var roomStoppedWords: String? { get set }
    var roomStoppedForSpace: Bool { get set }
    var roomFolderWords: String? { get set }
    var roomWakeWords: String? { get set }
    var roomSpaceMinutes: Int? { get set }
    var roomSpaceDismissed: Bool { get set }
    var roomMicLost: String? { get set }
    var roomMicLostPutAway: Bool { get set }
    var roomFolderPutAway: Bool { get set }
    var roomNextInDocuments: Bool { get set }
}

extension RoomTakingEngine {
    /// Asked before any count down, however the take was started. True: the disk it goes to is full, nothing is
    /// recorded, and the room\u{2019}s own line says so with Free up space.
    func refusesTakeForSpace(into folder: URL, probe: RoomsFolderRules.Probe = .real) -> Bool {
        guard let free = RoomsFolderRules.freeBytes(for: folder, probe: probe), free < RoomsFolderRules.fullBelow else {
            if roomStoppedWords == RoomsFolderRules.fullAtRecord {
                roomStoppedWords = nil
                roomStoppedForSpace = false
            }
            return false
        }
        roomStoppedWords = RoomsFolderRules.fullAtRecord
        roomStoppedForSpace = true
        return true
    }
}

@MainActor final class RoomTaking {
    private let engine: RoomTakingEngine
    private let visit: RoomVisit

    var redraw: () -> Void = {}
    /// The room as it was last drawn.
    var shown: () -> RoomModel? = { nil }
    var publishList: () -> Void = {}
    /// The recordings list, put away for the saved card.
    var hideList: () -> Void = {}
    /// The island\u{2019}s closed warnings are asked again; the kinds of line to bring back.
    var showWarningAgain: () -> Set<RoomProblem.Kind> = { [] }
    /// The list may not have read it yet.
    var watch: (URL) -> Void = { _ in }
    var openSend: (String) -> Void = { _ in }
    var edit: (URL) -> Void = { _ in }

    init(engine: RoomTakingEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    private func record() {
        guard visit.record() else { return }
        visit.waits.begin(.record, note: "countdown \(engine.recordingCountdownSeconds) s")
        redraw()
    }

    func recordInDocuments() {
        engine.roomNextInDocuments = true
        engine.roomStoppedWords = nil
        record()
    }

    /// A file has finished: `seconds` is what it plays.
    func took(_ file: URL, seconds: Double) {
        visit.waits.end(.listed)
        switch visit.took(file, seconds: seconds) {
        case .nothing, .elsewhere:
            // The card that says it was not saved is where "Saved" would be.
            if visit.state.notSaved { hideList() }
            redraw()
        case .onRooms: publishList()
        case .saved:
            hideList()
            redraw()
        }
    }

    private func putAwaySaved() {
        visit.state.saved = nil
        visit.state.notSavedFile = nil
        visit.listSaved = nil
        publishList()
    }

    private func openSaved() {
        guard let file = visit.state.saved?.file ?? visit.listSaved?.file else { return }
        putAwaySaved()
        watch(file)
    }

    /// The line on the picture, put away.
    private func dismissProblem() {
        guard let line = shown()?.problem else { return }
        if RoomPeopleRules.isShutOut(line) { visit.state.guests = .none; return redraw() }
        switch RoomLines.dismissal(of: line, stopped: engine.roomStoppedWords, folder: engine.roomFolderWords,
                                   wake: engine.roomWakeWords,
                                   micLost: engine.roomMicLost.map(RoomModel.shortDevice)) {
        case .trouble(let kind): visit.state.trouble.dismiss(kind)
        case .stopped: engine.roomStoppedWords = nil; engine.roomStoppedForSpace = false
        case .folder: engine.roomFolderPutAway = true
        case .wake: engine.roomWakeWords = nil
        case .micLost: engine.roomMicLostPutAway = true
        case .takeFailed: engine.forgetTakeFailure()
        case .space: engine.roomSpaceDismissed = true
        case .battery: visit.state.battery.putAway()
        case .nothing: break
        }
        redraw()
    }

    /// The toolbar\u{2019}s mark, pressed: what the room itself put away is said again too.
    private func showClosedWarning() {
        let kinds = showWarningAgain()
        for kind in kinds { visit.state.trouble.bringBack(kind) }
        if kinds.contains(.batteryLow) { visit.state.battery.bringBack() }
        if kinds.contains(.diskNearlyFull) { engine.roomSpaceDismissed = false }
        if kinds.contains(.recordFailed) { (engine.roomFolderPutAway, engine.roomMicLostPutAway) = (false, false) }
        redraw()
    }

    /// Kept with the room, like the same choice in Room settings.
    private func countDown(_ seconds: Int) {
        engine.chooseRoomCountdown(seconds)
        if let id = visit.openID { RoomChanger.press(.countdown(seconds), in: id, of: visit) }
        redraw()
    }

    func wire(_ a: inout RoomActions) {
        a.record = { [weak self] in self?.record() }
        a.cancelCountdown = { [weak self] in self?.visit.waits.drop(.record); self?.engine.cancelRecordingCountdown(); self?.redraw() }
        a.toggleCountdown = { [weak self] in
            guard let self else { return }
            let next = RoomSessionRules.countdownToggled(seconds: self.engine.recordingCountdownSeconds,
                                                         remembered: self.visit.library.countdownLength)
            self.visit.library.countdownLength = next.remembered
            self.countDown(next.seconds)
        }
        a.chooseCountdown = { [weak self] seconds in
            guard let self else { return }
            // The toggle goes back to the last length counted.
            if seconds > 0 { self.visit.library.countdownLength = seconds }
            self.countDown(seconds)
        }
        a.stop = { [weak self] in
            guard let self, self.engine.roomFacts.isRecording else { return }
            // Asked already: Stop again (a double click) is not the answer.
            if self.shown()?.sheet?.asksOnTheBar == true { return }
            self.engine.requestStopRecording()
            self.redraw()
        }
        a.confirmStop = { [weak self] in self?.visit.waits.begin(.listed); self?.engine.confirmExitAsk(); self?.redraw() }
        a.pause = { [weak self] in self?.engine.togglePauseRecording(); self?.redraw() }
        a.resume = a.pause
        a.watchSaved = { [weak self] in self?.openSaved() }
        a.dismissSaved = { [weak self] in self?.putAwaySaved(); self?.redraw() }
        a.editSaved = { [weak self] in
            guard let self, let file = self.visit.state.saved?.file else { return }
            self.edit(file)
            self.openSaved()
        }
        a.sendSaved = { [weak self] in
            guard let self, let file = self.visit.state.saved?.file else { return }
            self.openSaved()
            self.openSend(file.path)
        }
        a.dismissProblem = { [weak self] in self?.dismissProblem() }
        a.showClosedWarning = { [weak self] in self?.showClosedWarning() }
    }
}

//
//  RoomSaying.swift
//  Greenroom Rooms
//
//  What is said along the picture or on the list, and the presses on it: the problem line, a short message, the card
//  for a camera that can’t be used. Foundation only, so the tests drive it with a fake.
//

import Foundation

@MainActor protocol RoomSayingEngine: AnyObject {
    func chooseRoomMic(_ uid: String)
    /// Off here and not yet off in the call: tried again.
    func retryRoomOff()
    /// The shared sound, after its tries were used up.
    func retryRoomSound()
    func log(_ message: String)
}

@MainActor final class RoomSaying {
    private let engine: RoomSayingEngine
    private let visit: RoomVisit

    /// The list's short line.
    private(set) var listMessage: String?

    var redraw: () -> Void = {}
    var publishList: () -> Void = {}
    /// The room as it was last drawn, and every press as the screens get it.
    var shown: () -> RoomModel? = { nil }
    var presses: () -> RoomActions = { RoomActions() }
    var openCameraSettings: () -> Void = {}
    var openMicSettings: () -> Void = {}
    var recordInDocuments: () -> Void = {}
    var joinGuests: () -> Void = {}
    /// Another microphone to offer in place of a silent one.
    var otherMic: () -> RoomDeviceChoice? = { nil }
    var micIsThere: (String) -> Bool = { _ in true }
    var startEngine: () -> Void = {}
    var tryCameraAgain: () -> Void = {}
    var carryOnWithoutCamera: () -> Void = {}
    var swapScreens: () -> Void = {}
    var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { wait, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { work() }
    }

    init(engine: RoomSayingEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    private func change(_ body: () -> Void) {
        body()
        redraw()
    }

    // MARK: Saying

    /// In the room when one is showing, else on the list.
    func say(_ words: String) {
        if visit.openID != nil { visit.state.toast = RoomToast(text: words, button: "OK") } else { listMessage = words; publishList() }
    }

    /// Taken back once what it told of is done.
    func unsay(_ words: String) {
        if visit.state.toast?.text == words { change { visit.state.toast = nil } }
        if listMessage == words { listMessage = nil; publishList() }
    }

    /// One line that goes by itself.
    func sayBriefly(_ words: String) {
        engine.log(words)
        again(words)
        visit.state.toast = RoomToast(text: words, button: "OK", passes: true)
        takeBack(words, after: 6)
    }

    static let undoButton = RoomIslandSaid.undo
    /// The one thing Undo would take back; a newer one replaces it.
    private var undoing: (words: String, run: () -> Void)?
    private var offering: (words: String, button: String, run: () -> Void)?

    /// What was just done, with one more thing to do about it.
    func offer(_ words: String, button: String, run: @escaping () -> Void) {
        again(words)
        offering = (words, button, run)
        visit.state.toast = RoomToast(text: words, button: button, passes: true)
        takeBack(words, after: 15)
        redraw()
    }
    private var undos = 0

    /// The island says a message once: the same words said again are put away first, so they are said again.
    private func again(_ words: String) {
        if visit.state.toast?.text == words { change { visit.state.toast = nil } }
    }

    /// A clip is saved: the picture beside it, and a press to Recordings.
    func sayClip(_ words: String) {
        engine.log(words)
        again(words)
        offering = (words, RoomClipRules.showButton, { [weak self] in
            self?.presses().unfold()
            self?.presses().showRecordings()
        })
        visit.state.toast = RoomToast(text: words, button: RoomClipRules.showButton, passes: true, still: true)
        takeBack(words, after: 8)
        redraw()
    }

    static let trashButton = "Open Trash"

    /// Deleted to free up space: nothing is free until the Trash is emptied.
    func offerTrash(_ open: @escaping () -> Void) {
        guard visit.state.largestFirst else { return }
        offer("In the Trash. The space comes back when you empty it.", button: Self.trashButton, run: open)
    }

    /// What was just done, with a short while to take it back.
    func sayUndo(_ words: String, undo: @escaping () -> Void) {
        undos += 1
        let mine = undos
        undoing = (words, undo)
        visit.state.toast = RoomToast(text: words, button: Self.undoButton, passes: true)
        later(6) { [weak self] in
            guard let self, self.undos == mine else { return }
            self.undoing = nil
            guard self.visit.state.toast?.text == words else { return }
            self.change { self.visit.state.toast = nil }
        }
    }

    private func takeBack(_ words: String, after seconds: TimeInterval) {
        later(seconds) { [weak self] in
            guard let self, self.visit.state.toast?.text == words else { return }
            self.change { self.visit.state.toast = nil }
        }
    }

    /// A room opening or closing: nothing said before it waits.
    func forget() {
        listMessage = nil
        undoing = nil
        offering = nil
    }

    // MARK: The presses

    private func fixProblem() {
        guard let line = shown()?.problem else { return }
        if RoomPeopleRules.isShutOut(line) { return presses().connectZoom() }
        if line.button == RoomsFolderRules.recordInDocuments { return recordInDocuments() }
        if [.stillHeard, .stillSeen, .notHeard].contains(line.kind) { return change { engine.retryRoomOff() } }
        if line.text == RoomPeopleRules.sharedSoundUnheard { return change { engine.retryRoomSound() } }
        switch RoomPeopleRules.fix(for: line.kind) {
        case .record: presses().record()
        case .guests: change { joinGuests() }
        case .micSettings: openMicSettings()
        case .otherMic:
            guard let mic = otherMic() else { return presses().dismissProblem() }
            // While the room\u{2019}s own is away this is only for now: it stays the room\u{2019}s, and is used when it is back.
            if let own = visit.openID.flatMap({ visit.library.room($0) })?.micUID, !own.isEmpty, !micIsThere(own) {
                change { engine.chooseRoomMic(mic.id) }
            } else {
                presses().chooseMic(mic.id)
            }
        case .stopSharing: presses().stopShare()
        case .unmutePresenter: change { PresenterSoundCore.shared.unmuteEcho() }
        case .freeSpace:
            visit.state.largestFirst = true
            presses().showRecordings()
        case nil: break
        }
    }

    private func retryOpen() {
        if visit.state.notice?.kind == .cameraBlocked { return tryCameraAgain() }
        guard visit.state.notice?.kind == .failed else { return }
        visit.state.notice = nil
        startEngine()
    }

    private func toastButton() {
        if let undoing, visit.state.toast?.button == Self.undoButton, visit.state.toast?.text == undoing.words {
            self.undoing = nil
            change { visit.state.toast = nil }
            return undoing.run()
        }
        if let offering, visit.state.toast?.text == offering.words, visit.state.toast?.button == offering.button {
            self.offering = nil
            change { visit.state.toast = nil }
            return offering.run()
        }
        let offersWindows = visit.state.toast?.button == RoomWindowWords.another
        change { visit.state.toast = nil; listMessage = nil }
        if offersWindows { presses().chooseOneWindow() }
    }

    func wire(_ a: inout RoomActions) {
        a.fixProblem = { [weak self] in self?.fixProblem() }
        a.carryOnWithoutCamera = { [weak self] in self?.carryOnWithoutCamera() }
        a.retryOpen = { [weak self] in self?.retryOpen() }
        a.openCameraSettings = { [weak self] in self?.openCameraSettings() }
        a.toastButton = { [weak self] in self?.toastButton() }
        a.dismissMessage = { [weak self] in
            guard let self else { return }
            self.change { self.visit.state.toast = nil; self.listMessage = nil }
            self.publishList()
        }
        a.toastSecondButton = { [weak self] in
            guard let self, self.visit.state.toast?.second != nil else { return }
            self.change { self.visit.state.toast = nil }
            self.swapScreens()
        }
    }
}

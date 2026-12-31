//
//  RoomYouTubeUploads.swift
//  Greenroom Rooms
//
//  A recording and YouTube: its row's state, the upload card and its presses, over a small door to the app's own
//  uploader (`CoordinatorController+YouTube`; a stub in the tests). Test-compiled: no network, no window.
//

import Foundation

/// The account's channels, as the card needs them.
struct RoomYouTubeAccount: Equatable {
    var signedIn = false
    /// The list has been read.
    var known = false
    var channels: [RoomYouTubeCard.Channel] = []
    /// A channel is there, but its sign-in ended.
    var needsReconnect = false
    var connecting = false
    /// Why connecting or uploading cannot work at all now (the server's set-up).
    var broken: String? = nil
    var defaultID = ""
    var ready: Bool { signedIn && broken == nil && !channels.isEmpty }
}

/// An upload under way or failed, as the app's job list has it.
enum RoomYouTubeJob: Equatable {
    case waiting, running(Double), stopping, failed(String)
}

@MainActor protocol RoomYouTubeDoor: AnyObject {
    var account: RoomYouTubeAccount { get }
    func job(_ file: URL) -> RoomYouTubeJob?
    /// The video this recording was last uploaded as.
    func uploaded(_ file: URL) -> (videoID: String, url: URL)?
    /// The video YouTube no longer has, by the web library's answer.
    func deletedVideoID(_ file: URL) -> String?
    /// The starting title and description.
    func draft(_ file: URL, name: String) -> (title: String, description: String)
    var unlisted: Bool { get }
    var madeForKids: Bool? { get }
    func refresh() async
    func connect() async
    func start(_ file: URL, form: RoomYouTubeForm, channelName: String)
    func stop(_ file: URL)
    func open(_ url: URL)
}

@MainActor final class RoomYouTubeUploads {
    struct Page {
        var find: (String) -> (file: URL, name: String)? = { _ in nil }
        var edited: (URL) -> Bool = { _ in false }
        var isBeingWritten: (URL) -> Bool = { _ in false }
        var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
        var signIn: (@escaping () -> Void) -> Void = { _ in }
        var copy: (String) -> Void = { _ in }
        var say: (String) -> Void = { _ in }
        var changed: () -> Void = {}
    }
    var page = Page()
    private let door: () -> RoomYouTubeDoor
    /// The recording whose card is up.
    private(set) var subject: (id: String, file: URL, name: String)?
    private var draft = (title: "", description: "")
    private var looking = false
    /// Asked for, and not yet in the job list: the channels are looked at first.
    private var starting: Set<URL> = []
    /// What was typed for an upload that may have to be tried again.
    private var typed: [URL: RoomYouTubeForm] = [:]
    private var videos: [URL: (videoID: String, url: URL)?] = [:]

    init(door: @escaping () -> RoomYouTubeDoor) { self.door = door }

    /// Something on disk or in the library moved on.
    func forget() { videos = [:] }

    private func video(_ file: URL) -> (videoID: String, url: URL)? {
        if let kept = videos[file] { return kept }
        let found = door().uploaded(file)
        videos[file] = .some(found)
        return found
    }

    private func job(_ file: URL) -> RoomYouTubeJob? {
        let job = door().job(file)
        if job != nil { starting.remove(file) }
        return job ?? (starting.contains(file) ? .waiting : nil)
    }

    // MARK: The row

    /// The row with its YouTube state. Only one that is on this Mac, whole, and the person\u{2019}s own can go there.
    func dress(_ row: RoomRecording) -> RoomRecording {
        guard !row.cloudOnly, row.problem == nil, row.holds.isEmpty, row.place != RoomRecordingPlace.sharedWithYou.words,
              let found = page.find(row.id) else { return row }
        var row = row
        var youtube = RoomYouTube(connected: door().account.ready)
        let saysGone = row.place == RoomGoneRules.youtubeWords
        let mine = video(found.file)
        let gone = door().deletedVideoID(found.file)
        switch job(found.file) {
        case .waiting: youtube.state = .waiting
        case .running(let done): youtube.state = done > 0 ? .uploading(Int(done * 100)) : .preparing
        case .stopping: youtube.state = .stopping
        case .failed(let why): youtube.state = .failed(YouTubeUploadRules.withoutOtherWay(why))
        case nil:
            if let mine, mine.videoID != gone { youtube.state = .done(mine.url) }
            else if saysGone || gone != nil { youtube.state = .deleted }
        }
        // A newer video stands where the deleted one was, before the library has heard of it.
        if saysGone, let mine, mine.videoID != gone {
            row.place = RoomRecordingPlace.thisMac.words
            row.gone = false
        }
        row.youtube = youtube
        return row
    }

    // MARK: The card

    var card: RoomYouTubeCard? {
        guard let subject else { return nil }
        let door = door()
        let account = door.account
        var card = RoomYouTubeCard(id: subject.id, name: subject.name, title: draft.title)
        card.description = draft.description
        card.unlisted = door.unlisted
        card.madeForKids = door.madeForKids
        card.channels = account.channels
        card.channelID = account.defaultID
        card.edited = page.edited(subject.file)
        let gone = door.deletedVideoID(subject.file)
        card.deleted = gone != nil && video(subject.file).map { $0.videoID == gone } != false
        if let last = typed[subject.file] {
            (card.title, card.description, card.unlisted) = (last.title, last.description, last.unlisted)
            card.channelID = last.channelID
        }
        if case .failed(let why) = job(subject.file) { card.problem = YouTubeUploadRules.withoutOtherWay(why) }
        card.stage = stage(subject.file, account)
        return card
    }

    private func stage(_ file: URL, _ account: RoomYouTubeAccount) -> RoomYouTubeCard.Stage {
        if let why = RoomYouTubeVideo.refusal(for: file) { return .blocked(why) }
        if page.isBeingWritten(file) { return .blocked("It is still being recorded or saved. Upload it once that is done.") }
        if !account.signedIn { return .signedOut }
        if account.connecting { return account.needsReconnect ? .reconnect(waiting: true) : .connect(waiting: true) }
        if let why = account.broken { return .blocked(why) }
        if !account.channels.isEmpty { return .ready }
        if looking { return .checking }
        return account.needsReconnect ? .reconnect(waiting: false) : .connect(waiting: false)
    }

    // MARK: Presses

    func fill(_ a: inout RoomActions) {
        a.youtube.open = { [weak self] in self?.open($0) }
        a.youtube.close = { [weak self] in
            self?.subject = nil
            self?.page.changed()
        }
        a.youtube.connect = { [weak self] in self?.connect() }
        a.youtube.signIn = { [weak self] in
            guard let self, let id = self.subject?.id else { return }
            self.subject = nil
            self.page.changed()
            self.page.signIn { [weak self] in self?.open(id) }
        }
        a.youtube.upload = { [weak self] in self?.upload($0) }
        a.youtube.stop = { [weak self] id in
            guard let self, let found = self.page.find(id) else { return }
            self.page.ask(RoomYouTubeRules.stopQuestion(found.name)) { [weak self] in
                self?.starting.remove(found.file)
                self?.door().stop(found.file)
                self?.page.changed()
            }
        }
        a.youtube.copyLink = { [weak self] id in
            guard let self, let found = self.page.find(id), let url = self.video(found.file)?.url else { return }
            self.page.copy(url.absoluteString)
            self.page.say("YouTube link copied")
        }
        a.youtube.openVideo = { [weak self] id in
            guard let self, let found = self.page.find(id), let url = self.video(found.file)?.url else { return }
            self.door().open(url)
        }
    }

    /// With nothing connected, the press that opened the card is the one that connects.
    func open(_ id: String) {
        guard let found = page.find(id) else { return }
        subject = (id, found.file, found.name)
        draft = door().draft(found.file, name: found.name)
        forget()
        looking = door().account.signedIn && door().account.channels.isEmpty
        page.changed()
        Task { [weak self] in await self?.look(found.file) }
    }

    func look(_ file: URL) async {
        await door().refresh()
        guard subject?.file == file else { return }
        looking = false
        let account = door().account
        if account.signedIn, account.known, account.channels.isEmpty, account.broken == nil, !account.connecting,
           RoomYouTubeVideo.refusal(for: file) == nil {
            connect()
        }
        page.changed()
    }

    private func connect() {
        Task { [weak self] in
            await self?.door().connect()
            self?.page.changed()
        }
        page.changed()
    }

    private func upload(_ form: RoomYouTubeForm) {
        guard let subject, form.missing == nil, card?.stage == .ready else { return }
        let door = door()
        typed[subject.file] = form
        starting.insert(subject.file)
        let name = door.account.channels.first { $0.id == form.channelID }?.name ?? ""
        door.start(subject.file, form: form, channelName: name)
        self.subject = nil
        page.changed()
    }
}

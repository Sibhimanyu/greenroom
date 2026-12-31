//
//  RoomYouTubeAppDoor.swift
//  Greenroom Rooms
//
//  The app's side of a recording and YouTube (`RoomYouTubeDoor`), and telling the web library of a video that took
//  a deleted one's place.
//

import AppKit
import Combine

@MainActor final class RoomYouTubeAppDoor: RoomYouTubeDoor {
    private let coordinator: CoordinatorController
    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    var account: RoomYouTubeAccount {
        let store = coordinator.youtubeStore
        let all = coordinator.youtubeChannels
        let page = coordinator.youtubePage
        let broken: String? = store.listing.flatMap {
            !$0.configured ? YouTubeServerRules.Words.notSetUp
                : $0.problem == .ownAppBroken ? YouTubeServerRules.Words.ownAppBroken
                : $0.problem == .greenroomAppBroken ? YouTubeServerRules.Words.greenroomAppBroken : nil
        }
        return RoomYouTubeAccount(
            signedIn: store.signedIn, known: store.listing != nil,
            channels: all.filter { !$0.needsReconnect }.map { .init(id: $0.id, name: YouTubeServerRules.displayName($0)) },
            needsReconnect: all.contains { $0.needsReconnect }, connecting: page.connecting, broken: broken,
            defaultID: YouTubeServerRules.initialSelection(all, defaultID: coordinator.youtubeDefaultChannelID) ?? "")
    }

    func job(_ file: URL) -> RoomYouTubeJob? {
        let id = CoordinatorController.youtubeJobID(file)
        // A problem found before the upload joined the job list has no job.
        let failure = coordinator.youtubeFailure.flatMap { $0.file == file ? $0.problem : nil }
        let said = failure.map { "\($0.title). \($0.detail)" }
        guard let item = JobCenter.shared.item(id) else { return said.map { .failed($0) } }
        switch item.state {
        case .done: return nil
        case .failed: return .failed(said ?? item.detail ?? "Try again.")
        default:
            if coordinator.youtubeTasks[id]?.isCancelled == true { return .stopping }
            return item.state == .queued ? .waiting : .running(item.progress)
        }
    }

    func uploaded(_ file: URL) -> (videoID: String, url: URL)? {
        guard let upload = SessionMetadata.load(in: file.deletingLastPathComponent()).upload(for: file),
              let url = URL(string: upload.url) else { return nil }
        return (upload.videoID, url)
    }

    func deletedVideoID(_ file: URL) -> String? { Self.goneRow(file)?.youtubeID }

    private static func goneRow(_ file: URL) -> AccountRules.Row? {
        let gone = LibraryClient.shared.gridRows.filter { $0.mine && $0.youtubeGone }
        guard !gone.isEmpty else { return nil }
        let folder = file.deletingLastPathComponent()
        return ShareController.loaded?.libraryRow(forFolder: folder.path, rows: gone)
            ?? gone.first { $0.localKey == CarrierRules.packageKey(folderName: folder.lastPathComponent) }
    }

    func draft(_ file: URL, name: String) -> (title: String, description: String) {
        let draft = coordinator.youtubeDraft(for: file)
        return (name, draft.description)
    }

    /// Private, unless a choice was saved before.
    var unlisted: Bool {
        UserDefaults.standard.object(forKey: SavedSettings.youtubePrivacy.key) != nil && coordinator.youtubePrivacy == "unlisted"
    }

    var madeForKids: Bool? { coordinator.youtubeMadeForKids }

    func refresh() async { await coordinator.youtubeStore.refresh() }
    func connect() async { await coordinator.youtubeStore.connect() }

    func start(_ file: URL, form: RoomYouTubeForm, channelName: String) {
        guard let madeForKids = form.madeForKids else { return }
        // The last try's reason is not this one's.
        if coordinator.youtubeFailure?.file == file { coordinator.youtubeFailure = nil }
        JobCenter.shared.dismiss(CoordinatorController.youtubeJobID(file))
        coordinator.startYouTubeUpload(file, details: YouTubeUploadDetails(
            title: form.title, description: form.description, privacy: form.unlisted ? "unlisted" : "private",
            madeForKids: madeForKids, channelID: form.channelID, channelName: channelName))
    }

    func stop(_ file: URL) { JobCenter.shared.cancel(CoordinatorController.youtubeJobID(file)) }
    func open(_ url: URL) { NSWorkspace.shared.open(url) }

    /// Something a row or the card says changed. `moved`: a job started, ended or left, or the library did.
    func follow(moved: @escaping () -> Void, changed: @escaping () -> Void) -> [AnyCancellable] {
        [
            JobCenter.shared.$items
                .map { $0.filter { $0.kind == .youtube }.map { "\($0.id)|\($0.state)" } }
                .removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { _ in moved() },
            LibraryClient.shared.$rows.map { _ in () }.dropFirst().receive(on: DispatchQueue.main).sink { moved() },
            JobCenter.shared.$items.map { $0.filter { $0.kind == .youtube }.map { Int($0.progress * 100) } }
                .removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { _ in changed() },
            coordinator.youtubeStore.objectWillChange.receive(on: DispatchQueue.main).sink { _ in changed() },
            coordinator.$youtubeFailure.dropFirst().receive(on: DispatchQueue.main).sink { _ in changed() },
        ]
    }

    /// A video that takes a deleted one\u{2019}s place is given to the recording\u{2019}s page on the web too, which clears
    /// "Deleted from YouTube" there and on every Mac. Only then: an upload otherwise tells the library nothing.
    static func replaced(_ file: URL, url: URL) async {
        guard let row = goneRow(file) else { return }
        await LibraryClient.shared.replaceYouTube(row.id, url: url)
    }
}

//
//  CoordinatorController+YouTube.swift
//  Greenroom
//
//  What happens to a recording after it is saved, and the YouTube account.
//
//  Two ways to YouTube, both always offered:
//  - Upload from Greenroom: the account's YouTube connection (held by the
//    server, YouTubeConnectionStore; connected from Settings, here or on the
//    web), then the upload sheet
//    (YouTubeUploadSheet): title and description from the session, Unlisted
//    by default, a required Made for Kids answer, and the YouTube Terms line
//    (API Services Terms §9.1). The upload runs in the background with its
//    progress in the menu bar; the link lands on the clipboard.
//  - Upload in YouTube Studio: no sign-in at all. Opens YouTube's upload
//    page, shows the recording in Finder, and copies the title and
//    description (YouTubeStudioHandoff).
//
//  This is the one place Greenroom sends meeting content off the Mac, which
//  is why "After a recording" is a mode with "Do nothing" first, and why
//  every upload from the sheet is the person's own click.
//
import AppKit
import AVFoundation
import Foundation

/// The upload sheet's starting values.
struct YouTubeUploadDraft: Identifiable, Equatable {
    let id = UUID()
    let file: URL
    var title: String
    var description: String
}

/// An upload that did not go through, kept so the session page and the
/// toast can offer the way on.
struct YouTubeUploadFailure: Equatable {
    let file: URL
    let details: YouTubeUploadDetails
    let problem: YouTubeProblem
}

extension CoordinatorController {

    // MARK: The account's YouTube connection (the server's truth, YouTubeConnectionStore)

    /// At the end of launch: follow the Greenroom sign-in, and redraw views when the connection changes.
    func startYouTube() {
        youtubeStore.legacyCredentials = { [weak self] in
            guard let self else { return ("", "") }
            self.loadSecretsIfNeeded()
            return (self.youtubeClientID, self.youtubeClientSecret)
        }
        youtubeStore.attach()
        youtubeStore.onConnected = { [weak self] in self?.retryYouTubeAfterConnect() }
        youtubeStore.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &youtubeBag)
    }

    /// The channel is connected again: an upload that failed for want of it goes once more by itself (CM20).
    func retryYouTubeAfterConnect() {
        guard let f = youtubeFailure else { return }
        let needs = f.problem.actions.contains { $0 == .connect || $0 == .reconnect }
        guard ConnectRetryRules.wantsRetry(needsConnect: needs), youtubeAutoRetry.take(f.file.path) else { return }
        log("YouTube is connected again \u{2014} trying the upload once more.")
        ToastController.show(ConnectRetryRules.toastTitle, detail: ConnectRetryRules.toastDetail(title: f.details.title), kind: .working, dismissAfter: 4)
        Task { await uploadToYouTube(f.file, details: f.details) }
    }

    /// The connected channels, as the server lists them.
    var youtubeChannels: [YouTubeConnectedChannel] { youtubeStore.channels }

    /// A channel is connected to the account.
    var youtubeConnected: Bool { !youtubeChannels.isEmpty }

    /// The default channel: where uploads start and automatic uploads go.
    var youtubeDefaultChannel: YouTubeConnectedChannel? {
        YouTubeServerRules.defaultChannel(in: youtubeChannels, defaultID: youtubeDefaultChannelID)
    }

    /// The default channel's name and picture, for "Connected as".
    var youtubeChannel: YouTubeChannel? { youtubeDefaultChannel?.channel }

    /// The channel for an id; the default when it is nil or empty (old records). Nil when a named one is not connected.
    func youtubeChannel(for id: String?) -> YouTubeConnectedChannel? {
        YouTubeServerRules.resolved(requested: id, in: youtubeChannels, defaultID: youtubeDefaultChannelID)
    }

    /// What Settings, the guide and the upload sheet show.
    var youtubePage: YouTubeServerRules.Page { youtubeStore.page(defaultID: youtubeDefaultChannelID) }

    /// Uploads can go: signed in to Greenroom, a usable channel, no problem with the Google app.
    var youtubeReadyToUpload: Bool { youtubePage.readyToUpload }

    /// Whether the connection is through the account's own Google app (words only).
    private var youtubeUsesOwnApp: Bool { youtubeStore.listing?.ownApp ?? false }

    /// The setup guide's YouTube step, at a spot (Settings' "Use your own Google app…").
    func openYouTubeSetupGuide(at spot: YouTubeGuideSpot = .ownApp) {
        NSApp.activate(ignoringOtherApps: true)
        youtubeGuideSpot = spot
        presentOnboarding()
    }

    /// Access tokens for one channel, from the server (cached until 60 s before they expire). No id (or an unknown one): the
    /// default channel. A named channel that is not connected: `notConnected`, never another.
    func youtubeTokenProvider(channelID: String? = nil) -> () async throws -> String {
        guard let channel = youtubeChannel(for: channelID) else {
            return { throw YouTubeConnectionError.notConnected }
        }
        let id = channel.id
        let store = youtubeStore
        return { try await store.accessToken(channelID: id) }
    }

    // MARK: After a recording

    /// Every recording ends here - the ⌃⌥⌘R stop and End Session's stop both
    /// call it with the final path the recorder reported. Never blocks the
    /// caller. Once nothing is live, the after-session card shows (its Upload
    /// opens the upload sheet); a recording stopped mid-meeting waits for the
    /// meeting to end. Automatic upload starts at once, when it can.
    func recordingFinished(path: String) {
        let file = URL(fileURLWithPath: path)
        lastFinishedRecording = file
        if RoomsSurface.isOn, roomTakeFile != file { roomTakeFile = file }   // a room may have said it already
        if !phase.isSessionUp { presentFinishedSession() }
        // Rooms: nothing goes to YouTube unless it is asked for; the old app's setting has no switch here.
        guard youtubeUploadMode == .automatic, !RoomsSurface.isOn else { return }
        if YouTubeServerRules.warnAutomaticUpload(automatic: true, ready: youtubeReadyToUpload) {
            ToastController.show("Automatic YouTube upload did not start", detail: "YouTube isn’t connected. Open Settings → Connections → YouTube.", kind: .failure, dismissAfter: nil, action: { [weak self] in Task { @MainActor in self?.openSettings(tab: "connections") } })
            return
        }
        guard let madeForKids = youtubeMadeForKids else {
            log("Automatic YouTube upload needs the Made for Kids answer in Settings \u{2192} Connections \u{2192} YouTube; not uploaded.")
            return
        }
        let draft = youtubeDraft(for: file)
        // Automatic uploads go to the default channel (channelID empty).
        let details = YouTubeUploadDetails(title: draft.title, description: draft.description,
                                           privacy: youtubePrivacy, madeForKids: madeForKids)
        Task { await uploadToYouTube(file, details: details) }
    }

    /// Opens the upload sheet for a recording. `title` is the session's name
    /// when the caller knows it.
    func presentYouTubeUpload(_ file: URL, title: String? = nil) {
        Task { await youtubeStore.refresh() }
        var draft = youtubeDraft(for: file)
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { draft.title = title }
        youtubeUploadDraft = draft
    }

    /// The sheet's starting title and description: the session's name (or the
    /// meeting name and the date), and the day it was recorded.
    func youtubeDraft(for file: URL) -> YouTubeUploadDraft {
        let recorded = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        let saved = SessionMetadata.load(in: file.deletingLastPathComponent()).title?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = className.trimmingCharacters(in: .whitespaces)
        let title = saved.flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(name.isEmpty ? "Meeting" : name) \u{00B7} \(recorded.formatted(date: .abbreviated, time: .omitted))"
        let base = YouTubeUploadRules.defaultDescription(recordedOn: recorded)
        let duration = chapterDuration(of: file)
        return YouTubeUploadDraft(file: file, title: title,
                                  description: YouTubeChapterRules.description(
                                      base: base, markers: chapterMarkers(for: file, duration: duration), duration: duration))
    }

    /// The session's audience questions and clips as chapter candidates. Both are kept in seconds from the take's
    /// first frame with pauses removed, which is how the MP4 itself is written (`PauseClock` shifts later frames back),
    /// so they are positions in the uploaded file. An edited save (trimmed, joined, sped up) has no record of what was
    /// kept, so its times would be wrong: it gets none.
    private func chapterMarkers(for file: URL, duration: Double) -> [YouTubeChapterMarker] {
        guard SessionMetadata.load(in: file.deletingLastPathComponent()).editedFrom == nil else { return [] }
        // Rooms edits move the times too, and a question asked in a removed part must not go in the description.
        if RoomsSurface.isOn, RoomEditRender.needsMaking(take: file) || RoomYouTubeVideo.refusal(for: file) != nil { return [] }
        let clips = SessionClipStore.load(for: file).map {
            YouTubeChapterMarker(time: $0.startSeconds, kind: .clip, text: "", asker: "")
        }
        let questions = QuestionTrack.read(QuestionLogStore.load(for: file), takeEnd: duration).visible.compactMap { item -> YouTubeChapterMarker? in
            guard let at = item.firstTime else { return nil }
            return YouTubeChapterMarker(time: at, kind: .question, text: item.text, asker: QuestionWords.asker(item))
        }
        return questions + clips
    }

    /// The file's length in seconds, 0 when it cannot be read (then no chapters are written).
    private func chapterDuration(of file: URL) -> Double {
        let seconds = AVURLAsset(url: file).duration.seconds
        return seconds.isFinite ? seconds : 0
    }

    /// The sheet's Upload. The Made for Kids answer is remembered for next time, and so is the channel: it becomes
    /// the default.
    func startYouTubeUpload(_ file: URL, details: YouTubeUploadDetails) {
        youtubeMadeForKids = details.madeForKids
        if let channel = youtubeChannel(for: details.channelID) { youtubeDefaultChannelID = channel.id }
        youtubeUploadDraft = nil
        Task { await uploadToYouTube(file, details: details) }
    }

    /// Asks for an upload: it joins the Activity centre and starts when no other YouTube upload runs (one at a time).
    func uploadToYouTube(_ file: URL, details given: YouTubeUploadDetails) async {
        // The server's answer right before an upload, so what is shown and what is used agree.
        await youtubeStore.refresh()
        guard youtubeReadyToUpload else {
            let kind: YouTubeProblem.Kind = !youtubeStore.signedIn ? .notSignedIn
                : youtubeChannels.isEmpty ? .notConnected : .signInEnded
            reportYouTubeFailure(file, given, YouTubeErrorRules.problem(kind, sharedApp: !youtubeUsesOwnApp))
            return
        }
        guard !YouTubeServerRules.isMissing(requested: given.channelID, in: youtubeChannels) else {
            reportYouTubeFailure(file, given, YouTubeErrorRules.channelMissing(given.channelName))
            return
        }
        // The channel is settled now, so a retry goes to the same one even if the default changes meanwhile.
        var settled = given
        let chosen = youtubeChannel(for: given.channelID)
        settled.channelID = chosen?.id ?? ""
        settled.channelName = chosen.map(YouTubeServerRules.displayName) ?? ""
        let details = settled
        let id = Self.youtubeJobID(file)
        guard !JobCenter.shared.isActive(id) else { return }
        var item = JobItem(id: id, kind: .youtube, title: details.title, state: .queued)
        item.sessionPath = file.deletingLastPathComponent().path
        item.ownsFailureToast = true
        var controls = JobCenter.Controls()
        controls.retry = { [weak self] in Task { await self?.uploadToYouTube(file, details: details) } }
        controls.start = { [weak self] in self?.youtubeTasks[id] = Task { await self?.runYouTubeUpload(file, details: details) } }
        // A running upload ends itself and leaves the list; nothing of a stopped one stays on YouTube.
        controls.cancel = { [weak self] in self?.youtubeTasks[id]?.cancel() }
        JobCenter.shared.add(item, controls: controls)
        if isUploadingToYouTube { log("Another upload is still running \u{2014} this one waits its turn (see Activity).") }
    }

    static func youtubeJobID(_ file: URL) -> String { "youtube:\(file.path)" }

    private func runYouTubeUpload(_ file: URL, details: YouTubeUploadDetails) async {
        let jobID = Self.youtubeJobID(file)
        defer { youtubeTasks[jobID] = nil }
        isUploadingToYouTube = true
        youtubeUploadProgress = 0
        if youtubeFailure?.file == file { youtubeFailure = nil }
        defer {
            isUploadingToYouTube = false
            youtubeUploadProgress = nil
        }

        // Disconnected, or another account signed in, while this waited its turn.
        if YouTubeServerRules.isMissing(requested: details.channelID, in: youtubeChannels) {
            let problem = YouTubeErrorRules.channelMissing(details.channelName)
            reportYouTubeFailure(file, details, problem, notify: false)
            JobCenter.shared.fail(jobID, reason: problem.detail)
            return
        }

        let privacy = details.privacy
        let channel = youtubeChannel(for: details.channelID)
        let channelNote = channel.map { " to \(YouTubeServerRules.displayName($0))" } ?? ""
        log("Uploading to YouTube\(channelNote) (\(privacy), made for kids: \(details.madeForKids ? "yes" : "no")): \(details.title)\u{2026} Progress is in the menu bar.")
        let where_ = RoomsSurface.isOn ? "progress is on its row in Recordings" : "progress in the menu bar"
        ToastController.show("Uploading to YouTube in the background", detail: "\(details.title) \u{2014} \(where_), a notification when it is done.", kind: .working, dismissAfter: 4)

        var lastLoggedQuarter = 0
        // R63.6: what is sent is the take's finished picture. Chat and reactions are not in the recording's own file, so when
        // any show in it `FinishedVideo` draws them into a copy (sent, then deleted); an older take is sent as it is.
        var picture = FinishedVideo.Finished(url: file, isCopy: false)
        do {
            var token = youtubeTokenProvider(channelID: details.channelID)
            var edited: URL?
            if RoomsSurface.isOn {
                // An edited recording goes edited or not at all, and stops if it is edited again on the way.
                token = RoomYouTubeVideo.unchanged(file, since: RoomYouTubeVideo.stamp(file), token: token)
                edited = try await RoomYouTubeVideo.made(for: file)
            }
            if let edited {
                picture = FinishedVideo.Finished(url: edited, isCopy: true)
            } else {
                do {
                    if FinishedVideo.of(file).overlays != nil { log("Adding chat and reactions to the video before it is uploaded\u{2026}") }
                    picture = try await FinishedVideo.of(file).finishedFile()
                } catch {
                    log("Couldn't add chat and reactions to the upload (\(error.localizedDescription)) \u{2014} uploading the recording as recorded.")
                }
            }
            defer { picture.discard() }
            try Task.checkCancellation()
            let result = try await YouTubeUploader.upload(
                file: picture.url,
                details: details,
                token: token,
                progress: { fraction in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.youtubeUploadProgress = fraction
                        JobCenter.shared.update(jobID, progress: fraction)
                        // The status log gets the quarters, not every chunk.
                        let quarter = Int(fraction * 4)
                        if quarter > lastLoggedQuarter, quarter < 4 {
                            lastLoggedQuarter = quarter
                            self.log("YouTube upload \(quarter * 25)%\u{2026}")
                        }
                    }
                })
            // The link lives with the session from now on: Sessions shows it
            // under the recording, and the folder carries it.
            SessionMetadata.recordUpload(of: file, videoID: result.videoID, url: result.url.absoluteString,
                                         privacy: privacy, title: YouTubeUploadRules.title(details.title),
                                         channelID: YouTubeServerRules.recordedChannelID(channel?.id))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result.url.absoluteString, forType: .string)
            log("Uploaded to YouTube (\(privacy)): \(result.url.absoluteString) \u{2014} link copied, and kept with the session.")
            youtubeAutoRetry.reset(file.path)
            JobCenter.shared.finish(jobID, note: "The \(privacy) link is on your clipboard.")
            if RoomsSurface.isOn { await RoomYouTubeAppDoor.replaced(file, url: result.url) }
        } catch {
            if Task.isCancelled {
                log("YouTube upload stopped: \(details.title).")
                return JobCenter.shared.remove(jobID)
            }
            log("YouTube upload failed: \(error.localizedDescription) \u{2014} the recording is still in Documents/Greenroom.")
            let problem = youtubeProblem(for: error, channel: channel)
            reportYouTubeFailure(file, details, problem, notify: false)
            var network = error is URLError
            if case YouTubeUploader.UploadError.gaveUp = error { network = true }
            JobCenter.shared.fail(jobID, reason: problem.detail, network: network)
        }
    }

    /// Plain words and buttons for any error from sign-in or upload.
    /// `channel`: the one the call was for, so a refusal can name it.
    func youtubeProblem(for error: Error, channel: YouTubeConnectedChannel? = nil) -> YouTubeProblem {
        let shared = !youtubeUsesOwnApp
        switch error {
        case YouTubeConnectionError.reconnect:
            return YouTubeErrorRules.problem(.signInEnded, sharedApp: shared)
        case YouTubeConnectionError.notSignedIn:
            return YouTubeErrorRules.problem(.notSignedIn, sharedApp: shared)
        case YouTubeConnectionError.notConnected:
            return YouTubeErrorRules.problem(.notConnected, sharedApp: shared)
        case YouTubeConnectionError.unreachable:
            return YouTubeErrorRules.problem(.connection, sharedApp: shared)
        case YouTubeUploader.UploadError.unreadable:
            return YouTubeErrorRules.problem(.unreadable, sharedApp: shared)
        case YouTubeUploader.UploadError.gaveUp, is URLError:
            return YouTubeErrorRules.problem(.connection, sharedApp: shared)
        case YouTubeUploader.UploadError.api(let status, let reason, let message):
            return YouTubeErrorRules.problem(status: status, reason: reason, message: message, sharedApp: shared,
                                            channelName: channel.map(YouTubeServerRules.displayName))
        default:
            var p = YouTubeErrorRules.problem(.other, sharedApp: shared)
            p.detail = error.localizedDescription
            return p
        }
    }

    private func reportYouTubeFailure(_ file: URL, _ details: YouTubeUploadDetails, _ problem: YouTubeProblem, notify: Bool = true) {
        let failure = YouTubeUploadFailure(file: file, details: details, problem: problem)
        youtubeFailure = failure
        // The toast's click is the first way on; the session page shows all of them.
        // In rooms the row has the ways on, and YouTube Studio is never offered: it would show the unedited file.
        let first = RoomsSurface.isOn ? nil : problem.actions.first
        ToastController.show(problem.title,
                             detail: "\(RoomsSurface.isOn ? YouTubeUploadRules.withoutOtherWay(problem.detail) : problem.detail) \(YouTubeErrorRules.savedNote)"
                                + (first.map { " Click to \($0.title.lowercased())." } ?? ""),
                             kind: .failure,
                             action: first.map { action in { [weak self] in self?.performYouTubeAction(action, failure: failure) } })
        // A failed job is announced by the Activity centre (once, grouped by session); a failure before any job is told here.
        if notify { Notifier.post(title: problem.title, body: "\(details.title): \(problem.detail)") }
    }

    /// A problem's button.
    func performYouTubeAction(_ action: YouTubeAction, failure: YouTubeUploadFailure?) {
        switch action {
        case .signIn:
            openSettings(tab: "account")
        case .connect, .reconnect, .addChannel:
            Task { await youtubeStore.connect() }
        case .openStudio:
            if let failure {
                uploadInYouTubeStudio(failure.file, title: failure.details.title, description: failure.details.description)
            } else {
                NSWorkspace.shared.open(YouTubeStudioHandoff.uploadURL)
            }
        case .tryAgain:
            guard let failure else { return }
            Task { await uploadToYouTube(failure.file, details: failure.details) }
        case .createChannel:
            NSWorkspace.shared.open(YouTubeUploadRules.createChannelURL)
        case .openCloudConsole:
            NSWorkspace.shared.open(YouTubeUploadRules.cloudConsoleURL)
        case .chooseChannel:
            if let failure { presentYouTubeUpload(failure.file, title: failure.details.title) }
        }
    }

    // MARK: Upload in YouTube Studio (no sign-in)

    /// Opens YouTube's upload page, shows the recording in Finder selected,
    /// and copies the title and description.
    func uploadInYouTubeStudio(_ file: URL, title: String, description: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(YouTubeStudioHandoff.clipboardText(title: title, description: description),
                                       forType: .string)
        NSWorkspace.shared.activateFileViewerSelecting([file])
        NSWorkspace.shared.open(YouTubeStudioHandoff.uploadURL)
        youtubeUploadDraft = nil
        log("Opened YouTube Studio for \(file.lastPathComponent); title and description copied.")
        ToastController.show(YouTubeStudioHandoff.toastTitle, detail: YouTubeStudioHandoff.toastDetail)
    }

    // MARK: Rename on YouTube (Sessions window)

    /// Changes the title of an uploaded video and remembers it in the session
    /// folder. Returns nil on success, or the message to show.
    func renameYouTubeVideo(_ upload: SessionMetadata.Upload, in folder: URL, to title: String) async -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "The title cannot be empty." }
        // The channel it was uploaded to; a record from before several channels uses the default.
        guard let channel = youtubeChannel(for: upload.channelID) else { return youtubeMissingMessage(upload) }
        do {
            try await YouTubeUploader.rename(
                videoID: upload.videoID, title: trimmed, description: "Recorded with Greenroom.",
                token: youtubeTokenProvider(channelID: channel.id))
            SessionMetadata.updateUploadTitle(videoID: upload.videoID, to: trimmed, in: folder)
            log("Renamed on YouTube: \u{201C}\(trimmed)\u{201D} (\(upload.url)).")
            return nil
        } catch {
            log("Couldn't rename on YouTube: \(error.localizedDescription)")
            if let uploadError = error as? YouTubeUploader.UploadError, case .api(let status, _, _) = uploadError,
               YouTubeLegacyVideoRules.needsStudio(channelID: upload.channelID, status: status) {
                return YouTubeLegacyVideoRules.message
            }
            let p = youtubeProblem(for: error, channel: channel)
            return "\(p.title). \(p.detail)"
        }
    }

    /// Why rename or delete cannot reach the video's channel.
    private func youtubeMissingMessage(_ upload: SessionMetadata.Upload) -> String {
        guard !youtubeChannels.isEmpty, YouTubeServerRules.isMissing(requested: upload.channelID, in: youtubeChannels) else {
            return YouTubeConnectionError.notConnected.localizedDescription
        }
        return "The channel this video is on isn\u{2019}t connected. Connect it in Settings \u{2192} Connections \u{2192} YouTube."
    }

    // MARK: Delete from YouTube (Sessions window)

    /// Deletes an uploaded video from the channel and forgets its link.
    /// The recording on this Mac is not touched. Returns nil on success, or
    /// the message to show.
    func deleteYouTubeVideo(_ upload: SessionMetadata.Upload, in folder: URL) async -> String? {
        guard let channel = youtubeChannel(for: upload.channelID) else { return youtubeMissingMessage(upload) }
        do {
            try await YouTubeUploader.delete(videoID: upload.videoID, acceptNotFound: !(upload.channelID?.isEmpty ?? true), token: youtubeTokenProvider(channelID: channel.id))
            SessionMetadata.forgetUpload(videoID: upload.videoID, in: folder)
            log("Deleted from YouTube: \u{201C}\(upload.title)\u{201D} (\(upload.url)). The recording is still in Documents/Greenroom.")
            return nil
        } catch {
            log("Couldn't delete from YouTube: \(error.localizedDescription)")
            if let uploadError = error as? YouTubeUploader.UploadError, case .api(let status, _, _) = uploadError,
               YouTubeLegacyVideoRules.needsStudio(channelID: upload.channelID, status: status) {
                return YouTubeLegacyVideoRules.message
            }
            let p = youtubeProblem(for: error, channel: channel)
            return "\(p.title). \(p.detail)"
        }
    }

    // MARK: Channels: connect, default, disconnect (Settings \u{2192} Connections \u{2192} YouTube, the upload sheet)

    /// Makes a channel the one uploads start on.
    func makeYouTubeChannelDefault(_ id: String) {
        guard youtubeChannels.contains(where: { $0.id == id }) else { return }
        youtubeDefaultChannelID = id
    }

    /// Disconnects one channel from the account (the server forgets it, here and on the web). The others stay.
    func disconnectYouTubeChannel(_ id: String) async {
        guard let channel = youtubeChannels.first(where: { $0.id == id }) else { return }
        await youtubeStore.disconnect(id)
        if youtubeDefaultChannelID == id { youtubeDefaultChannelID = "" }
        log("YouTube channel disconnected: \(YouTubeServerRules.displayName(channel)).")
    }

    /// Removes the account's own Google app (the account's vault; Greenroom's app is used again), then lists again.
    func removeYouTubeOwnApp() async {
        _ = await ConnectionsStore.shared.removeOwnApp(.youtube)
        await youtubeStore.refresh()
    }
}

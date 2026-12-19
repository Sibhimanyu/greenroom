//
//  CoordinatorController+YouTube.swift
//  Greenroom
//
//  What happens to a recording after it is saved, and the YouTube account.
//
//  Two ways to YouTube, both always offered:
//  - Upload from Greenroom: Sign in with Google (Greenroom's shared Google
//    app by default, or your own, YouTubeRouteRules), then the upload sheet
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

    // MARK: Which Google app

    var youtubeRouteFacts: YouTubeRouteFacts {
        YouTubeRouteFacts(prefersOwnApp: youtubeUsesOwnApp, sharedClientID: YouTubeOAuth.sharedClient.id,
                          ownClientID: youtubeClientID, ownClientSecret: youtubeClientSecret)
    }

    /// What Sign in with Google uses now. Read from views, so it does not
    /// load the secret itself: whoever shows it calls loadSecretsIfNeeded().
    var youtubeSignInRoute: YouTubeRoute {
        YouTubeRouteRules.signInRoute(youtubeRouteFacts)
    }

    /// The chosen option's account, for Settings, the guide and the upload sheet.
    var youtubeAccountFacts: YouTubeAccountFacts {
        // The chosen app's channels decide "signed in here"; with none there, the sign-in that exists is the other app's.
        let here = youtubeChannelsHere
        return YouTubeAccountFacts(route: youtubeRouteFacts, signedIn: youtubeConnected,
                                   tokenApp: here.isEmpty ? (youtubeChannels.first?.app ?? youtubeChosenApp) : youtubeChosenApp,
                                   channelName: youtubeDefaultChannel?.name, signingIn: youtubeSigningIn,
                                   channelCount: max(here.count, 1))
    }

    // MARK: Which channels

    /// The Google app Sign in and uploads use now.
    var youtubeChosenApp: YouTubeGoogleApp { youtubeUsesOwnApp ? .own : .shared }

    /// The connected channels of the chosen app: what the upload sheet's picker and Settings' list show.
    var youtubeChannelsHere: [YouTubeConnectedChannel] { YouTubeChannelRules.channels(youtubeChannels, for: youtubeChosenApp) }

    /// The chosen app's default channel: where uploads start and automatic uploads go.
    var youtubeDefaultChannel: YouTubeConnectedChannel? {
        YouTubeChannelRules.defaultChannel(in: youtubeChannelsHere, defaultID: youtubeDefaultChannelID)
    }

    /// The channel for an id, or the default when it is nil, empty (old records) or no longer connected. Falls back
    /// to any connected channel when the chosen app has none, so records from the other app can still be renamed or deleted.
    func youtubeChannel(for id: String?) -> YouTubeConnectedChannel? {
        if let id, !id.isEmpty, let hit = youtubeChannels.first(where: { $0.id == id }) { return hit }
        return youtubeDefaultChannel ?? YouTubeChannelRules.defaultChannel(in: youtubeChannels, defaultID: youtubeDefaultChannelID)
    }

    /// The saved list at launch, without channels whose token is gone, plus the sign-in from before several channels
    /// as a legacy entry (YouTubeChannelRules.migration).
    static func initialYouTubeChannels(defaults: UserDefaults) -> [YouTubeConnectedChannel] {
        var list = YouTubeChannelRules.keeping(SavedSettings.youtubeChannels.load(from: defaults)) {
            YouTubeAuth.hasToken(channelID: $0)
        }
        if YouTubeChannelRules.migration(legacyTokenPresent: YouTubeAuth.hasLegacyToken, list: list, readChannel: nil) == .keepAsLegacy {
            let old = SavedSettings.youtubeChannel.load(from: defaults)
            list.append(YouTubeConnectedChannel(id: YouTubeChannelRules.legacyID, name: old?.name ?? "",
                                                avatarURL: old?.avatarURL, app: YouTubeAuth.legacyTokenApp))
        }
        return list
    }

    /// Keeps the default and the "Signed in as" mirror in step with the list.
    func youtubeChannelsDidChange() {
        let id = YouTubeChannelRules.defaultID(afterChangeTo: youtubeChannels, current: youtubeDefaultChannelID)
        if id != youtubeDefaultChannelID { youtubeDefaultChannelID = id }
        syncYouTubeChannelMirror()
    }

    func syncYouTubeChannelMirror() {
        let now = youtubeDefaultChannel?.channel
        if youtubeChannel != now { youtubeChannel = now }
    }

    /// At the end of launch: the mirror, and moving a legacy sign-in under its channel when it needs no secret to refresh.
    func startYouTubeChannelsAtLaunch() {
        syncYouTubeChannelMirror()
        if youtubeChannels.contains(where: { $0.id == YouTubeChannelRules.legacyID && $0.app == .shared }) {
            Task { @MainActor [weak self] in await self?.upgradeLegacyYouTubeSignIn() }
        }
    }

    var youtubeAccountChoice: YouTubeAccountChoice { YouTubeAccountRules.choice(youtubeAccountFacts) }

    /// Uploads can go: signed in through the CHOSEN Google app. A sign-in from
    /// the other app never stands in for it (no silent fallback).
    var youtubeReadyToUpload: Bool {
        loadSecretsIfNeeded()
        return youtubeAccountChoice.readyToUpload
    }

    /// The setup guide's YouTube step, at a spot (Settings' "Set up… / Edit setup…").
    func openYouTubeSetupGuide(at spot: YouTubeGuideSpot = .ownApp) {
        NSApp.activate(ignoringOtherApps: true)
        youtubeGuideSpot = spot
        presentOnboarding()
    }

    /// The client for an app. Your own: the pasted fields, trimmed (a pasted
    /// secret often arrives with a trailing newline, and Google answers that
    /// with "invalid secret").
    private func youtubeClient(_ app: YouTubeGoogleApp) -> YouTubeOAuthClient {
        switch app {
        case .shared: return YouTubeOAuth.sharedClient
        case .own:
            loadSecretsIfNeeded()
            return YouTubeOAuthClient(id: youtubeClientID.trimmingCharacters(in: .whitespacesAndNewlines),
                                      secret: youtubeClientSecret.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Access tokens for one channel's sign-in, refreshed with the app that issued it. No id (or an unknown one):
    /// the default channel.
    func youtubeTokenProvider(channelID: String? = nil) -> () async throws -> String {
        guard let channel = youtubeChannel(for: channelID) else {
            return { throw YouTubeAuth.AuthError.notConnected }
        }
        let client = youtubeClient(channel.app)
        let id = channel.id
        return { try await YouTubeAuth.accessToken(channelID: id, client: client) }
    }

    private var youtubeTokenIsShared: Bool { (youtubeDefaultChannel?.app ?? youtubeChosenApp) == .shared }

    // MARK: After a recording

    /// Every recording ends here - the ⌃⌥⌘R stop and End Session's stop both
    /// call it with the final path the recorder reported. Never blocks the
    /// caller. Once nothing is live, the after-session card shows (its Upload
    /// opens the upload sheet); a recording stopped mid-meeting waits for the
    /// meeting to end. Automatic upload starts at once, when it can.
    func recordingFinished(path: String) {
        let file = URL(fileURLWithPath: path)
        lastFinishedRecording = file
        if !phase.isSessionUp { presentFinishedSession() }
        guard youtubeUploadMode == .automatic else { return }
        guard youtubeReadyToUpload else {
            log("YouTube upload is on, but nobody is signed in through the chosen Google app \u{2014} the card after the meeting has Upload to YouTube.")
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
        loadSecretsIfNeeded()
        var draft = youtubeDraft(for: file)
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { draft.title = title }
        youtubeUploadDraft = draft
    }

    /// The sheet's starting title and description: the session's name (or the
    /// meeting name and the date), and the day it was recorded.
    private func youtubeDraft(for file: URL) -> YouTubeUploadDraft {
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

    /// After a failed call: if Google ended a channel's sign-in, its stored token is
    /// already cleared, so drop just that channel from the list (the others stay).
    /// Returns true when that happened.
    @discardableResult
    private func noteSignInLostIfNeeded() -> Bool {
        let kept = YouTubeChannelRules.keeping(youtubeChannels) { YouTubeAuth.hasToken(channelID: $0) }
        guard kept.count != youtubeChannels.count else { return false }
        let lost = youtubeChannels.filter { c in !kept.contains { $0.id == c.id } }.map(YouTubeChannelRules.displayName)
        youtubeChannels = kept
        youtubeStatus = kept.isEmpty
            ? "Not connected: your Google sign-in has ended. Sign in again."
            : "Google ended the sign-in for \(lost.joined(separator: ", ")). Add the channel again."
        return true
    }

    /// Asks for an upload: it joins the Activity centre and starts when no other YouTube upload runs (one at a time).
    func uploadToYouTube(_ file: URL, details given: YouTubeUploadDetails) async {
        // The secret is only read from storage when Settings opens; a recording
        // can finish before that on a fresh launch.
        loadSecretsIfNeeded()
        guard youtubeReadyToUpload else {
            reportYouTubeFailure(file, given, YouTubeErrorRules.problem(.notSignedIn, sharedApp: !youtubeUsesOwnApp))
            return
        }
        // The channel is settled now, so a retry goes to the same one even if the default changes meanwhile.
        var settled = given
        settled.channelID = youtubeChannel(for: given.channelID)?.id ?? ""
        let details = settled
        let id = Self.youtubeJobID(file)
        guard !JobCenter.shared.isActive(id) else { return }
        var item = JobItem(id: id, kind: .youtube, title: details.title, state: .queued)
        item.sessionPath = file.deletingLastPathComponent().path
        item.ownsFailureToast = true
        var controls = JobCenter.Controls()
        controls.retry = { [weak self] in Task { await self?.uploadToYouTube(file, details: details) } }
        controls.start = { [weak self] in Task { await self?.runYouTubeUpload(file, details: details) } }
        JobCenter.shared.add(item, controls: controls)
        if isUploadingToYouTube { log("Another upload is still running \u{2014} this one waits its turn (see Activity).") }
    }

    static func youtubeJobID(_ file: URL) -> String { "youtube:\(file.path)" }

    private func runYouTubeUpload(_ file: URL, details: YouTubeUploadDetails) async {
        let jobID = Self.youtubeJobID(file)
        isUploadingToYouTube = true
        youtubeUploadProgress = 0
        if youtubeFailure?.file == file { youtubeFailure = nil }
        defer {
            isUploadingToYouTube = false
            youtubeUploadProgress = nil
        }

        let privacy = details.privacy
        let channel = youtubeChannel(for: details.channelID)
        let channelNote = channel.map { " to \(YouTubeChannelRules.displayName($0))" } ?? ""
        log("Uploading to YouTube\(channelNote) (\(privacy), made for kids: \(details.madeForKids ? "yes" : "no")): \(details.title)\u{2026} Progress is in the menu bar.")
        ToastController.show("Uploading to YouTube in the background", detail: "\(details.title) \u{2014} progress in the menu bar, a notification when it is done.", kind: .working, dismissAfter: 4)

        var lastLoggedQuarter = 0
        // R63.6: what is sent is the take's finished picture. Chat and reactions are not in the recording's own file, so when
        // any show in it `FinishedVideo` draws them into a copy (sent, then deleted); an older take is sent as it is.
        var picture = FinishedVideo.Finished(url: file, isCopy: false)
        do {
            do {
                if FinishedVideo.of(file).overlays != nil { log("Adding chat and reactions to the video before it is uploaded\u{2026}") }
                picture = try await FinishedVideo.of(file).finishedFile()
            } catch {
                log("Couldn't add chat and reactions to the upload (\(error.localizedDescription)) \u{2014} uploading the recording as recorded.")
            }
            defer { picture.discard() }
            let result = try await YouTubeUploader.upload(
                file: picture.url,
                details: details,
                token: youtubeTokenProvider(channelID: channel?.id),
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
                                         channelID: channel.flatMap { $0.id == YouTubeChannelRules.legacyID ? nil : $0.id })
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result.url.absoluteString, forType: .string)
            log("Uploaded to YouTube (\(privacy)): \(result.url.absoluteString) \u{2014} link copied, and kept with the session.")
            JobCenter.shared.finish(jobID, note: "The \(privacy) link is on your clipboard.")
        } catch {
            log("YouTube upload failed: \(error.localizedDescription) \u{2014} the recording is still in Documents/Greenroom.")
            noteSignInLostIfNeeded()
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
        let shared = channel.map { $0.app == .shared } ?? youtubeTokenIsShared
        switch error {
        case YouTubeAuth.AuthError.signInExpired:
            return YouTubeErrorRules.problem(.signInEnded, sharedApp: shared)
        case YouTubeAuth.AuthError.notConnected:
            return YouTubeErrorRules.problem(.notSignedIn, sharedApp: shared)
        case YouTubeAuth.AuthError.noChannel:
            return YouTubeErrorRules.problem(.noChannel, sharedApp: shared)
        case YouTubeUploader.UploadError.unreadable:
            return YouTubeErrorRules.problem(.unreadable, sharedApp: shared)
        case YouTubeUploader.UploadError.gaveUp, is URLError:
            return YouTubeErrorRules.problem(.connection, sharedApp: shared)
        case YouTubeUploader.UploadError.api(let status, let reason, let message):
            return YouTubeErrorRules.problem(status: status, reason: reason, message: message, sharedApp: shared,
                                            channelName: channel.map(YouTubeChannelRules.displayName))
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
        let first = problem.actions.first
        ToastController.show(problem.title,
                             detail: "\(problem.detail) \(YouTubeErrorRules.savedNote)"
                                + (first.map { " Click to \($0.title.lowercased())." } ?? ""),
                             kind: .failure,
                             action: first.map { action in { [weak self] in self?.performYouTubeAction(action, failure: failure) } })
        // A failed job is announced by the Activity centre (once, grouped by session); a failure before any job is told here.
        if notify { Notifier.post(title: problem.title, body: "\(details.title): \(problem.detail)") }
    }

    /// A problem's button.
    func performYouTubeAction(_ action: YouTubeAction, failure: YouTubeUploadFailure?) {
        switch action {
        case .signIn, .signInAnother, .addChannel:
            Task { await signInToYouTube() }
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
        guard let channel = youtubeChannel(for: upload.channelID) else { return YouTubeAuth.AuthError.notConnected.localizedDescription }
        do {
            try await YouTubeUploader.rename(
                videoID: upload.videoID, title: trimmed, description: "Recorded with Greenroom.",
                token: youtubeTokenProvider(channelID: channel.id))
            SessionMetadata.updateUploadTitle(videoID: upload.videoID, to: trimmed, in: folder)
            log("Renamed on YouTube: \u{201C}\(trimmed)\u{201D} (\(upload.url)).")
            return nil
        } catch {
            noteSignInLostIfNeeded()
            log("Couldn't rename on YouTube: \(error.localizedDescription)")
            let p = youtubeProblem(for: error, channel: channel)
            return "\(p.title). \(p.detail)"
        }
    }

    // MARK: Delete from YouTube (Sessions window)

    /// Deletes an uploaded video from the channel and forgets its link.
    /// The recording on this Mac is not touched. Returns nil on success, or
    /// the message to show.
    func deleteYouTubeVideo(_ upload: SessionMetadata.Upload, in folder: URL) async -> String? {
        guard let channel = youtubeChannel(for: upload.channelID) else { return YouTubeAuth.AuthError.notConnected.localizedDescription }
        do {
            try await YouTubeUploader.delete(videoID: upload.videoID, token: youtubeTokenProvider(channelID: channel.id))
            SessionMetadata.forgetUpload(videoID: upload.videoID, in: folder)
            log("Deleted from YouTube: \u{201C}\(upload.title)\u{201D} (\(upload.url)). The recording is still in Documents/Greenroom.")
            return nil
        } catch {
            noteSignInLostIfNeeded()
            log("Couldn't delete from YouTube: \(error.localizedDescription)")
            let p = youtubeProblem(for: error, channel: channel)
            return "\(p.title). \(p.detail)"
        }
    }

    // MARK: Channels: add, default, remove (Settings → Connections → YouTube, the upload sheet)

    /// Sign in with Google, through the chosen Google app, to add a channel. Google always shows its account
    /// chooser and, for an account with several channels, asks which one: the token is for that channel only. A
    /// channel already connected has its sign-in replaced (the old token revoked); any other is added, and the
    /// other channels' sign-ins are left alone.
    func signInToYouTube() async {
        loadSecretsIfNeeded()
        let route = youtubeSignInRoute
        guard let app = route.app else {
            if case .none(let gap) = route { youtubeStatus = "Not connected: \(gap.message)" }
            return
        }
        youtubeSigningIn = true
        defer { youtubeSigningIn = false }
        youtubeStatus = "Waiting for Google in your browser\u{2026}"
        do {
            let channel = try await YouTubeAuth.connect(client: youtubeClient(app), app: app)
            let entry = YouTubeConnectedChannel(id: channel.id, name: channel.name, avatarURL: channel.avatarURL, app: app)
            youtubeChannels = YouTubeChannelRules.adding(entry, to: youtubeChannels).list
            // The first channel becomes the default; a later one is added without taking the default away.
            if youtubeChannels.count == 1 || youtubeDefaultChannelID.isEmpty { youtubeDefaultChannelID = entry.id }
            youtubeStatus = ""
            log("YouTube signed in to \(channel.name) (\(app == .shared ? "Greenroom's Google app" : "your own Google app")).")
            await upgradeLegacyYouTubeSignIn()
        } catch {
            youtubeStatus = "Not connected: \(error.localizedDescription)"
            log("YouTube sign-in failed: \(error.localizedDescription)")
        }
    }

    /// Makes a channel the one uploads start on.
    func makeYouTubeChannelDefault(_ id: String) {
        guard youtubeChannels.contains(where: { $0.id == id }) else { return }
        youtubeDefaultChannelID = id
    }

    /// Removes one channel: revokes its token at Google and forgets it here. The others stay.
    func removeYouTubeChannel(_ id: String) async {
        guard let channel = youtubeChannels.first(where: { $0.id == id }) else { return }
        await YouTubeAuth.disconnect(channelID: id)
        youtubeChannels = YouTubeChannelRules.removing(id: id, from: youtubeChannels)
        youtubeStatus = ""
        ToastController.show("Removed \(YouTubeChannelRules.displayName(channel))",
                             detail: "Google has been told to remove Greenroom\u{2019}s access to it.")
        log("YouTube channel removed: \(YouTubeChannelRules.displayName(channel)).")
    }

    /// Reads what the list still lacks: a legacy sign-in's channel (moving its token under that channel), and the
    /// name and picture of any channel saved without them.
    func refreshYouTubeChannel() async {
        guard youtubeConnected else { return }
        await upgradeLegacyYouTubeSignIn()
        for entry in youtubeChannels where entry.id != YouTubeChannelRules.legacyID && entry.name.isEmpty {
            do {
                let token = try await youtubeTokenProvider(channelID: entry.id)()
                guard let read = try await YouTubeAuth.channel(token: token),
                      let at = youtubeChannels.firstIndex(where: { $0.id == entry.id }) else { continue }
                youtubeChannels[at].name = read.name
                youtubeChannels[at].avatarURL = read.avatarURL
            } catch {
                noteSignInLostIfNeeded()
                log("Couldn't read the YouTube channel: \(error.localizedDescription)")
            }
        }
    }

    /// The sign-in from before several channels is kept working under its own entry; once its channel can be read,
    /// its token moves under that channel's key (YouTubeChannelRules.migration). Offline or refused: it stays as it is.
    func upgradeLegacyYouTubeSignIn() async {
        guard let legacy = youtubeChannels.first(where: { $0.id == YouTubeChannelRules.legacyID }) else { return }
        do {
            let token = try await YouTubeAuth.accessToken(channelID: legacy.id, client: youtubeClient(legacy.app))
            let read = try await YouTubeAuth.channel(token: token)
            guard case .moveTo(let channel) = YouTubeChannelRules.migration(
                legacyTokenPresent: YouTubeAuth.hasLegacyToken, list: youtubeChannels, readChannel: read) else { return }
            await YouTubeAuth.moveLegacyToken(to: channel.id)
            var list = YouTubeChannelRules.removing(id: legacy.id, from: youtubeChannels)
            if !list.contains(where: { $0.id == channel.id }) {
                list.append(YouTubeConnectedChannel(id: channel.id, name: channel.name, avatarURL: channel.avatarURL, app: legacy.app))
            }
            if youtubeDefaultChannelID == legacy.id { youtubeDefaultChannelID = channel.id }
            youtubeChannels = list
            log("The earlier YouTube sign-in is now kept for \(channel.name).")
        } catch {
            if !noteSignInLostIfNeeded() { log("Couldn't read the earlier YouTube sign-in's channel yet: \(error.localizedDescription)") }
        }
    }

    /// Sign out of every channel: revokes each token at Google and forgets them here.
    func signOutOfYouTube() async {
        for channel in youtubeChannels { await YouTubeAuth.disconnect(channelID: channel.id) }
        youtubeChannels = []
        // A result, not a state: a toast, never a line left on the page.
        youtubeStatus = ""
        ToastController.show("Signed out of YouTube", detail: "Google has been told to remove Greenroom\u{2019}s access.")
        log("YouTube signed out.")
    }
}

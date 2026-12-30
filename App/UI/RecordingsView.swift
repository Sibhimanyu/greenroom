//
//  RecordingsView.swift
//  Greenroom
//
//  The Sessions window: everything under ~/Documents/Greenroom, one card per
//  session, and for the selected one its player, its clips, where it went and
//  what the analysis made of it.
//
//  This half reads the disk and runs the actions; SessionsContent.swift draws.
//  The drawing takes values and closures and nothing else, so it can be
//  rendered off screen with staged sessions - see that file's note.
//
//  Three things this view used to get wrong, all still fixed here:
//   - It scanned only the top level, so once recordings moved into a folder per
//     session it would have shown nothing new ever again.
//   - Delete existed but only in a right-click menu, with no button, no key and
//     nothing on screen to suggest it. Present but undiscoverable is the same as
//     missing for anyone who does not try right-clicking. It is now in the
//     inspector's menu, on every card's menu, and on the Delete key.
//   - A recording was an opaque blob. The marks made during the class had
//     nowhere to appear, so the one thing a teacher wanted to find again was the
//     one thing they had to scrub for.
//
//  And one it got wrong by design: the analysis was a tab, only reached by
//  opening a session and then finding the tab, and Screenroom's presentations
//  were a different kind of thing from a class. Any session with a recording
//  can now be analysed from the inspector, in place, and "Analysed" is a
//  status the grid can filter on.
//
import SwiftUI
import Combine
import AVKit

struct RecordingsView: View {

    /// One recording file, plus whatever was marked during it.
    struct Recording: Identifiable, Hashable {
        let url: URL
        let date: Date
        let sizeBytes: Int64
        var clips: [SessionClip]
        /// Where this file went, if it was uploaded (from the folder's session.json).
        var upload: SessionMetadata.Upload?
        var id: URL { url }

        /// Without the seconds - two recordings inside one minute are told
        /// apart by their size.
        var title: String {
            date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
                .hour().minute())
        }
        var sizeLabel: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
        static func == (a: Recording, b: Recording) -> Bool { a.url == b.url }
        func hash(into hasher: inout Hasher) { hasher.combine(url) }
    }

    /// A session. One folder, usually one recording, sometimes more when the
    /// tape was stopped and restarted. Legacy loose files are gathered into a
    /// single unfoldered session so nothing recorded before folders existed
    /// disappears.
    struct Session: Identifiable, Hashable {
        let folder: URL?
        /// The folder's own name - the date and class it was created for.
        let title: String
        /// The name the teacher gave it, if any (session.json).
        var customTitle: String?
        let date: Date
        var recordings: [Recording]
        var displayTitle: String { customTitle ?? title }
        var uploadCount: Int { recordings.filter { $0.upload != nil }.count }
        /// Finished clip files in the session folder.
        ///
        /// These are not always cut from a recording in this folder. A clip
        /// taken from the rolling buffer while nothing was recording has no
        /// master at all, so a session can legitimately hold clips and no
        /// recording - and dropping those was why a clip taken without pressing
        /// Record appeared nowhere despite being on disk.
        var clipFiles: [Recording]
        /// Cues cards the teacher opened or sent during this class
        /// (session.json). Never the ones merely shown.
        var links: [SessionMetadata.Link] = []
        /// What the folder says it is (session.json), when it says anything.
        var kind: String?
        /// The analysis has run here: analysis.json or an exported report.
        var isAnalysed = false
        /// The names given to this session's takes and clips, by file name (session.json).
        var names: [String: String] = [:]
        /// A session saved from the editor: the session and take it came from (session.json, editor-redesign R88).
        var editedFrom: EditSource?
        var id: String { folder?.path ?? "__loose__" }

        /// The Home tab's mode the take was made in (session.json), when it says.
        var mode: String?

        /// Which part of the app made this, and so which Sessions filter it is
        /// under (SessionKind.of has the rule and the reasons).
        var sessionKind: SessionKind {
            SessionKind.of(kind: kind, mode: mode, hasLegacyPresentationFile: recordings.contains {
                $0.url.lastPathComponent == ScreenroomLibrary.presentationFileName
            })
        }

        /// The take that plays when the session is opened, and the one the
        /// analysis describes: Screenroom's own file, else the biggest -
        /// the same rule as ScreenroomLibrary.recording(in:), so the picture
        /// and the analysis agree on which take they mean. A clip when there
        /// is no recording at all.
        var primaryTake: Recording? {
            recordings.first { $0.url.lastPathComponent == ScreenroomLibrary.presentationFileName }
                ?? recordings.filter { $0.url.lastPathComponent != ScreenroomVideoExport.annotatedFileName }
                    .max { $0.sizeBytes < $1.sizeBytes }
                ?? recordings.first
                ?? clipFiles.first
        }

        var takes: [Recording] { recordings + clipFiles }
        var clipCount: Int { recordings.reduce(0) { $0 + $1.clips.count } + clipFiles.count }
        static func == (a: Session, b: Session) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    static let playableExtensions = ["mov", "mp4", "mkv", "m4v"]

    @State private var sessions: [Session] = []
    @State private var freeBytes: Int64?
    @State private var usedBytes: Int64 = 0
    /// "About 14 hours of recording left on Macintosh HD" (studio-recording R125), refreshed with every scan.
    @State private var storageEstimate: StorageEstimateRules.Line?
    /// The card selected in the grid.
    @State private var selectedID: String?
    /// The take playing in the inspector - one of the selected session's.
    @State private var selection: Recording?
    /// The playing take's kept chat and separate voices (recording-voices-and-chat R9); empty for most takes.
    @State private var takeChat: [ChatLogEntry] = []
    @State private var takeVoices: [VoiceEntry] = []
    /// The take's reactions and what was taken out of the video (studio-recording R63.3, R63.4).
    @State private var takeReactions: [ReactionLogEntry] = []
    @State private var timelineEdits = TimelineEdits()
    /// R63.6: the take's layout and overlay timeline; nil for a take from before (its chat and reactions are in the picture).
    @State private var takeLayout: ProgramLayoutTimeline?
    /// The take `takeLayout` came from: where its chat pictures are.
    @State private var takeFile: URL?
    /// One read of the selected take's files (`TakeFolder`): what its layers can do and the calm line.
    @State private var takeContents: TakeContents?
    /// R64.7: bytes the selected take's editing files (its layers) use, and whether "Remove the editing files?" is asked.
    @State private var editingFilesBytes: Int64 = 0
    @State private var confirmingRemoveEditingFiles = false
    /// R64.3: the player is composing the take from its layers (an edit exists), so the chat and reactions are drawn by it, not over it.
    @State private var watchComposed = false
    /// Why the chosen version cannot be shown (EX5); the player then has the recording as it is.
    @State private var watchProblem: String?
    /// Versions of the take on the Watch page (R142): the list follows the folder, the choice is Watch's own.
    @StateObject private var versionList = VersionList()
    @State private var versionChoice = VersionRules.Choice.latest
    /// What the player's item was built for: a version's id, "original", or "legacy" (a take with no versions and a draft arrangement).
    @State private var playingVersion: String?
    @State private var exportRequest: VersionExportRequest?
    @State private var timelineFilter = SessionTimelineMemory.filter
    @State private var search = ""
    /// What the sidebar shows. Persisted, because a teacher who marks
    /// presentations all term should not pick Reviews every morning.
    @AppStorage("sessionsShow") private var show: SessionsShow = .everything
    @AppStorage("sessionsSort") private var sort: SessionsSort = .newest
    @State private var status: SessionsStatus?
    @State private var tab = Tab.timeline.rawValue
    /// The folder whose analysis this window started, so the report opens
    /// when it finishes - and only then, not for a run begun elsewhere.
    @State private var analysingFolder: URL?

    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    /// Set while the recording is playing with its fillers cut out: the
    /// observer that jumps over them, so it can be taken away again.
    @State private var skipObserver: Any?
    @ObservedObject private var review = ScreenroomReviewController.shared
    @ObservedObject private var thumbnails = SessionThumbnails.shared
    @State private var playhead: Double = 0
    /// The note just deleted from the Notes list, for its "Undo".
    @State private var deletedNote: ScreenroomNote?
    @State private var timeObserver: Any?
    /// The movie's shape, from the player item's presentation size; 16:9
    /// until it is known.
    @State private var stageAspect: CGFloat = 16.0 / 9.0
    @State private var isPlaying = false
    @State private var rate: Float = 1
    @State private var volume: Float = PlayerVolumeStore.saved()
    @State private var muted = false
    @State private var playerWatchers: [AnyCancellable] = []
    @State private var trashError: String?
    @State private var exporting: (done: Int, total: Int)?
    @State private var confirmingDelete: Recording?
    /// The cards picked in the grid, for Move to Trash on several at once.
    @State private var marked = SessionSelection()
    /// Sessions waiting on the one question, and how many were left out
    /// because they are live.
    @State private var confirmingTrash: (ids: [String], skipped: Int)?
    @State private var renaming: Session?
    /// Share with a Greenroom user through WorkDrive (docs/specs/workdrive-sharing.md).
    @State private var shareRequest: ShareRequest?
    /// Share onward: a session someone else owns, with Can edit (W150).
    @State private var onwardShare: OnwardTarget?
    /// The page of a session that is not on this Mac (in the cloud only, or shared with this account).
    @State private var remoteOpen: String?
    @State private var confirmingRemoveFromMac: Session?
    @State private var confirmingDeleteEverywhere: Session?
    @State private var confirmingDeleteRemote: AccountRules.Row?
    @AppStorage("sessionsRecentlyDeleted") private var deletedOpen = false
    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var library = LibraryClient.shared
    @ObservedObject private var cloudAccount = AccountStore.shared
    /// A downloaded share to open as soon as the next scan has it.
    @State private var pendingOpenPath: String?
    /// The pending open is "Open in editor" (a shared session), not the Watch page.
    @State private var pendingOpenEditor = false
    @State private var renameDraft = ""
    @State private var renamingVideo: (upload: SessionMetadata.Upload, folder: URL)?
    @State private var videoTitleDraft = ""
    @State private var legacyVideoStudioURL: URL?
    @State private var renameError: String?
    @State private var deletingVideo: (upload: SessionMetadata.Upload, folder: URL)?
    @State private var deleteVideoError: String?

    /// Used for the YouTube upload button and state.
    @EnvironmentObject private var coordinator: CoordinatorController
    @EnvironmentObject private var editor: EditorViewModel
    /// The window's sidebar column reads its badges and storage line from here.
    @EnvironmentObject private var sidebar: SessionsSidebarModel
    @Environment(\.openSettings) private var openSettings

    /// The work in the rail's last card. Everything that happened in the take is one list: the Timeline (R63).
    enum Tab: String, CaseIterable {
        case timeline = "Timeline"
        /// The written feedback and the crew's timed feedback in one section (owner, 2026-12-19).
        case feedback = "Feedback"
        case transcript = "Transcript"
        /// Every video of the session in one list, each take's clips under it
        /// (docs/specs/editor-redesign.md R7). A click plays it.
        case takesAndClips = "Takes and clips"
        /// This take's separate voice files.
        case voices = "Voices"
        /// What Cues offered in the class and the teacher opened or sent.
        case links = "Links"

        var isAvailable: Bool {
            switch self {
            case .timeline, .feedback: return true
            // Analyse writes analysis-transcript.txt, so this tab can be filled
            // even when Cues is held back.
            case .transcript, .takesAndClips, .voices: return true
            case .links: return CuesAvailability.isReleased
            }
        }
    }

    private var allRecordings: [Recording] {
        sessions.flatMap(\.takes)
    }

    private var selectedSession: Session? {
        sessions.first { $0.id == selectedID }
    }

    /// Two levels in the main window: the grid, and a session's page over it.
    /// The grid stays in the tree under the page, hidden, so Back lands on
    /// the same filter, search, sort and scroll position; the report is a
    /// third layer over the page for the same reason. Which layer is up lives
    /// on the coordinator (mainPage), the one place the window's page is kept.
    private var detailSession: Session? {
        switch coordinator.mainPage {
        case .detail(let id), .report(let id), .editor(let id): return sessions.first { $0.id == id }
        default: return nil
        }
    }

    private var layers: some View {
        ZStack {
            // Unmounted (not hidden) under a session's page: a hidden grid kept
            // its search field in the window toolbar. Filters live here, so
            // Back finds them; the grid scrolls back to the last opened card.
            if detailSession == nil {
                if let id = remoteOpen, let row = library.rows.first(where: { RemoteSession.cloudPrefix + $0.id == id || RemoteSession.sharedPrefix + $0.id == id }) {
                    CloudSessionPage(row: row, back: { remoteOpen = nil })
                } else if deletedOpen && LibrarySyncRules.showsRecentlyDeleted(signedIn: cloudAccount.isSignedIn, count: library.trashed.count) {
                    RecentlyDeletedView()
                } else { grid }
            }
            if let session = detailSession {
                detailPage(session)
                    .opacity(isReport ? 0 : 1)
                    .allowsHitTesting(!isReport)
                    .accessibilityHidden(isReport)
            }
            if isReport {
                ScreenroomReportView(onBack: { coordinator.goBack() })
            }
        }
        // Grid, session, report: a short crossfade, not a hard swap. These
        // layers share the window's size, so nothing resizes.
        // Scrolled content stops at the toolbar's bottom edge (PageChrome).
        .pageScrollClip()
        .animation(.easeInOut(duration: 0.15), value: coordinator.mainPage)
        .onAppear(perform: reload)
        .onChange(of: sidebarSnapshot, initial: true) { _, snapshot in sidebar.snapshot = snapshot }
        .onChange(of: selectedID) { didSelect() }
        .onChange(of: thumbnails.durations.count) { refreshStorageEstimate() }
        .onChange(of: coordinator.meetingMode) { refreshStorageEstimate() }
        .onChange(of: coordinator.saveEachVoice) { refreshStorageEstimate() }
        .onChange(of: coordinator.camera2UID) { refreshStorageEstimate() }
        .onChange(of: selection) { _, newSelection in
            loadTakeExtras(newSelection)
            load(newSelection)
            review.selectedRecording = newSelection?.url
        }
        .onChange(of: coordinator.mainPage, initial: true) { old, page in
            // A page reached without clicking a card (the tour, a link) must
            // still own the player: point the selection at its session.
            switch page {
            case .detail(let id), .report(let id), .editor(let id):
                if selectedID != id {
                    selectedID = id
                } else if player == nil, selection != nil {
                    DispatchQueue.main.async { if player == nil { load(selection) } }
                }
            default: break
            }
            // Leaving Edit by any road ends the editing session; Watch
            // picks up where the editor's playhead was.
            if case .editor = old, !isEditor {
                let at = editor.playhead
                let wasEdited = editor.hasVideo
                // The draft could not be written: stay in the editor, with its message (R156).
                editor.closeIfTakeGone()
                guard editor.closeVideo() else {
                    coordinator.mainPage = old
                    return
                }
                editor.savedExportURL = nil
                // A version restored while editing may have changed the hidden comments (R159).
                if let selection { timelineEdits = TakeFolder.removals(of: selection.url) }
                if wasEdited, case .detail = page, duration > 0 { scrub(to: min(at, max(duration - 0.2, 0))) }
                // A version saved while editing is what Watch shows now.
                applyWatchVersion()
            }
            switch page {
            // Back on the grid: nothing is playing there.
            case .sessions: teardownPlayer()
            // Nobody listens to a recording under a report.
            case .report, .editor: player?.pause()
            default: break
            }
        }
        // A session finished while this page was open only appeared after
        // closing and reopening it. Coming back to the app is when a teacher
        // expects to see it.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
        // An upload finishing while the page is open should show up here.
        .onChange(of: coordinator.isUploadingToYouTube) { reload() }
        // A saved edit is its own new session folder.
        .onChange(of: editor.savedExportURL) { _, url in if url != nil { reload() } }
        // Cancel, Discard, or Done after a save closes the editor's video;
        // the page then goes back to the session. (Idle also holds before the
        // load finishes, but then nothing changes, so nothing fires.)
        .onChange(of: editorIdle) { _, idle in
            if idle, isEditor { coordinator.goBack() }
        }
        // An analysis finishing: the card gets its sparkles, and when this
        // page started the run, the report opens - that is what was asked for.
        .onChange(of: review.analysisRuns) {
            reload()
            if let folder = analysingFolder, review.selected?.folder == folder,
               coordinator.mainPage == .detail(folder.path) {
                coordinator.mainPage = .report(folder.path)
            }
            analysingFolder = nil
        }
        .onDisappear(perform: teardownPlayer)
    }

    private var sidebarSnapshot: SessionsSidebarModel.Snapshot {
        .init(cards: cards, storage: storageSummary, estimate: storageEstimate,
              warningIsCritical: spaceLevel == .ok ? nil : spaceLevel == .critical)
    }

    private var isEditor: Bool {
        if case .editor = coordinator.mainPage { return true }
        return false
    }

    /// No video loaded and no saved-export popup up.
    private var editorIdle: Bool { !editor.hasVideo && editor.savedExportURL == nil }

    private var isReport: Bool {
        if case .report = coordinator.mainPage { return true }
        return false
    }

    /// A card was clicked: a session's page replaces the grid. The player is
    /// loaded here, because picking the card that is already selected changes
    /// neither selectedID nor selection, which is what load hangs off.
    private func open(_ id: String) {
        if RemoteSession.isRemote(id) { remoteOpen = id; return }
        remoteOpen = nil
        let unchanged = selectedID == id
        selectedID = id
        coordinator.mainPage = .detail(id)
        if unchanged {
            DispatchQueue.main.async { if player == nil { load(selection) } }
        }
    }

    private var grid: some View {
        SessionsLayout(
            cards: cards,
            search: $search,
            show: $show,
            status: $status,
            sort: $sort,
            selection: $selectedID,
            thumbnail: { card in
                sessions.first { $0.id == card.id }?.primaryTake.flatMap { thumbnails.image(for: $0.url) }
            },
            spaceWarning: spaceWarning,
            onDeleteKey: { if let selection { confirmingDelete = selection } },
            marked: $marked,
            onTrashMany: { requestTrash($0.filter { !RemoteSession.isRemote($0) }) },
            onRevealMany: { ids in
                let urls = ids.compactMap { id in
                    sessions.first { $0.id == id }.flatMap { $0.folder ?? $0.primaryTake?.url }
                }
                if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            },
            cardMenu: { card in cardMenu(card) },
            onOpen: open,
            onShare: { id in if let s = sessions.first(where: { $0.id == id }) { requestShare(s) } },
            onOpenAt: { id, _ in
                open(id)
                // Already loaded (same session reopened): nothing will call
                // load, so take the seek here.
                DispatchQueue.main.async {
                    if player != nil, duration > 0,
                       let at = SessionsPendingSeek.shared.take(for: id) {
                        scrub(to: min(at, max(duration - 0.2, 0)))
                    }
                }
            },
            onBack: { coordinator.goBack() },
            upcoming: CoordinatorController.shared.map { AnyView(UpcomingSessionsGroup(coordinator: $0)) },   // crew invites: planned sessions first
            cloudSignedIn: cloudAccount.isSignedIn, cloudConnected: share.isConnected,
            onSignIn: { cloudAccount.signIn() }, onConnect: { share.connectWorkDrive() })
    }

    /// A session as one watch page: the picture at its own shape, one
    /// timeline under it, and a rail of cards beside it
    /// (SessionDetailContent.swift). Back is the toolbar's, ContentView's.
    @ViewBuilder private func detailPage(_ session: Session) -> some View {
        SessionDetailPage(
            model: inspectorModel(session),
            actions: inspectorActions(session),
            isActive: !isReport,
            isEditing: isEditor,
            onMode: { edit in
                if edit {
                    if !isEditor { inspectorActions(session).edit() }
                } else if isEditor {
                    // Through the editor's own Back: asks before dropping edits.
                    editor.backRequests += 1
                }
            },
            onLeaveEdit: { coordinator.goBack() },
            aspect: stageAspect,
            hasVideo: selection != nil && player != nil,
            onTogglePlay: togglePlay,
            onPlayerKey: playerKey,
            tabs: tabs(for: session),
            tab: Binding(get: { currentTab(for: session).rawValue }, set: { tab = $0 }),
            stage: { stage(for: session) },
            timeline: { timeline(for: session) },
            work: { work(for: session) },
            editTranscript: { editTranscriptView(for: session) })
        // A different session is a different page: nothing typed in one
        // session's notes field should survive into the next.
        .id(session.id)
    }

    /// The cloud's hooks wrap the page (a second `body` link) so each chain stays small enough to type-check.
    var body: some View {
        pageBody
            .modifier(CloudHooks(opening: $remoteOpen, onLibraryLink: openLibrarySession,
                                 removeFromMac: $confirmingRemoveFromMac, deleteEverywhere: $confirmingDeleteEverywhere,
                                 deleteRemote: $confirmingDeleteRemote, rows: library.rows))
    }

    private var pageBody: some View {
        layers
        .modifier(ShareHooks(request: $shareRequest, onSharedChanged: { path, editor in
            if let path { pendingOpenPath = path; pendingOpenEditor = editor }
            reload()
        }))
        .sheet(item: $onwardShare) { target in
            OnwardShareView(target: target, done: { onwardShare = nil })
        }
        .sheet(isPresented: $review.showingSetup) {
            AnalysisSetupPanel(done: { review.showingSetup = false })
        }
        .sheet(item: $exportRequest) { request in
            VersionExportSheet(entry: request.entry, take: request.take, done: { exportRequest = nil })
                .environmentObject(editor)
        }
        .onChange(of: versionChoice) { applyWatchVersion() }
        .onChange(of: versionList.entries) { applyWatchVersion() }
        // The editor's history asked Watch to show one of its versions.
        .onChange(of: editor.watchVersionRequest) { _, id in
            guard let id else { return }
            versionChoice = .version(id)
            editor.watchVersionRequest = nil
        }
        .alert("Rename this session",
               isPresented: Binding(get: { renaming != nil },
                                    set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameDraft)
            Button("Rename") {
                if let session = renaming, let folder = session.folder {
                    LibrarySync.shared.rename(folder: folder, to: renameDraft)
                }
                renaming = nil
                reload()
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Shown in this window. The folder in Documents/Greenroom keeps its date name; clear the field to go back to it. Videos already on YouTube keep their titles \u{2014} rename those under the upload.")
        }
        .alert("Rename on YouTube",
               isPresented: Binding(get: { renamingVideo != nil },
                                    set: { if !$0 { renamingVideo = nil } })) {
            TextField("Title", text: $videoTitleDraft)
            Button("Rename") {
                guard let target = renamingVideo else { return }
                renamingVideo = nil
                Task {
                    if let failure = await coordinator.renameYouTubeVideo(target.upload, in: target.folder, to: videoTitleDraft) {
                        legacyVideoStudioURL = failure == YouTubeLegacyVideoRules.message ? YouTubeLegacyVideoRules.studioURL(videoID: target.upload.videoID) : nil
                        renameError = failure
                    } else {
                        ToastController.show("Renamed on YouTube", detail: videoTitleDraft)
                    }
                    reload()
                }
            }
            Button("Cancel", role: .cancel) { renamingVideo = nil }
        } message: {
            Text("Changes the title on the channel. The file on this Mac is untouched.")
        }
        .alert("Couldn't rename on YouTube",
               isPresented: Binding(get: { renameError != nil },
                                    set: { if !$0 { renameError = nil } })) {
            if let url = legacyVideoStudioURL { Button("Open YouTube Studio") { NSWorkspace.shared.open(url) } }
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameError ?? "")
        }
        // Its own question, not a side effect of Move to Trash: YouTube has
        // no bin, so this is the one delete in the window that is final.
        .confirmationDialog("Delete this video from YouTube?",
                            isPresented: Binding(get: { deletingVideo != nil },
                                                 set: { if !$0 { deletingVideo = nil } }),
                            titleVisibility: .visible) {
            Button("Delete from YouTube", role: .destructive) {
                guard let target = deletingVideo else { return }
                deletingVideo = nil
                Task {
                    if let failure = await coordinator.deleteYouTubeVideo(target.upload, in: target.folder) {
                        legacyVideoStudioURL = failure == YouTubeLegacyVideoRules.message ? YouTubeLegacyVideoRules.studioURL(videoID: target.upload.videoID) : nil
                        deleteVideoError = failure
                    } else {
                        ToastController.show("Deleted from YouTube", detail: "The recording is still on this Mac.")
                    }
                    reload()
                }
            }
            Button("Cancel", role: .cancel) { deletingVideo = nil }
        } message: {
            Text(deletingVideo.map {
                "\u{201C}\($0.upload.title)\u{201D} is removed from the channel for good, and its link stops working. YouTube can\u{2019}t restore it. The recording on this Mac stays, and can be uploaded again."
            } ?? "")
        }
        .alert("Couldn't delete from YouTube",
               isPresented: Binding(get: { deleteVideoError != nil },
                                    set: { if !$0 { deleteVideoError = nil } })) {
            if let url = legacyVideoStudioURL { Button("Open YouTube Studio") { NSWorkspace.shared.open(url) } }
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteVideoError ?? "")
        }
        .alert("Couldn't move that to the Trash",
               isPresented: Binding(get: { trashError != nil },
                                    set: { if !$0 { trashError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(trashError ?? "")
        }
        .confirmationDialog(confirmingTrash.map { "Move \(SessionTrashPlan.noun($0.ids.count)) to the Trash?" } ?? "",
                            isPresented: Binding(get: { confirmingTrash != nil },
                                                 set: { if !$0 { confirmingTrash = nil } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                if let target = confirmingTrash { trashSessions(target.ids) }
                confirmingTrash = nil
            }
            Button("Cancel", role: .cancel) { confirmingTrash = nil }
        } message: {
            Text(confirmingTrash.map { SessionTrashPlan.message(trash: $0.ids.count, skipped: $0.skipped) } ?? "")
        }
        .confirmationDialog(EditingFilesRules.confirmTitle, isPresented: $confirmingRemoveEditingFiles,
                            titleVisibility: .visible) {
            Button(EditingFilesRules.removeButton, role: .destructive) { removeEditingFiles() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removeEditingFilesMessage)
        }
        .confirmationDialog("Move this recording to the Trash?",
                            isPresented: Binding(get: { confirmingDelete != nil },
                                                 set: { if !$0 { confirmingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                if let target = confirmingDelete { trash(target) }
                confirmingDelete = nil
            }
            Button("Cancel", role: .cancel) { confirmingDelete = nil }
        } message: {
            Text(confirmingDelete.map {
                ($0.clips.isEmpty
                    ? "\($0.title) goes to the Trash. You can put it back from there."
                    : "\($0.title) and its \($0.clips.count) marked clip\($0.clips.count == 1 ? "" : "s") go to the Trash. You can put them back from there.")
                + ($0.upload == nil ? "" : " Its video on YouTube stays up. To take that down too, press Delete under its YouTube link first.")
            } ?? "")
        }
    }

    // MARK: Cards

    private var cards: [SessionCardModel] {
        let rows = library.gridRows   // the account's rows, from the cache when offline or signed out
        var matched = Set<String>()
        var out: [SessionCardModel] = sessions.map { session in
            var card = SessionCardModel(id: session.id,
                             title: session.displayTitle,
                             kind: session.sessionKind,
                             date: session.date,
                             duration: session.primaryTake.flatMap { take in
                                 thumbnails.duration(for: take.url).flatMap { $0 > 0 ? $0 : nil }
                             },
                             isUploaded: session.uploadCount > 0,
                             isAnalysed: session.isAnalysed)
            if let folder = session.folder {
                card.deletedFromCloud = SessionMetadata.load(in: folder).deletedFromCloud == true
                card.cloud = share.cloudStatus(forFolder: session.id, rows: rows)
                if let row = share.libraryRow(forFolder: session.id, rows: rows) { matched.insert(row.id) }
                // A Stage session recorded on this Mac: its live-room row is this card, not a second "No recording" one.
                if !card.deletedFromCloud, let local = accountCandidate(session), let row = AccountRules.rowCovering(local, rows: rows) { matched.insert(row.id) }
            }
            return card
        }
        let remote = CloudMerge.remote(rows: rows.map(AccountRules.info), matched: matched, hidden: share.hiddenSessionIDs, uploading: [:])
        for r in remote {
            var card = SessionCardModel(id: r.id, title: r.title, kind: .recording, date: r.date, duration: r.lengthSeconds,
                                        isUploaded: false, isAnalysed: false)
            card.cloud = r.status
            card.isRemote = true
            card.remoteOwner = r.status.sharedWithMe ? r.ownerName : ""
            card.remoteMode = SessionKind.of(libraryMode: r.mode)
            out.append(card)
        }
        return out
    }

    @ViewBuilder private func cardMenu(_ card: SessionCardModel) -> some View {
        if card.isRemote {
            remoteMenu(card)
        } else if let session = sessions.first(where: { $0.id == card.id }) {
            if session.folder != nil {
                Button("Rename\u{2026}") {
                    renameDraft = session.customTitle ?? ""
                    renaming = session
                }
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(
                    [session.folder ?? session.primaryTake?.url ?? SessionFolders.recordingsDirectory])
            }
            if session.folder != nil {
                cloudMenu(card, session)
                if CloudRules.menuActions(for: card.cloud, context: share.cloudContext, hasRecording: session.primaryTake != nil).contains(where: { $0.action == .share }) { Button("Share\u{2026}") { requestShare(session) } }
            }
            if let take = session.primaryTake, let upload = take.upload, let url = URL(string: upload.url) {
                Divider()
                Button("Open on YouTube") { NSWorkspace.shared.open(url) }
                Button("Copy YouTube link") { copy(upload.url) }
                if coordinator.youtubeConnected {
                    Button("Delete from YouTube\u{2026}", role: .destructive) {
                        deletingVideo = (upload, take.url.deletingLastPathComponent())
                    }
                }
            }
            if let take = session.primaryTake {
                Divider()
                Button("Move to Trash\u{2026}", role: .destructive) { confirmingDelete = take }
            }
        }
    }

    /// This session as "Show on the web" knows it (session-ledger.md L10); nil for loose legacy files.
    private func accountCandidate(_ session: Session) -> AccountRules.LocalSession? {
        guard let folder = session.folder else { return nil }
        let title = SessionsIndex.shared.title(for: session.id, fallback: session.displayTitle)
        return AccountRules.LocalSession(id: CarrierRules.packageKey(folderName: folder.lastPathComponent), title: title, started: session.date, ended: session.recordings.map(\.date).max(),
                                         mode: SessionLibraryRules.Mode.of(mode: session.mode, kind: session.kind))
    }

    /// Lists a session with no recording in the account. One deleted from the cloud comes back from Recently deleted, with its feedback
    /// and questions; else it gets a new row.
    private func showOnWeb(_ session: Session, _ local: AccountRules.LocalSession) {
        guard let folder = session.folder else { return }
        if let id = SessionMetadata.load(in: folder).deletedCloudLink?.id, library.trashed.contains(where: { $0.id == id }) {
            LibrarySync.shared.restore(id: id)
            return
        }
        Task {
            if let id = await library.addLocal(local) { LibrarySync.shared.relink(folder, id: id) }
            else { ToastController.show("Couldn\u{2019}t show it on the web", detail: "Check your connection and try again.") }
            reload()
        }
    }

    /// Save to cloud, Update, Remove from this Mac and Delete everywhere in a session's menu, each off with its reason as the help.
    @ViewBuilder private func cloudMenu(_ card: SessionCardModel, _ session: Session) -> some View {
        let recorded = session.primaryTake != nil
        if let local = accountCandidate(session),
           CloudRules.offersShowOnWeb(signedIn: cloudAccount.isSignedIn, listLoaded: library.loaded, hasRecording: recorded,
                                      inAccount: AccountRules.sessionsToAdd([local], rows: library.rows).isEmpty) {
            Button(CloudRules.showOnWebTitle) { showOnWeb(session, local) }
        }
        let list = CloudRules.menuActions(for: card.cloud, context: share.cloudContext, hasRecording: recorded)
        ForEach(list.filter { $0.action != .share }) { a in
            Button(a.action.rawValue, role: a.action.isDestructive ? .destructive : nil) {
                switch a.action {
                case .saveToCloud, .updateCloud: saveToCloud(session)
                case .removeFromMac: confirmingRemoveFromMac = session
                case .deleteEverywhere: confirmingDeleteEverywhere = session
                default: break
                }
            }
            .unavailable(because: a.reason)
        }
    }

    @ViewBuilder private func remoteMenu(_ card: SessionCardModel) -> some View {
        let rowID = card.id.replacingOccurrences(of: RemoteSession.cloudPrefix, with: "").replacingOccurrences(of: RemoteSession.sharedPrefix, with: "")
        if let row = library.rows.first(where: { $0.id == rowID }) {
            Button("Open") { open(card.id) }
            if CloudRules.shareRoute(card.cloud) == .onward {
                Button("Share\u{2026}") { onwardShare = OnwardTarget(id: row.id, title: row.title) }
            }
            let list = CloudRules.actions(for: card.cloud, context: share.cloudContext)
            ForEach(list) { a in
                if a.action == .download {
                    Button("Download") { downloadRemote(row) }.unavailable(because: a.reason)
                } else if a.action == .deleteEverywhere {
                    Divider()
                    Button("Delete from cloud\u{2026}", role: .destructive) { confirmingDeleteRemote = row }.unavailable(because: a.reason)
                }
            }
            if !row.mine, let shared = share.row(for: row.id) {
                Divider()
                Button("Remove from this list") { share.removeFromShared(shared) }
            }
        }
    }

    private func downloadRemote(_ row: AccountRules.Row) {
        if row.mine, let cloud = row.cloud {
            share.downloadOwn(sessionID: row.id, title: row.title, cloud: cloud)
        } else if let shared = share.row(for: row.id) {
            share.download(shared)
        } else {
            Task {
                await share.refreshShared(libraryRows: library.sharedRows, force: true)
                if let shared = share.row(for: row.id) { share.download(shared) }
            }
        }
    }

    /// `greenroom://session?id=`: the local folder that is the cloud copy opens as itself, else the library session's own page.
    private func openLibrarySession(_ id: String) {
        let rows = library.rows
        if let session = sessions.first(where: { $0.folder != nil && share.libraryRow(forFolder: $0.id, rows: rows)?.id == id }) {
            open(session.id)
        } else if let row = rows.first(where: { $0.id == id }) {
            open((row.mine ? RemoteSession.cloudPrefix : RemoteSession.sharedPrefix) + id)
        }
    }

    /// One click: it uploads at once. Only a missing sign-in or WorkDrive opens the small setup modal.
    private func saveToCloud(_ session: Session) {
        guard let folder = session.folder else { return }
        let request = makeShareRequest(session, folder: folder, intent: .saveToCloud)
        switch ShareModalRules.cloudStart(share.readiness) {
        case .upload, .wait: share.saveToCloud(request)
        case .askToSignIn, .askToConnect, .notSetUp: shareRequest = request
        }
    }

    private func makeShareRequest(_ session: Session, folder: URL, intent: ShareRequest.Intent) -> ShareRequest {
        ShareRequest(
            folder: folder, title: SessionsIndex.shared.title(for: session.id, fallback: session.displayTitle),
            lengthSeconds: session.primaryTake.flatMap { thumbnails.durations[$0.url] }.flatMap { $0 > 0 ? $0 : nil },
            image: session.primaryTake.flatMap { thumbnails.image(for: $0.url) },
            kindSymbol: session.sessionKind.symbol, intent: intent)
    }

    // MARK: Inspector model

    private func inspectorModel(_ session: Session) -> SessionInspectorModel {
        let take = selection
        var model = SessionInspectorModel(
            title: SessionsIndex.shared.title(for: session.id, fallback: session.displayTitle),
            kind: session.sessionKind,
            date: session.date,
            duration: take.flatMap { thumbnails.durations[$0.url] }.flatMap { $0 > 0 ? $0 : nil },
            clipCount: session.clipCount,
            youtube: youtubeState(take),
            analyse: analyseState(session),
            youtubeConnected: coordinator.youtubeConnected)
        if let upload = take?.upload {
            model.upload = .init(title: upload.title, url: upload.url,
                                 privacy: upload.privacy, uploadedAt: upload.uploadedAt)
        }
        if let take, let failure = coordinator.youtubeFailure, failure.file == take.url, take.upload == nil,
           !coordinator.isUploadingToYouTube {
            model.youtubeProblem = failure.problem
        }
        if let folder = session.folder, review.selected?.folder == folder, let analysis = review.analysis {
            model.summary = analysis.headline ?? analysis.summary
            if review.selectionMismatch {
                model.summaryCaveat = "About \(review.analysisTarget?.lastPathComponent ?? "the longest take"), not the take playing."
            }
        }
        model.takeName = take.flatMap { session.names[$0.url.lastPathComponent] }
        model.canRename = session.folder != nil
        model.canTrash = take != nil
        model.canEdit = take != nil
        model.folderPath = session.folder?.path
        model.takeURL = take?.url
        if case .version(let id) = versionChoice { model.watchingVersion = id }
        return model
    }

    /// The session's videos as plain values for the one list: takes (and the clips
    /// cut from their marks) with the names people gave them.
    private func takeClipItems(_ session: Session) -> [TakeClipItem] {
        let takes = session.recordings.sorted { $0.date < $1.date }
        let owners = takes.map { take in
            (take: take.url.lastPathComponent,
             clipFiles: take.clips.map { SessionClipExporter.clipFileName(for: $0) })
        }
        let takeItems = takes.map { take in
            TakeClipItem(id: take.url, kind: .take, date: take.date,
                         length: thumbnails.durations[take.url].flatMap { $0 > 0 ? $0 : nil },
                         stamp: take.date.formatted(date: .omitted, time: .shortened),
                         customName: session.names[take.url.lastPathComponent],
                         clipOf: nil, editedFrom: nil)
        }
        let clipItems = session.clipFiles.map { clip in
            TakeClipItem(id: clip.url, kind: .clip, date: clip.date,
                         length: thumbnails.durations[clip.url].flatMap { $0 > 0 ? $0 : nil },
                         stamp: TakesAndClips.clipStamp(fromFileName: clip.url.lastPathComponent),
                         customName: session.names[clip.url.lastPathComponent],
                         clipOf: TakesAndClips.owner(ofClipFile: clip.url.lastPathComponent, takes: owners),
                         editedFrom: nil)
        }
        return takeItems + clipItems + editedItems(of: session)
    }

    /// Edits saved from this session's takes: each is its own session folder that names its source take
    /// (`editedFrom`), listed right after that take (editor-redesign R88).
    private func editedItems(of session: Session) -> [TakeClipItem] {
        guard let folder = session.folder else { return [] }
        let candidates = sessions.compactMap { other -> EditedVersions.Candidate? in
            guard let source = other.editedFrom, let take = other.primaryTake else { return nil }
            return EditedVersions.Candidate(url: take.url, date: take.date,
                                            length: thumbnails.durations[take.url].flatMap { $0 > 0 ? $0 : nil },
                                            customName: other.names[take.url.lastPathComponent], source: source)
        }
        return EditedVersions.items(forFolder: folder.lastPathComponent, among: candidates,
                                    stamp: { $0.formatted(date: .omitted, time: .shortened) })
    }

    /// The session a video in the list lives in: this one, or an edited version's own session.
    private func owningSession(of url: URL) -> Session? {
        sessions.first { $0.takes.contains { $0.url == url } }
    }

    private func takeClipRows(_ session: Session) -> [TakeClipRow] {
        TakesAndClips.rows(takeClipItems(session))
    }

    /// Names a take or clip (empty goes back to the default) and shows it at once; the
    /// next scan reads the same thing from session.json.
    private func rename(_ url: URL, to typed: String, in session: Session) {
        SessionMetadata.setName(typed, for: url)
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index].names = TakeNames.setting(typed, for: url.lastPathComponent, in: sessions[index].names) ?? [:]
        }
        reload()
    }

    /// Switch the player to one of this session's videos. The one action
    /// behind a row in Takes or Clips.
    private func play(_ url: URL, in session: Session) {
        selection = session.takes.first { $0.url == url }
    }

    private func youtubeState(_ take: Recording?) -> SessionInspectorModel.YouTube {
        guard let take else { return .noVideo }
        if let upload = take.upload { return .uploaded(privacy: upload.privacy, when: upload.uploadedAt) }
        if coordinator.isUploadingToYouTube { return .uploading }
        guard coordinator.youtubeReadyToUpload else { return .notConnected }
        return .ready(privacy: coordinator.youtubePrivacy)
    }

    /// Who would do the work, said before it is done. Screenroom's agent is
    /// off until someone turns it on in Settings, and when it is on the
    /// transcript and notes go to it - so the tile says who.
    private func analyseState(_ session: Session) -> SessionInspectorModel.Analyse {
        guard let folder = session.folder else { return .unavailable("Not in a session folder") }
        let agent = ScreenroomAgentSettings.load()
        let leaves = agent.enabled && !agent.command.trimmingCharacters(in: .whitespaces).isEmpty
        let engine = leaves ? "\(agent.kind.label)" : "On this Mac"
        let isThis = review.selected?.folder == folder
        if review.isAnalysing {
            guard isThis else { return .busy }
            var detail: [String] = []
            if review.stepCount > 0 { detail.append("Step \(review.stepIndex) of \(review.stepCount)") }
            detail.append(ScreenroomAnalysisPane.clock(review.elapsed))
            if let eta = review.eta { detail.append(ScreenroomETA.label(eta)) }
            return .running(step: review.step.isEmpty ? "Working\u{2026}" : review.step,
                            detail: detail.joined(separator: " \u{00B7} "),
                            log: review.log)
        }
        if isThis, let analysis = review.analysis {
            return .analysed(engine: analysis.engine, when: analysis.generatedAt, leavesMac: false)
        }
        let hasNotes = FileManager.default.fileExists(atPath: ScreenroomNotesFile.url(in: folder).path)
        guard session.primaryTake != nil || hasNotes else { return .unavailable("Nothing to get feedback on") }
        return .ready(engine: engine, leavesMac: leaves)
    }

    private func requestShare(_ session: Session) {
        guard let folder = session.folder else { return }
        switch CloudRules.shareRoute(share.cloudStatus(forFolder: session.id, rows: library.rows)) {
        case .none: return
        case .ownFolder: shareRequest = makeShareRequest(session, folder: folder, intent: .share)
        case .onward:
            if let id = share.libraryRow(forFolder: session.id, rows: library.rows)?.id ?? share.receivedRecord(forFolder: session.id)?.sessionID {
                onwardShare = OnwardTarget(id: id, title: SessionsIndex.shared.title(for: session.id, fallback: session.displayTitle))
            }
        }
    }

    private func inspectorActions(_ session: Session) -> SessionInspectorActions {
        let take = selection
        let upload = take?.upload
        var actions = SessionInspectorActions()
        actions.upload = {
            guard let take else { return }
            // The sheet is the question: what it is called, who can watch,
            // made for kids, and the Terms line above Upload.
            coordinator.presentYouTubeUpload(
                take.url, title: SessionsIndex.shared.title(for: session.id, fallback: session.displayTitle))
        }
        actions.youtubeAction = { action in
            let failure = coordinator.youtubeFailure.flatMap { $0.file == take?.url ? $0 : nil }
            if action == .openStudio, failure == nil, let take {
                coordinator.presentYouTubeUpload(take.url)
            } else {
                coordinator.performYouTubeAction(action, failure: failure)
            }
        }
        actions.copyLink = { if let upload { copy(upload.url) } }
        actions.openOnYouTube = {
            if let upload, let url = URL(string: upload.url) { NSWorkspace.shared.open(url) }
        }
        actions.renameOnYouTube = {
            guard let upload, let take else { return }
            videoTitleDraft = upload.title
            renamingVideo = (upload, take.url.deletingLastPathComponent())
        }
        actions.deleteFromYouTube = {
            guard let upload, let take else { return }
            deletingVideo = (upload, take.url.deletingLastPathComponent())
        }
        actions.analyse = {
            guard let folder = session.folder else { return }
            review.select(folder: folder)
            review.selectedRecording = selection?.url
            review.openRunPopover()
        }
        actions.transcribe = {
            guard let folder = session.folder else { return }
            review.select(folder: folder)
            review.selectedRecording = selection?.url
            review.openRunPopover(transcribeOnly: true, anchor: .transcribeButton)
        }
        actions.start = {
            // The report opens by itself only for a full run this page started.
            if !review.popoverTranscribeOnly { analysingFolder = session.folder }
            review.startFromPopover()
        }
        actions.openAnalysisSetup = { review.openSetup() }
        actions.connectYouTube = {
            openSettings()
            NotificationCenter.default.post(name: .showSettingsTab, object: "youtube")
        }
        actions.stopAnalysis = {
            analysingFolder = nil
            review.cancel()
        }
        actions.openReport = {
            review.select(folder: session.folder)
            coordinator.mainPage = .report(session.id)
        }
        actions.rename = {
            renameDraft = session.customTitle ?? ""
            renaming = session
        }
        actions.showInFinder = {
            NSWorkspace.shared.activateFileViewerSelecting(
                [take?.url ?? session.folder ?? SessionFolders.recordingsDirectory])
        }
        actions.trash = { if let take { confirmingDelete = take } }
        actions.shareToGreenroom = { requestShare(session) }
        actions.saveToCloud = { saveToCloud(session) }
        actions.removeFromMac = { confirmingRemoveFromMac = session }
        actions.deleteEverywhere = { confirmingDeleteEverywhere = session }
        actions.watchVersion = { id in versionChoice = .version(id) }
        actions.edit = {
            guard let take else { return }
            let at = playhead
            // The take switcher (editor-redesign R78): Watch follows to the take now being edited.
            followTakeSwitches(in: session)
            coordinator.mainPage = .editor(session.id)
            Task {
                // Edit opens where Watch was.
                if await editor.load(url: take.url), editor.blocked == nil, at > 0.05 { editor.seek(to: at) }
            }
        }
        // Versions > Open: the editor with that saved version as the working draft. Changes not yet saved are never replaced.
        actions.editVersion = { id in
            guard let take else { return }
            followTakeSwitches(in: session)
            coordinator.mainPage = .editor(session.id)
            Task {
                guard await editor.load(url: take.url), editor.blocked == nil else { return }
                guard let entry = TakeVersionStore.scan(take: take.url).first(where: { $0.id == id && $0.isReadable }) else { return }
                if editor.hasUnsavedEdits {
                    editor.exportMessage = "You have changes that are not saved. Open History in the editor to restore this version."
                } else {
                    await editor.restoreVersionAsDraft(entry)
                }
            }
        }
        return actions
    }

    /// The editor's take switcher: Watch follows to the take only once it has opened (R151).
    private func followTakeSwitches(in session: Session) {
        editor.onSwitchTake = { url, leaving in
            Task {
                guard await editor.load(url: url, leaving: leaving), editor.blocked == nil else { return }
                if let next = session.takes.first(where: { $0.url == url }) { selection = next }
            }
        }
    }

    /// The picture, or what is left when the tape is gone. No AVKit controls:
    /// the page's timeline is the control, and a click on the picture plays
    /// and pauses.
    @ViewBuilder private func stage(for session: Session) -> some View {
        if selection != nil {
            if let player {
                PlayerView(player: player, overlay: watchComposed ? nil : overlayBurn)
            } else {
                ProgressView().controlSize(.small)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: session.sessionKind.symbol)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("No recording here any more. The feedback, transcript and report still are.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    /// The one timeline under the picture; nothing without a recording.
    @ViewBuilder private func timeline(for session: Session) -> some View {
        if let selection {
            VStack(spacing: 0) {
            if let watchProblem {
                Text(watchProblem)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            WatchVersionBar(list: versionList, choice: $versionChoice) { showing in
                guard case .version(let entry) = showing else { return }
                editor.exportName = EditorViewModel.exportName(for: entry, take: selection.url, format: editor.exportFormat)
                exportRequest = VersionExportRequest(entry: entry, take: selection.url)
            }
            SessionTimeline(duration: duration,
                            playhead: playhead,
                            isPlaying: isPlaying,
                            clips: selection.clips,
                            marks: marks(for: selection),
                            rate: rate,
                            skipping: skipObserver != nil,
                            moments: moments(for: session),
                            onSeekMoment: { moment in
                                seek(to: moment.at)
                            },
                            onStopSkipping: stopSkipping,
                            onTogglePlay: togglePlay,
                            onSeek: scrub,
                            onRate: setRate,
                            volume: volume,
                            muted: muted,
                            onSkip: skip,
                            onMute: toggleMute,
                            onVolume: setVolume,
                            onFullScreen: toggleFullScreen)
            }
        }
    }

    /// The side card's content: Timeline, Transcript, Takes and clips, Voices, Links.
    @ViewBuilder private func work(for session: Session) -> some View {
        switch currentTab(for: session) {
        case .feedback:
            feedbackDetail(for: session)
        case .transcript where Tab.transcript.isAvailable:
            if let folder = session.folder {
                if FileManager.default.fileExists(atPath: SessionSummary.transcriptURL(in: folder).path) {
                    SessionTranscriptView(folder: folder, onSeek: scrub, playhead: playhead, isPlaying: isPlaying)
                } else {
                    let state = analyseState(session)
                    SessionTabEmpty(title: "No transcript", symbol: "text.alignleft",
                                    message: "Feedback writes one, on this Mac.") {
                        let actions = inspectorActions(session)
                        if session.primaryTake != nil {
                            // Transcribe is the primary action; the full run is
                            // secondary. Its popover hangs from this button.
                            TranscribeSlot(state: state, actions: actions)
                        }
                        switch state {
                        case .ready, .analysed:
                            Button("Get feedback", action: actions.analyse)
                        default:
                            EmptyView()
                        }
                    }
                }
            } else {
                notInFolder("transcript")
            }
        case .takesAndClips:
            SessionTakesList(
                rows: takeClipRows(session), playing: selection?.url,
                exportable: Set(session.recordings.filter { !$0.clips.isEmpty }.map(\.url)),
                actions: TakeRowActions(
                    onPick: { url in
                        // An edited version is its own session: open its page.
                        if let other = owningSession(of: url), other.id != session.id { open(other.id) } else { play(url, in: session) }
                    },
                    onRename: { rename($0, to: $1, in: session) },
                    onReveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
                    onTrash: { url in confirmingDelete = allRecordings.first { $0.url == url } },
                    onExportClips: { url in
                        if let take = session.recordings.first(where: { $0.url == url }) { exportAll(for: take) }
                    }))
        case .voices where !takeVoices.isEmpty:
            SessionVoicesPanel(entries: takeVoices, onShow: showVoice)
        case .links where showsLinks(session):
            linksDetail(for: session)
        default:
            VStack(spacing: 0) {
                if let line = layersLine() {
                    Text(line)
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
                editingFilesRow
                timelineDetail(for: session)
            }
        }
    }

    /// R64.4: one calm line saying what cannot be edited when a layer of the playing take could not be saved.
    /// Takes with no layers, or only the one-camera ones, say nothing (R64.5).
    private func layersLine() -> String? {
        guard let selection else { return nil }
        return takeContents?.capabilities.cannotEditLine
    }

    /// R64.7: one quiet line with the size of the take's editing files and a Remove that deletes only them. Not shown on a
    /// take with none, nor on the take that is recording right now.
    @ViewBuilder private var editingFilesRow: some View {
        if let selection,
           EditingFilesRules.shows(bytes: editingFilesBytes,
                                   isRecordingNow: coordinator.isRecording && coordinator.recorder?.recordingURL == selection.url),
           let line = EditingFilesRules.line(bytes: editingFilesBytes) {
            HStack(spacing: 8) {
                Text(line).font(.caption).foregroundStyle(.secondary)
                Button(EditingFilesRules.removeButton) { confirmingRemoveEditingFiles = true }
                    .buttonStyle(.link).font(.caption)
                    .help("Free the space the separate screen and camera files take")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    /// The warning before the editing files go: what will stop working without them (EX5).
    private var removeEditingFilesMessage: String {
        guard let take = selection?.url else { return EditingFilesRules.confirmMessage }
        var stopping: [Int] = [], blurred: [Int] = []
        for entry in versionList.visible {
            guard let number = entry.number, let edit = TakeVersionStore.resolvedEdit(of: entry, take: take) else { continue }
            let needs = ExportRules.layerNeeds(edit.arrangement)
            if !needs.isEmpty { stopping.append(number) }
            if needs.contains("The blur") { blurred.append(number) }
        }
        let draft = TakeFolder.readEdit(of: take).arrangement
        return EditingFilesRules.message(hasArrangement: !draft.isEmpty, stoppingVersions: stopping, blurredVersions: blurred,
                                         draftHasBlur: ExportRules.layerNeeds(draft).contains("The blur"))
    }

    private func removeEditingFiles() {
        guard let take = selection else { return }
        // A player showing the take composed from its layers goes back to the video before its files go.
        if watchComposed, let player {
            let at = player.currentTime()
            let wasPlaying = player.timeControlStatus != .paused
            player.replaceCurrentItem(with: AVPlayerItem(url: take.url))
            player.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { player.play() }
        }
        let freed = TakeFolder.removeLayers(of: take.url)
        coordinator.log("Removed the editing files of \(take.url.lastPathComponent) (\(EditingFilesRules.sizeText(freed))).")
        watchComposed = false
        loadTakeExtras(take)
        // A version drawn from those layers is drawn from the recording's own picture now.
        applyWatchVersion(force: true)
    }

    /// Edit mode's transcript: the same sentences, each one a way to cut.
    @ViewBuilder private func editTranscriptView(for session: Session) -> some View {
        if let folder = session.folder,
           FileManager.default.fileExists(atPath: SessionSummary.transcriptURL(in: folder).path) {
            SessionEditTranscript(folder: folder)
        } else {
            SessionTabEmpty(title: "No transcript", symbol: "text.alignleft",
                            message: "Feedback writes one, on this Mac. Then you can click a sentence to cut it.") {
                switch analyseState(session) {
                case .ready, .analysed:
                    Button("Get feedback", action: inspectorActions(session).analyse)
                default:
                    EmptyView()
                }
            }
        }
    }

    private func notInFolder(_ what: String) -> some View {
        SessionTabEmpty(title: "No session folder", symbol: "folder.badge.questionmark",
                        message: "These recordings are not in a session folder, so they have no \(what).") {}
    }

    /// Clips and notes as moments, shared by the Notes list and the lane
    /// under the timeline.
    private func moments(for session: Session) -> [SessionMoment] {
        let clips = selection?.clips ?? []
        let notesApply = session.folder != nil && review.selected?.folder == session.folder
            && !review.selectionMismatch
        let notes = notesApply ? review.notes : []
        return clips.map { clip in
            SessionMoment(id: "c-\(clip.id.uuidString)", kind: .clip, at: clip.startSeconds,
                          label: "Clip \u{00B7} \(clip.durationLabel)",
                          exported: selection.map { SessionClipExporter.isExported(clip, from: $0.url) } ?? false)
        } + notes.map { note in
            SessionMoment(id: "n-\(note.id.uuidString)", kind: .note, at: Double(note.atMs) / 1000,
                          label: NoteByline.words(of: note))
        }
    }

    /// The Timeline tab (R63): clips, notes, chat, reactions and the take's scene, share and pause moments as one
    /// time-ordered list. Notes are Screenroom's, and belong to the take that was analysed; the rest are this take's own.
    private func timelineDetail(for session: Session) -> some View {
        timelinePanel(for: session, feedbackOnly: false)
    }

    /// The Feedback tab (owner, 2026-12-19): the written feedback (Get feedback, its state, summary, report and
    /// settings) over the crew's timed feedback, the Timeline's panel narrowed to feedback entries.
    private func feedbackDetail(for session: Session) -> some View {
        let model = inspectorModel(session)
        let actions = inspectorActions(session)
        let notesApply = session.folder != nil && review.selected?.folder == session.folder && !review.selectionMismatch
        let writing: FeedbackWriting
        switch model.analyse {
        case .unavailable(let why): writing = .unavailable(why)
        case .ready(let engine, _): writing = .ready(engine: engine)
        case .running(let step, _, _): writing = .running(step: step)
        case .busy: writing = .busy
        case .analysed(let engine, let when, _): writing = .analysed(engine: engine, when: when)
        }
        return SessionFeedbackPanel(writing: writing, summary: model.summary, caveat: model.summaryCaveat,
                                    crewCount: notesApply ? review.notes.count : 0,
                                    onGet: actions.analyse,
                                    onProgress: { review.toggleProgressFromToolbar() },
                                    onOpenReport: actions.openReport,
                                    onSettings: actions.openAnalysisSetup) {
            timelinePanel(for: session, feedbackOnly: true)
        }
        .padding(.horizontal, 2)
    }

    private func timelinePanel(for session: Session, feedbackOnly: Bool) -> some View {
        let clips = selection?.clips ?? []
        let notesApply = session.folder != nil && review.selected?.folder == session.folder
            && !review.selectionMismatch
        let notes = notesApply ? review.notes : []
        let entries = SessionTimelineRules.merge(
            clips: feedbackOnly ? [] : clips.map {
                TimelineClipInput(id: "c-\($0.id.uuidString)", at: $0.startSeconds, label: $0.durationLabel)
            },
            notes: notes.map { TimelineNoteInput(id: "n-\($0.id.uuidString)", atMs: $0.atMs, text: NoteByline.words(of: $0),
                                                  by: NoteByline.line(for: $0, live: false).byline) },
            chat: feedbackOnly ? [] : takeChat, reactions: feedbackOnly ? [] : takeReactions,
            layerEvents: feedbackOnly ? [] : takeLayerEvents(), edits: timelineEdits,
            questions: feedbackOnly ? QuestionTrack() : QuestionTrack.read(takeContents?.questions ?? [], takeEnd: duration))
        let exported = Set(clips.filter { clip in selection.map { SessionClipExporter.isExported(clip, from: $0.url) } ?? false }
            .map { "c-\($0.id.uuidString)" })
        return SessionTimelinePanel(
            entries: entries,
            filter: Binding(get: { timelineFilter }, set: { timelineFilter = $0 }),
            exporting: exporting,
            canAddNotes: notesApply,
            disabledReason: session.folder == nil ? "No session folder"
                : review.selectionMismatch ? "Feedback belongs to another take" : "Add feedback here",
            emptyLine: feedbackOnly ? "No feedback yet. Add it below; it saves with the recording." : SessionTimelineRules.emptyLine,
            playhead: playhead,
            isPlaying: isPlaying,
            exportedClipIDs: exported,
            notePosition: { Int(playhead * 1000) },
            onSeek: { scrub(to: $0) },
            onAddNote: { text, ms in review.addNote(text, at: ms) },
            onEditNote: { entry, text in
                guard let id = SessionNoteEditRules.noteID(fromMomentID: entry.id) else { return }
                review.updateNote(id, text: text)
            },
            onRetimeNote: { entry, ms in
                guard let id = SessionNoteEditRules.noteID(fromMomentID: entry.id) else { return }
                review.updateNote(id, atMs: ms)
            },
            onDelete: { entry in
                if entry.kind == .clip {
                    guard let selection, let clip = clips.first(where: { "c-\($0.id.uuidString)" == entry.id }) else { return }
                    removeClip(clip, from: selection)
                } else if let note = notes.first(where: { "n-\($0.id.uuidString)" == entry.id }) {
                    deletedNote = note
                    review.deleteNote(note)
                }
            },
            onUndoDelete: {
                if let note = deletedNote { review.restoreNote(note) }
                deletedNote = nil
            },
            onRemoveFromVideo: { setHidden($0, true) },
            onPutBack: { setHidden($0, false) },
            onReveal: { entry in
                guard let selection, let clip = clips.first(where: { "c-\($0.id.uuidString)" == entry.id }) else { return }
                NSWorkspace.shared.activateFileViewerSelecting(
                    [SessionClipExporter.exportURL(for: clip, from: selection.url)])
            },
            onExportAll: { if let selection { exportAll(for: selection) } },
            overlaysBurnedIn: takeLayout?.overlaysBurnedIn ?? true,
            exportNote: feedbackOnly || overlayBurn == nil ? nil : OverlayPlaybackRules.exportNote)
    }

    /// The take's scene cuts, shares and pauses, when it kept its layers.
    private func takeLayerEvents() -> [LayerEvent] {
        guard let selection else { return [] }
        return takeContents?.layersDocument?.events ?? []
    }

    /// R63.4: marks a chat message or reaction hidden (or puts it back) and saves it beside the take.
    private func setHidden(_ entry: TimelineEntry, _ hidden: Bool) {
        guard let selection else { return }
        // Read from disk, not from what was loaded with the page: a restore may have changed them since (R159).
        var edits = TakeFolder.removals(of: selection.url)
        guard hidden ? edits.hide(entryID: entry.id) : edits.restore(entryID: entry.id) else { return }
        let unreadable = TakeFolder.readState(of: selection.url).problem
        guard TakeFolder.saveRemovals(edits, for: selection.url) else {
            ToastController.show(EditorViewModel.cannotWriteLine)
            return
        }
        timelineEdits = edits
        SharedVideoUpdater.shared.removalsChanged(take: selection.url)
        if unreadable != nil { ToastController.show("The saved edit could not be read. A copy is kept beside the take.") }
    }

    /// The class's links: what it was, where it goes, whether it went to the
    /// chat, and Open and Copy on every row.
    @ViewBuilder private func linksDetail(for session: Session) -> some View {
        if session.links.isEmpty {
            SessionTabEmpty(title: "No links", symbol: "link",
                            message: "No cards were opened or sent in this meeting.") {}
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(session.links) { link in
                        HStack(spacing: 8) {
                            Image(systemName: link.action == "sent" ? "paperplane" : "arrow.up.forward.square")
                                .foregroundStyle(.secondary)
                                .help(link.action == "sent" ? "Sent to chat" : "Opened")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.title).font(.callout).lineLimit(1)
                                Text("\(link.kind) \u{00B7} \(URL(string: link.url)?.host ?? link.url) \u{00B7} \(link.at.formatted(date: .omitted, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if let url = URL(string: link.url) {
                                Button("Open") { NSWorkspace.shared.open(url) }.controlSize(.small)
                            }
                            Button("Copy") { copy(link.url) }.controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastController.show("Link copied", detail: text)
    }

    /// A card was picked: play its main take, and point Screenroom's state at
    /// its folder so the analysis tile, the notes and the scrubber's marks
    /// all describe this session.
    private func showsLinks(_ session: Session) -> Bool {
        let cuesFile = session.folder.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("cues.txt").path)
        } ?? false
        return SessionDetailRules.showsLinksTab(cuesReleased: Tab.links.isAvailable,
                                                savedLinks: session.links.count, hasCuesFile: cuesFile)
    }

    private func sideTabs(for session: Session) -> [SessionSideTab] {
        SessionDetailRules.sideTabs(takeCount: session.recordings.count, clipCount: session.clipFiles.count,
                                    showsLinks: showsLinks(session),
                                    hasVoices: !takeVoices.isEmpty)
    }

    private func tabs(for session: Session) -> [String] { sideTabs(for: session).map(\.rawValue) }

    /// The tab on screen: the chosen one, or the first when it has gone (the
    /// last clip was removed while Clips was open).
    private func currentTab(for session: Session) -> Tab {
        Tab(rawValue: SessionDetailRules.resolved(tab, in: sideTabs(for: session)).rawValue) ?? .timeline
    }

    /// Reads the take's chat and voices lists (small files beside it).
    private func loadTakeExtras(_ recording: Recording?) {
        let contents = recording.map { TakeFolder.read($0.url) }
        takeContents = contents
        takeChat = contents?.chat ?? []
        takeVoices = contents?.voices ?? []
        takeReactions = contents?.reactions ?? []
        timelineEdits = contents?.removals ?? TimelineEdits()
        takeLayout = contents?.layout
        takeFile = recording?.url
        editingFilesBytes = recording.map { TakeFolder.layersSize(of: $0.url) } ?? 0
    }

    /// R63.6: what the player draws over the picture, and what exports draw in; nil when the picture already has them.
    private var overlayBurn: OverlayBurnIn? {
        OverlayBurnIn.make(timeline: takeLayout, edits: timelineEdits, reactions: takeReactions, take: takeFile)
    }

    /// Show in Finder for one voice file.
    private func showVoice(_ voice: VoiceEntry) {
        guard let take = selection else { return }
        let file = VoiceStore.folder(for: take.url).appendingPathComponent(voice.file)
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    private func didSelect() {
        let session = selectedSession
        if tab == Tab.links.rawValue, let session, !showsLinks(session) { tab = Tab.timeline.rawValue }
        if selection == nil || !(session?.takes.contains(where: { $0.url == selection?.url }) ?? false) {
            selection = session?.primaryTake
        }
        review.externalSeek = { ms in seek(to: Double(ms) / 1000) }
        review.externalRate = { player?.rate = $0 }
        review.externalSkip = { playSkipping($0) }
        review.currentPosition = { Int(playhead * 1000) }
        review.select(folder: session?.folder)
        review.selectedRecording = selection?.url
    }

    // MARK: Player

    private func load(_ recording: Recording?) {
        teardownPlayer()
        playhead = 0
        duration = 0
        guard let recording else { return }
        let item = AVPlayer(url: recording.url)
        item.defaultRate = rate
        item.volume = PlayerVolumeStore.saved()
        volume = item.volume
        muted = false
        player = item
        timeObserver = item.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { time in
                playhead = time.seconds
            }
        // The picture's own shape, and whether it is playing, observed rather
        // than polled.
        stageAspect = 16.0 / 9.0
        var watchers: [AnyCancellable] = [
            item.publisher(for: \.timeControlStatus)
                .receive(on: DispatchQueue.main)
                .sink { status in isPlaying = status != .paused },
            // The full-screen bar drives the same player: follow it.
            item.publisher(for: \.volume)
                .receive(on: DispatchQueue.main)
                .sink { volume = $0 },
            item.publisher(for: \.isMuted)
                .receive(on: DispatchQueue.main)
                .sink { muted = $0 },
            item.publisher(for: \.defaultRate)
                .receive(on: DispatchQueue.main)
                .sink { if $0 > 0 { rate = $0 } },
        ]
        if let current = item.currentItem {
            watchers.append(current.publisher(for: \.presentationSize)
                .receive(on: DispatchQueue.main)
                .sink { size in stageAspect = SessionDetailRules.aspect(of: size) })
        }
        playerWatchers = watchers
        // R141: Watch plays the latest saved version, composed live from the take's layers and its edit.
        playingVersion = nil
        versionList.watch(take: recording.url)
        if let request = editor.watchVersionRequest {
            versionChoice = .version(request)
            editor.watchVersionRequest = nil
        } else {
            versionChoice = .latest
        }
        applyWatchVersion()
        // Loaded, not played. Opening a class to read its transcript or copy
        // its link started the recording with sound, on a Mac that is often
        // in a staffroom.
        Task {
            let asset = AVURLAsset(url: recording.url)
            duration = (try? await asset.load(.duration))?.seconds ?? 0
            // A transcript search result opened this page at a second.
            if let id = sessions.first(where: { $0.takes.contains(recording) })?.id,
               let at = SessionsPendingSeek.shared.take(for: id) {
                scrub(to: min(at, max(duration - 0.2, 0)))
            }
        }
    }

    /// Puts the player on what Watch should show: the chosen version (the latest by default), the original recording, or, for a
    /// take with no versions, how it always played (composed from its draft arrangement when there is one).
    private func applyWatchVersion(force: Bool = false) {
        guard !isEditor, let recording = selection, let player else { return }
        let showing = VersionRules.resolve(versionChoice, in: versionList.entries)
        let key: String
        switch showing {
        case .version(let entry): key = entry.id
        case .original: key = versionList.visible.isEmpty && versionChoice == .latest ? "legacy" : "original"
        }
        guard force || key != playingVersion else { return }
        let first = playingVersion == nil
        playingVersion = key
        let url = recording.url
        Task {
            var built: AVPlayerItem?
            var problem: String?
            switch showing {
            case .version(let entry):
                if let edit = TakeVersionStore.resolvedEdit(of: entry, take: url) {
                    do { built = try await VersionRender.playerItem(take: url, edit: edit) }
                    catch { problem = "This version cannot be shown. \(error.localizedDescription)" }
                }
            case .original:
                if key == "legacy", TakeFolder.hasArrangement(url) { built = await TakeComposedPlayback.item(for: url) }
            }
            guard self.player === player, selection?.url == url, playingVersion == key else { return }
            watchProblem = problem
            if key == "legacy", built == nil { return }
            let item = built ?? AVPlayerItem(url: url)
            let at = first || key != "legacy" ? CMTime.zero : player.currentTime()
            let wasPlaying = player.timeControlStatus != .paused
            player.replaceCurrentItem(with: item)
            await player.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { player.play() }
            watchComposed = built != nil
            if let seconds = try? await item.asset.load(.duration).seconds, seconds.isFinite, seconds > 0 { duration = seconds }
            playerWatchers.append(item.publisher(for: \.presentationSize)
                .receive(on: DispatchQueue.main)
                .sink { size in stageAspect = SessionDetailRules.aspect(of: size) })
        }
    }

    private func teardownPlayer() {
        playingVersion = nil
        watchProblem = nil
        versionList.stop()
        WatchFullScreen.shared.close()
        stopSkipping()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player = nil
        watchComposed = false
        playerWatchers = []
        isPlaying = false
    }

    /// Plays from the start and jumps over each span as the playhead
    /// reaches it. A boundary observer rather than the quarter-second
    /// playhead tick: a filler lasts about that long, so polling would hear
    /// half of every one.
    private func playSkipping(_ spans: [ClosedRange<Double>]) {
        guard let player, !spans.isEmpty else { return }
        stopSkipping()
        let starts = spans.map { NSValue(time: CMTime(seconds: $0.lowerBound, preferredTimescale: 600)) }
        skipObserver = player.addBoundaryTimeObserver(forTimes: starts, queue: .main) { [player] in
            let now = player.currentTime().seconds
            guard let span = spans.first(where: { $0.contains(now + 0.02) }) else { return }
            player.seek(to: CMTime(seconds: span.upperBound, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.rate = 1
        seek(to: 0)
    }

    private func stopSkipping() {
        if let skipObserver { player?.removeTimeObserver(skipObserver) }
        skipObserver = nil
    }

    /// Fillers and notes for the recording on screen, when Screenroom has
    /// analysed THIS take. Nothing otherwise - a mark measured against a
    /// different take points at the wrong moment.
    private func marks(for selection: Recording) -> SessionTimeline.Marks {
        guard let folder = sessions.first(where: { $0.takes.contains(selection) })?.folder,
              review.selected?.folder == folder else { return .init() }
        let found = review.scrubberMarks
        return .init(fillers: found.fillers.map { Double($0) / 1000 },
                     notes: found.notes.map { Double($0) / 1000 })
    }

    private func seek(to seconds: Double) {
        scrub(to: seconds)
        player?.play()
    }

    /// Moves the picture without starting it: the timeline's click and drag.
    private func scrub(to seconds: Double) {
        playhead = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func togglePlay() {
        guard let player else { return }
        if player.timeControlStatus == .paused {
            // At the very end play() does nothing; start again instead.
            if duration > 0, playhead >= duration - 0.2 { scrub(to: 0) }
            player.play()
        } else {
            player.pause()
        }
    }

    /// Skip by seconds, kept inside the recording.
    private func skip(_ delta: Double) {
        scrub(to: PlayerControlRules.skipTarget(from: playhead, by: delta, duration: duration))
    }

    private func toggleMute() { player?.isMuted.toggle() }

    private func setVolume(_ new: Float) {
        guard let player else { return }
        let level = PlayerControlRules.clampedVolume(Double(new))
        player.volume = level
        PlayerVolumeStore.save(level)
        player.isMuted = PlayerControlRules.mutedAfterSetting(volume: level, muted: player.isMuted)
    }

    private func toggleFullScreen() { WatchFullScreen.shared.toggle(player: player) }

    /// A key on the watch page (SessionDetailPage's key monitor decides when).
    private func playerKey(_ action: PlayerKeyAction) {
        switch action {
        case .playPause: togglePlay()
        case .skipBack: skip(-PlayerControlRules.skipSeconds)
        case .skipForward: skip(PlayerControlRules.skipSeconds)
        case .toggleMute: toggleMute()
        case .toggleFullScreen, .exitFullScreen: toggleFullScreen()
        }
    }

    private func setRate(_ new: Float) {
        rate = new
        player?.defaultRate = new
        if player?.timeControlStatus != .paused { player?.rate = new }
    }

    // MARK: Actions

    private func exportAll(for recording: Recording) {
        exporting = (0, recording.clips.count)
        Task {
            let outcome = await SessionClipExporter.exportAll(
                recording.clips, from: recording.url,
                onProgress: { done, total in exporting = (done, total) })
            exporting = nil
            if let first = outcome.failed.first {
                trashError = first.1.localizedDescription
            }
            reload()
        }
    }

    /// Removes a mark, and the file it produced if it has one. The recording it
    /// was cut from is deliberately untouched.
    private func removeClip(_ clip: SessionClip, from recording: Recording) {
        let remaining = recording.clips.filter { $0.id != clip.id }
        SessionClipStore.save(remaining, for: recording.url)
        let exported = SessionClipExporter.exportURL(for: clip, from: recording.url)
        if FileManager.default.fileExists(atPath: exported.path) {
            try? FileManager.default.trashItem(at: exported, resultingItemURL: nil)
            SessionMetadata.forgetName(for: exported)
        }
        reload()
    }

    /// Trashes a recording, its sidecar and its exported clips. When that empties
    /// the session folder, the folder goes too - an empty dated folder left
    /// behind is just litter.
    private func trash(_ recording: Recording) {
        if selection == recording { teardownPlayer(); selection = nil }
        editor.saveEditDocument()   // the copy in the Trash has the latest edit
        defer { editor.closeIfTakeGone() }
        // reload() below moves the inspector to what is left of the session,
        // or to the next session when this was its only take.
        do {
            try trashTake(recording)
        } catch {
            // Never silent: a failed trash looked identical to success
            // (Codex design audit #15).
            trashError = error.localizedDescription
        }
        reload()
    }

    /// One take, its sidecar and its exported clips; the folder too when that
    /// leaves it empty. Shared by the single and the several-at-once paths.
    private func trashTake(_ recording: Recording) throws {
        let folder = recording.url.deletingLastPathComponent()
        try FileManager.default.trashItem(at: recording.url, resultingItemURL: nil)
        SessionMetadata.forgetName(for: recording.url)   // R12: its name goes with it
        // Logged, so a missing recording can always be traced to a delete.
        coordinator.log("Moved to Trash: \(folder.lastPathComponent)/\(recording.url.lastPathComponent)")
        // Everything the take owns: its clips list, voices, chat, reactions, layers, layout timeline, edits
        // (recording-voices-and-chat R9.4, recording-layers R3.4; the list is `TakeFiles.owned`).
        for extra in TakeFolder.existingOwnedFiles(of: recording.url) {
            try? FileManager.default.trashItem(at: extra, resultingItemURL: nil)
        }
        // Only clips cut FROM this recording. Now that clips share the
        // session folder, a blanket sweep would take clips belonging to
        // another take, or to no recording at all.
        for clip in recording.clips {
            let exported = SessionClipExporter.exportURL(for: clip, from: recording.url)
            try? FileManager.default.trashItem(at: exported, resultingItemURL: nil)
            SessionMetadata.forgetName(for: exported)
        }
        trashEmptySessionFolder(folder)
    }

    /// The session being recorded or run right now: still being written to.
    private var liveSessionIDs: Set<String> {
        guard let folder = coordinator.sessionFolder else { return [] }
        return [folder.path]
    }

    /// Delete key, bar or menu on a picked set: split off live sessions, then
    /// ask once.
    private func requestTrash(_ ids: [String]) {
        let plan = SessionTrashPlan.split(ids, live: liveSessionIDs)
        if plan.trash.isEmpty {
            trashError = plan.skipped.isEmpty
                ? "Nothing was selected."
                : "That session is live right now. Stop it first, then move it to the Trash."
            return
        }
        confirmingTrash = (plan.trash, plan.skipped.count)
    }

    /// Every picked session to the Trash. A session folder goes whole (notes,
    /// analysis and the session.json with its YouTube links go with it);
    /// loose older files go one by one through the single-delete path.
    /// Never a hard delete.
    private func trashSessions(_ ids: [String]) {
        // Checked again: a class may have started while the question was open.
        let go = SessionTrashPlan.split(ids, live: liveSessionIDs).trash
        let targets = sessions.filter { go.contains($0.id) }
        editor.saveEditDocument()
        defer { editor.closeIfTakeGone() }
        if let current = selection, targets.contains(where: { $0.takes.contains(current) }) {
            teardownPlayer(); selection = nil
        }
        var failures: [String] = []
        var done = 0
        for session in targets {
            do {
                if let folder = session.folder {
                    try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
                    coordinator.log("Moved to Trash: \(folder.lastPathComponent)")
                } else {
                    for take in session.takes { try trashTake(take) }
                }
                done += 1
            } catch {
                failures.append("\(session.displayTitle): \(error.localizedDescription)")
            }
        }
        marked.clear()
        if !failures.isEmpty { trashError = failures.joined(separator: "\n") }
        else if done > 0 { ToastController.show("Moved \(SessionTrashPlan.noun(done)) to the Trash") }
        reload()
    }

    private func trashEmptySessionFolder(_ folder: URL) {
        guard folder != SessionFolders.recordingsDirectory else { return }
        let remaining = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        // An empty legacy clips/ subfolder does not count as content. Clips
        // themselves DO count: a session whose recording was deleted but whose
        // clips were kept is still a session worth having.
        let meaningful = remaining.filter { url in
            // A session.json with no uploads or links only names the folder;
            // keeping it left a pictureless "No recording here any more" card
            // behind every deleted edit (owner, 2026-11-24).
            if url.lastPathComponent == SessionMetadata.fileName {
                let metadata = SessionMetadata.load(in: folder)
                return !metadata.uploads.isEmpty || !metadata.links.isEmpty
            }
            if url.lastPathComponent == "clips" {
                let inner = (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                return !inner.isEmpty
            }
            return true
        }
        if meaningful.isEmpty {
            try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
            coordinator.log("Moved to Trash: \(folder.lastPathComponent) (empty after delete)")
        }
    }

    // MARK: Scanning

    /// What one look at the recordings folder found.
    struct Scan {
        var sessions: [Session]
        var freeBytes: Int64?
        var usedBytes: Int64
    }

    /// The last scan, kept for the next time the page opens. Opening Sessions
    /// used to walk the whole recordings tree on the main thread while the
    /// window was meant to be growing, so the window froze and then snapped
    /// to size. Now the page opens on what it found last time, and the fresh
    /// scan lands a moment later.
    @MainActor private static var lastScan: Scan?
    @MainActor private static var scanGeneration = 0

    /// Called at launch so even the first visit opens with its cards.
    @MainActor static func prewarm() {
        guard lastScan == nil else { return }
        scanGeneration += 1
        let generation = scanGeneration
        Task.detached(priority: .utility) {
            let scan = RecordingsView.scan()
            await MainActor.run {
                if RecordingsView.scanGeneration == generation { RecordingsView.lastScan = scan }
            }
        }
    }

    private func reload() {
        if let cached = Self.lastScan, sessions.isEmpty { apply(cached) }
        Self.scanGeneration += 1
        let generation = Self.scanGeneration
        Task.detached(priority: .userInitiated) {
            let scan = RecordingsView.scan()
            await MainActor.run {
                // A newer reload has started since; its answer wins.
                guard RecordingsView.scanGeneration == generation else { return }
                RecordingsView.lastScan = scan
                apply(scan)
            }
        }
    }

    nonisolated private static func scan() -> Scan {
        let freeBytes = SessionFolders.recordingsFreeBytes
        let usedBytes = SessionFolders.recordingsUsedBytes
        let root = SessionFolders.recordingsDirectory
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let entries = contents(of: root)
        // "Shared" holds the sessions downloaded from WorkDrive, one folder each (docs/specs/workdrive-sharing.md W44);
        // they are listed like any other session.
        let sharedHome = root.appendingPathComponent("Shared", isDirectory: true)
        let folders = entries.filter { isDirectory($0) && $0.lastPathComponent != "clips" && $0.lastPathComponent != "Shared" }
            + contents(of: sharedHome).filter { isDirectory($0) }
        var found: [Session] = folders.compactMap { folder in
            let all = Self.recordings(in: folder)
            let recordings = all.filter { !SessionClipExporter.isClip($0.url) }
            // Clips sit in the session folder now, told apart by the `Clip `
            // prefix. The legacy clips/ subfolder is still read so anything
            // taken before that change does not vanish.
            let clips = all.filter { SessionClipExporter.isClip($0.url) }
                + Self.recordings(in: folder.appendingPathComponent("clips"))
            // Not `recordings.isEmpty`: a session where the teacher clipped from
            // the buffer without ever pressing Record has clips and no master,
            // and dropping it here is what made those clips invisible.
            let metadata = SessionMetadata.load(in: folder)
            // A class with no tape but with links it looked at is still a
            // class worth listing.
            // A presentation whose video has been deleted is still a
            // presentation: its notes, its marks and its report are all
            // still here, and they are the half a teacher actually sends to
            // a student. Dropping it made a folder full of work vanish from
            // the one window built to find it.
            let isMarked = metadata.kind != nil
            // The same goes for a class whose only record is the notes typed
            // during it, or an analysis kept after the video was deleted.
            let manager = FileManager.default
            let hasNotes = manager.fileExists(atPath: ScreenroomNotesFile.url(in: folder).path)
            let isAnalysed = manager.fileExists(atPath: ScreenroomAnalysis.url(in: folder).path)
                || manager.fileExists(atPath: ScreenroomReport.url(in: folder).path)
            guard !recordings.isEmpty || !clips.isEmpty || !metadata.links.isEmpty
                    || isMarked || hasNotes || isAnalysed else { return nil }
            let withUploads = recordings.map { recording in
                var copy = recording
                copy.upload = metadata.upload(for: recording.url)
                return copy
            }
            return Session(folder: folder,
                           title: folder.lastPathComponent,
                           customTitle: metadata.title,
                           // The folder name last, not nothing: a session
                           // whose video was deleted has no file to date it
                           // by, and .distantPast would bury it at the end of
                           // a list sorted by when things happened.
                           date: (recordings + clips).map(\.date).max()
                               ?? metadata.links.map(\.at).max()
                               ?? ScreenroomLibrary.date(of: folder),
                           recordings: withUploads,
                           clipFiles: clips,
                           links: metadata.links.sorted { $0.at < $1.at },
                           kind: metadata.kind,
                           isAnalysed: isAnalysed,
                           names: metadata.names ?? [:],
                           editedFrom: metadata.editedFrom,
                           mode: metadata.mode)
        }

        // Everything recorded before sessions had folders.
        let allLoose = Self.recordings(from: entries.filter { !isDirectory($0) })
        let loose = allLoose.filter { !SessionClipExporter.isClip($0.url) }
        // Clips at the ROOT rather than in a session folder: everything taken
        // before buffer clips were routed into their session.
        let looseClips = allLoose.filter { SessionClipExporter.isClip($0.url) }
            + Self.recordings(in: root.appendingPathComponent("clips"))
        if !loose.isEmpty || !looseClips.isEmpty {
            found.append(Session(folder: nil,
                                 title: "Earlier recordings",
                                 customTitle: nil,
                                 date: (loose + looseClips).map(\.date).max() ?? .distantPast,
                                 recordings: loose,
                                 clipFiles: looseClips))
        }

        return Scan(sessions: found.sorted { $0.date > $1.date }, freeBytes: freeBytes, usedBytes: usedBytes)
    }

    private func apply(_ scan: Scan) {
        freeBytes = scan.freeBytes
        usedBytes = scan.usedBytes
        sessions = scan.sessions
        if let path = pendingOpenPath, let session = sessions.first(where: { $0.id == path }) {
            pendingOpenPath = nil
            open(path)
            if pendingOpenEditor {
                pendingOpenEditor = false
                // The page and its take are chosen first; Edit then opens the editor on that take like its own button.
                DispatchQueue.main.async {
                    if selection == nil { selection = session.primaryTake }
                    inspectorActions(session).edit()
                }
            }
        }
        // The selected card must still exist; when it went to the Trash,
        // the newest session takes its place rather than an empty inspector.
        if selectedID == nil || !sessions.contains(where: { $0.id == selectedID }) {
            selectedID = sessions.first?.id
        }
        // A take whose file just went to the Trash must not linger.
        if let current = selection, !allRecordings.contains(where: { $0.url == current.url }) {
            teardownPlayer()
            selection = nil
        } else if let current = selection,
                  let refreshed = allRecordings.first(where: { $0.url == current.url }) {
            selection = refreshed   // pick up clip changes without reloading the player
        }
        didSelect()
        refreshStorageEstimate()
    }

    /// R125: free space (the one `SessionFolders.recordingsFreeBytes` check) over what an hour costs with today's
    /// settings. Measured from the newest sessions that have a known video length; the folder walk is off the main thread.
    private func refreshStorageEstimate() {
        let settings = StorageEstimateRules.Settings(
            kind: .meeting,
            cameras: coordinator.camera2UID.isEmpty ? 1 : 2,
            savesEachVoice: coordinator.saveEachVoice)
        let current: StorageEstimateRules.Kind = coordinator.meetingMode == .stage ? .stage
            : coordinator.meetingMode == .record ? .record : .meeting
        let candidates: [(folder: URL, seconds: Double)] = sessions.compactMap { session in
            guard let folder = session.folder else { return nil }
            let seconds = session.recordings.compactMap { thumbnails.durations[$0.url] }.reduce(0, +)
            return seconds > 0 ? (folder, seconds) : nil
        }
        Task.detached(priority: .utility) {
            // Whole footprint: the flat mp4, the layers folder, the voices and every sidecar. A saved edit is a copy
            // of a take, not a take, so it is not a sample.
            var samples: [StorageEstimateRules.Sample] = []
            for c in candidates {
                let meta = SessionMetadata.load(in: c.folder)
                guard meta.editedFrom == nil else { continue }
                let kind = StorageEstimateRules.Kind.of(mode: meta.mode, kind: meta.kind)
                // R148: a meeting from before it saved layers says nothing about what one costs now.
                if kind == .meeting,
                   !((try? FileManager.default.contentsOfDirectory(atPath: c.folder.path)) ?? []).contains(where: TakeFiles.isLayersFolder(name:)) { continue }
                samples.append(.init(kind: kind, bytes: Self.folderBytes(c.folder), seconds: c.seconds))
                if samples.count >= StorageEstimateRules.measuredSessions * 6 { break }
            }
            let root = SessionFolders.recordingsDirectory
            let free = SessionFolders.recordingsFreeBytes
            let name = (try? root.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
            let rates = StorageEstimateRules.rates(settings: settings, samples: samples)
            let line = free.map { StorageEstimateRules.line(freeBytes: $0, current: current, rates: rates, volumeName: name) }
            await MainActor.run { storageEstimate = line }
        }
    }

    nonisolated private static func folderBytes(_ folder: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
        }
        return total
    }

    nonisolated private static func contents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
    }

    nonisolated private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    nonisolated private static func recordings(in folder: URL) -> [Recording] {
        recordings(from: contents(of: folder))
    }

    nonisolated private static func recordings(from urls: [URL]) -> [Recording] {
        urls
            .filter { Self.playableExtensions.contains($0.pathExtension.lowercased()) }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                return Recording(url: url,
                                 date: values?.contentModificationDate ?? .distantPast,
                                 sizeBytes: Int64(values?.fileSize ?? 0),
                                 clips: SessionClipStore.load(for: url).sorted { $0.startMs < $1.startMs })
            }
            .sorted { $0.date > $1.date }
    }

    // MARK: Bits

    private var spaceLevel: SessionFolders.SpaceLevel {
        freeBytes.map(SessionFolders.spaceLevel(freeBytes:)) ?? .ok
    }

    /// Amber for "plan ahead", red for "this class may not fit". Semantic system
    /// colours rather than Brand.net: this is about the disk, not about
    /// anything leaving the Mac, and amber here would claim that it was.
    private var spaceColor: Color { spaceLevel == .critical ? .red : .orange }

    private var spaceWarning: (text: String, color: Color)? {
        guard spaceLevel != .ok, let freeBytes else { return nil }
        let free = ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file)
        return (spaceLevel == .critical
                    ? "Only \(free) left \u{2014} that may not fit a full meeting. Move or delete a few recordings before your next session."
                    : "\(free) left \u{2014} room for about two more meetings.",
                spaceColor)
    }

    /// "~/Documents/Greenroom · 12 GB used · 38 GB free".
    private var storageSummary: String {
        let path = SessionFolders.recordingsDirectory.path
            .replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let used = ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
        guard let freeBytes else { return "\(path) \u{00B7} \(used) used" }
        let free = ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file)
        return "\(path) \u{00B7} \(used) used \u{00B7} \(free) free"
    }

    static func offsetLabel(_ milliseconds: Int) -> String {
        let total = milliseconds / 1000
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    /// AppKit's AVPlayerView wrapped for SwiftUI - deliberately NOT the SwiftUI
    /// VideoPlayer. That type (the _AVKit_SwiftUI overlay) crashed this app at
    /// generic-metadata instantiation the moment a recording was selected (swift
    /// getSuperclassMetadata fatalError, confirmed in three crash reports) - most
    /// plausibly one of the ~80 embedded Zoom SDK libraries shadowing something
    /// the overlay's metadata resolution needs. AVPlayerView is a plain ObjC
    /// class and sidesteps that machinery entirely.
    private struct PlayerView: NSViewRepresentable {
        let player: AVPlayer
        /// R63.6: the take's chat and reactions, drawn over the picture at the playhead (nil: they are in the picture, or none).
        var overlay: OverlayBurnIn?

        /// A plain clipping host with no intrinsic size. The AVPlayerView sits
        /// inside it, resized with it, so the movie's own pixel size can never
        /// reach SwiftUI's layout: it made the stage far taller than its column
        /// and pushed the marks lane and status strip off the page.
        final class Host: NSView {
            let playerView = AVPlayerView()
            /// R63.6: the overlay drawn by `OverlayDrawing`, the program's own code, at the playhead; clicks go through it.
            private let overlayView = PassThroughView()
            private var still: OverlayBurnIn.Still?
            private var overlayValue: OverlayBurnIn?
            private var observer: Any?
            private weak var observed: AVPlayer?
            final class PassThroughView: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
            override var intrinsicContentSize: NSSize {
                NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
            }
            override init(frame: NSRect) {
                super.init(frame: frame)
                wantsLayer = true
                layer?.masksToBounds = true
                playerView.controlsStyle = .none
                playerView.videoGravity = .resizeAspect
                playerView.translatesAutoresizingMaskIntoConstraints = true
                playerView.autoresizingMask = [.width, .height]
                playerView.frame = bounds
                addSubview(playerView)
                overlayView.wantsLayer = true
                overlayView.layer?.contentsGravity = .resizeAspect
                addSubview(overlayView)
            }
            deinit { if let observer, let observed { observed.removeTimeObserver(observer) } }

            /// Follows the player (30 times a second while it moves) and the overlay to draw.
            func follow(_ player: AVPlayer, overlay: OverlayBurnIn?) {
                if observed !== player {
                    if let observer, let observed { observed.removeTimeObserver(observer) }
                    observed = player
                    observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] _ in
                        self?.refreshOverlay()
                    }
                }
                if overlay != overlayValue {
                    overlayValue = overlay
                    still = overlay?.still()
                    still?.whenLoaded { [weak self] in self?.refreshOverlay() }
                    refreshOverlay()
                }
            }

            private func refreshOverlay() {
                guard let still, let player = observed else { overlayView.layer?.contents = nil; return }
                overlayView.frame = playerView.videoBounds.isEmpty ? bounds : playerView.videoBounds
                overlayView.layer?.contents = still.image(at: max(0, player.currentTime().seconds), width: 960)
            }
            @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
            override func layout() {
                super.layout()
                playerView.frame = bounds
            }
        }

        func makeNSView(context: Context) -> Host {
            let host = Host(frame: .zero)
            host.playerView.player = player
            host.follow(player, overlay: overlay)
            return host
        }

        func updateNSView(_ view: Host, context: Context) {
            if view.playerView.player !== player { view.playerView.player = player }
            view.follow(player, overlay: overlay)
        }

        /// Take whatever the column offers, never the video's own size: the
        /// view's intrinsic size is the movie's pixels, which made the stage
        /// far taller than its column and pushed the lane and strip off.
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Host, context: Context) -> CGSize? {
            func finite(_ v: CGFloat?, _ fallback: CGFloat) -> CGFloat {
                guard let v, v.isFinite else { return fallback }
                return v
            }
            return CGSize(width: finite(proposal.width, 480), height: finite(proposal.height, 270))
        }
    }
}

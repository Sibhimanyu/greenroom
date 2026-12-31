//
//  RoomsRoot.swift
//  Greenroom Rooms
//
//  The main window's root with the rooms switch on (RoomsSurface): the live rooms, and what the old root did
//  besides drawing (ContentView, HomeView).
//

import AppKit
import CoreImage
import SwiftUI

struct RoomsRoot: View {
    @EnvironmentObject private var coordinator: CoordinatorController

    init() {
        // The opening moves in the app; renders draw the settled page.
        RoomsOpening.shared.animates = true
    }

    var body: some View {
        // Equatable: what the engine publishes stops here (`RoomsFollow`).
        RoomsWindow(coordinator: coordinator, store: LiveRoomStore.shared(coordinator)).equatable()
    }
}

private struct RoomsWindow: View, Equatable {
    /// Held, not observed: `engine` follows what is read here.
    let coordinator: CoordinatorController
    @ObservedObject var store: LiveRoomStore
    @StateObject private var engine: RoomsFollow<RoomsEngineShown<CoordinatorController.MainPage>>
    @ObservedObject private var sessionLibrary = SessionLibrary.shared
    @ObservedObject private var account = AccountStore.shared
    #if DEBUG
    /// A debug tour asked for a sample screen.
    @State private var sample: SampleRoomStore?
    #endif

    init(coordinator: CoordinatorController, store: LiveRoomStore) {
        self.coordinator = coordinator
        self.store = store
        _engine = StateObject(wrappedValue: Self.follow(coordinator))
    }

    /// The store is the coordinator's one.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.coordinator === b.coordinator }

    private static func follow(_ coordinator: CoordinatorController)
        -> RoomsFollow<RoomsEngineShown<CoordinatorController.MainPage>> {
        let thumbnails = SessionThumbnails.shared
        let changes = coordinator.objectWillChange.map { _ in () }
            .merge(with: thumbnails.$durations.map { _ in () })
        return RoomsFollow(changes.eraseToAnyPublisher()) {
            RoomsEngineShown(roomIsOpen: coordinator.roomIsOpen, showOnboarding: coordinator.showOnboarding,
                             page: coordinator.mainPage, isRecording: coordinator.isRecording,
                             isSaving: coordinator.isSavingRecording, takeBusy: coordinator.takeBusy,
                             countingDown: coordinator.recordingCountdown != nil,
                             sessionPath: coordinator.sessionFolder?.path, uploading: coordinator.isUploadingToYouTube,
                             unreadable: thumbnails.durations.values.filter { $0 == 0 }.count)
        }
    }

    var body: some View {
        RoomsFirstRunHost(coordinator: coordinator, store: store, engine: engine) { content }
            .environment(\.roomsPerson, personName)
            .environment(\.roomsEmail, email)
            .modifier(RoomUploadHost())
            .environment(\.roomsRoomIsOpen, engine.value.roomIsOpen)
            .modifier(RoomCardsHost(cards: RoomCardBeside.of(store)))
            // A followed value changed: the lists the store reads from the engine as they are drawn are drawn again.
            .onChange(of: engine.value) { _, _ in store.objectWillChange.send() }
            .frame(minWidth: RoomsLayout.smallestWindow.width, minHeight: RoomsLayout.smallestWindow.height)
            .background(RoomsWindowChrome(startsOnMain: true))
            // Frost while you share your screen.
            .background(RoomFrostAnchor())
            .environment(\.roomsFrostable, true)
            .modifier(RoomShortcutHints(front: true))
            .roomsWindowStyle()
            .roomsPhonePairing(isPresented: $store.phonePairing, coordinator: coordinator)
            .task { SessionLibrary.shared.accountReady() }
            // A notification or a menu asked for a session's page: the Watch page stands for it here.
            .onChange(of: engine.value.page, initial: true) { _, page in
                switch page {
                case .home, .stageConsole: return
                case .sessions, .detail, .report, .editor:
                    store.showFromOutside(page)
                    coordinator.mainPage = coordinator.stageSessionUp ? .stageConsole : .home
                }
            }
            .onAppear {
                RoomEditLive.install()
                // An own layout\u{2019}s picture part, for the program and for a take put together again.
                let pictures = RoomPictureStore(appData: AppIdentity.supportFolder)
                ShotDrawing.roomPicture = { pictures.url(forKey: $0).flatMap { CIImage(contentsOf: $0) } }
                // The layout editor with no room open draws the same examples.
                RoomLayoutSample.example = RoomExamples.picture(of:)
                SessionNotes.shared.attach(coordinator)
                #if DEBUG
                RoomsOldUIWatcher.start()
                #endif
            }
            // After the first page is up (`RoomStartOrder`): the account\u{2019}s keys on the next turn, the call client
            // once the opening has settled. A press that needs either asks for it itself.
            .task {
                coordinator.loadSecretsIfNeeded()
                try? await Task.sleep(for: RoomStartOrder.callClient)
                guard !Task.isCancelled else { return }
                coordinator.warmUpForStart()
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .debugTourRooms)) { note in
                guard let name = note.object as? String, !coordinator.roomIsOpen else { return }
                let next = sample ?? SampleRoomStore()
                next.show(name)
                sample = next
            }
            #endif
    }

    private var email: String? {
        if case .signedIn(let profile) = account.state { return profile.email }
        return nil
    }

    /// The signed-in account's name, else the Mac user's, else none.
    private var personName: String? {
        if case .signedIn(let profile) = account.state, let name = AccountRules.hostName(profile), !name.contains("@") {
            return name
        }
        let name = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if let sample {
            RoomsScreen(store: sample).ignoresSafeArea()
        } else {
            live
        }
        #else
        live
        #endif
    }

    private var live: some View {
        RoomsScreen(store: store, showSettings: { store.showSettings() },
                    settings: { AnyView(LiveRoomsSettingsPage(coordinator: coordinator, store: store)) },
                    picture: { model in
                        // Your view stays Auto whatever the recording is set to; the Recording panel asks for the recorded one.
                        return AnyView(LiveRoomPicture(coordinator: coordinator, mine: !model.recordedPicture,
                                                callVideo: model.callVideo,
                                                someoneShares: model.someoneShares, marks: true))
                    },
                    draftCanvas: { AnyView(LiveRoomDraftPicture(coordinator: coordinator)) })
            .environment(\.roomsNextPicture, LiveRoomNextPicture.handed(coordinator))
            .roomsOpeningOverlay()
            // A turn later: the first page has been drawn.
            .onAppear {
                StartSteps.shared.reach("page")
                DispatchQueue.main.async { store.drewFirstPage() }
            }
            // The page's own 68-point bar is the title bar.
            .ignoresSafeArea()
    }
}

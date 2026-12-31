//
//  AppDelegate.swift
//  Greenroom
//
//  Termination hygiene. Two confirmed-by-experience jobs:
//   1. applicationShouldTerminate: leave any live Zoom SDK meeting BEFORE
//      AppKit's quit machinery runs - otherwise the SDK could raise a
//      leave-confirmation modal mid-quit (possibly one the ghost-window
//      hiding had made invisible), and the app would hang until force
//      quit.
//   2. applicationWillTerminate: shut the Zoom SDK down in order, then exit
//      without running its destructors. By then the recording is finished and
//      the cameras and screen capture are stopped (windDownForQuit).
//
import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Secrets: read the Keychain item once and finish the one-time move
        // out of UserDefaults (it runs earlier if something asks first).
        SecretStore.prepare()
        #if DEBUG
        // Crash hunt (2026-12-15): SwiftUI `_printChanges()` in the Home views writes to stdout; keep it in a file so the
        // lines just before a layout-loop crash say which state looped. Debug builds only; remove when found.
        let path = AppIdentity.logURL("body-changes.log").path
        if freopen(path, "w", stdout) != nil { setvbuf(stdout, nil, _IOLBF, 0) }
        #endif
    }

    /// System-wide shortcuts (see HotkeyManager and ShortcutRuntime - they work
    /// while OTHER apps are focused, which is the whole point mid-class).
    /// Greenroom lives in the menu bar: closing the main window (or a meeting
    /// ending) must not quit it. The SwiftUI MenuBarExtra used to imply this;
    /// the AppKit status item does not, so it is said here.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A click on anything that is not text lets go of a text field.
        FieldFocusRelease.install()
        // Find whisper once, off the main thread, before any view asks.
        // See ScreenroomWhisper.resolvedBinary for why a view must never be
        // the first to ask.
        DispatchQueue.global(qos: .utility).async { _ = ScreenroomWhisper.resolvedBinary }
        // A take that never ended (a crash, a force-quit, a power cut) is finished before anything records
        // (docs/specs/crash-safe-recording.md R11). Off the main thread; does nothing when all is well.
        Task.detached(priority: .utility) {
            var recovered = false
            for root in SessionFolders.roots(rooms: RoomsSurface.isOn) {
                if !(await CrashRecovery.run(root: root, log: { CoordinatorController.sessionLog($0) })).isEmpty { recovered = true }
            }
            // The rooms' lists may have been read before the marks were written.
            if RoomsSurface.isOn && recovered {
                await MainActor.run { NotificationCenter.default.post(name: .roomRecoveryEnded, object: nil) }
            }
        }
        MainActor.assumeIsolated {
            // Live email suggestions in every email box (PeopleField): this account's directory, its own address, and the connect row.
            PeopleFieldHooks.directory = DirectoryClient.shared
            PeopleFieldHooks.ownEmail = { AccountStore.shared.profile?.email }
            PeopleFieldHooks.connect = { ShareController.shared.connectWorkDrive() }
            Task { await ProfilePhotoStore.shared.refreshSession() }   // is a Zoho sign-in for colleague photos already there?
            AccountChangeFeed.shared.start()   // one stream says which list moved; the lists re-read on it (one-truth 3b)
            // Rooms has no scheduling, so nothing reads plans or says one starts in 10 minutes.
            if !RoomsSurface.isOn { CrewPlanWatch.shared.start() }
            // The Sessions page opens on this, so its window can grow without
            // waiting on a walk of the recordings folder.
            if !RoomsSurface.isOn { RecordingsView.prewarm() }   // Rooms has no such page
            // A share upload that was running when the app quit carries on (docs/specs/workdrive-sharing.md W22).
            JobCenter.shared.install()
            ShareController.resumeIfNeeded()
            PendingCloses.resume()   // an End session the service has not confirmed yet (live safety LS7)
            if RoomsSurface.isOn { RoomKeyCommands.install() }
            if RoomsSurface.isOn { RoomLeftovers.shared.launched() }   // a room the Mac died with (day 27)
            // What each key does, and its default, is in ShortcutModel; the
            // bindings are Settings -> Shortcuts. ShortcutRuntime registers them
            // and keeps them registered as they change.
            ShortcutRuntime.shared.start()
            // The menu bar icon: AppKit, not MenuBarExtra (Spaces). Held by itself.
            MenuBarStatusItem.install()
            // R39: a saved "Phone over wifi" Camera 2 listens from launch, so the phone can connect beforehand.
            DispatchQueue.main.async { MainActor.assumeIsolated { CoordinatorController.shared?.syncWifiCamera() } }
            #if DEBUG
            DebugTour.start()
            ZoomMarketplaceProbe.startIfRequested()
            ZoomDomDump.startCommandsIfRequested()
            if let url = ZoomDomDump.startURL { DispatchQueue.main.async { ZoomMarketplaceWindow.shared.show(url: url, guideWindow: nil) } }
            #endif
        }
    }

    /// A Dock click while a class is live brings the class forward: the meeting
    /// window, or the control bar if it is shrunk. Returning false stops AppKit
    /// also opening the main window over it. With nothing live, the usual
    /// reopen (the main window) applies.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            guard let coordinator = CoordinatorController.shared else { return true }
            // A room left running is only its small bar: the Dock opens it.
            if RoomsSurface.isOn, LiveRoomStore.shared(coordinator).openLeftRoom() { return false }
            return !coordinator.bringLiveSessionForward()
        }
    }

    /// <scheme>://zoom/..., ://session and ://room, with this build's scheme (`AppIdentity.linkScheme`). The website's
    /// sign-in pages say greenroom://, which a development build only catches in the sign-in window (ZoomUserAuth).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.scheme?.lowercased() == AppIdentity.linkScheme {
                // greenroom://oauth/zoho is the Zoho sign-in coming back; the sign-in session reads it itself.
                if url.host?.lowercased() == "oauth" { continue }
                // <scheme>://room?id=<ROOM>: the web's "Open Greenroom". The room is marked, not opened.
                if RoomsSurface.isOn, let room = RoomCardSync.roomID(from: url, scheme: AppIdentity.linkScheme) {
                    NSApp.activate(ignoringOtherApps: true)
                    Self.showRoom(room)
                    continue
                }
                // The same link in Rooms: the recording itself opens (`RoomSessionsAccount`).
                if RoomsSurface.isOn, let id = SessionLinkRules.sessionID(from: url) {
                    NSApp.activate(ignoringOtherApps: true)
                    Self.openRecording(id)
                    continue
                }
                // greenroom://session?id=<library session id>: the web page's "Edit in Greenroom" (W155). The id waits in the share
                // controller; the Sessions page opens it once the sign-in and the library are there (or says why it cannot).
                if url.host?.lowercased() == "session" {
                    if let id = SessionLinkRules.sessionID(from: url) {
                        ShareController.shared.pendingLibraryOpen = id
                        NSApp.activate(ignoringOtherApps: true)
                        Self.showSessionsPage(then: id)
                    }
                    continue
                }
                CoordinatorController.shared?.handleZoomURL(url)
            }
        }
    }

    @MainActor private static func openRecording(_ id: String, tries: Int = 50) {
        if let coordinator = CoordinatorController.shared {
            LiveRoomStore.shared(coordinator).openLibrary(id)
        } else if tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { openRecording(id, tries: tries - 1) }
        }
    }

    /// As below: on a cold launch the coordinator is waited for.
    @MainActor private static func showRoom(_ id: UUID, tries: Int = 50) {
        if let coordinator = CoordinatorController.shared {
            RoomCardBeside.of(LiveRoomStore.shared(coordinator)).show(id)
        } else if tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { showRoom(id, tries: tries - 1) }
        }
    }

    /// A cold launch hands the link over before the coordinator exists: wait for it (up to ~5 s) rather than dropping the link.
    @MainActor private static func showSessionsPage(then id: String) {
        if let coordinator = CoordinatorController.shared {
            coordinator.mainPage = .sessions
            NotificationCenter.default.post(name: .openLibrarySession, object: id)
            return
        }
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let coordinator = CoordinatorController.shared {
                    coordinator.mainPage = .sessions
                    NotificationCenter.default.post(name: .openLibrarySession, object: id)
                    return
                }
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            // Jobs that are still running die with the app (cloud uploads resume): ask first (editor-redesign R95, background-jobs). A system
            // logout or restart gets no question.
            let quitReason = NSAppleEventManager.shared().currentAppleEvent?
                .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
            var savingEditor: EditorViewModel?
            var workSaid = false
            // R158: the open take's draft is written before anything else happens. A logout is never held up by a failure.
            if let editor = EditorViewModel.current, !editor.saveEditDocument(), !LiveExit.isSystemEnd(quitReason: quitReason) {
                let alert = NSAlert()
                alert.messageText = "Your latest edit could not be saved"
                alert.informativeText = "Check that the drive is connected and has room. If you quit now, the last changes are lost."
                alert.addButton(withTitle: "Keep Editing").roomsKind = .wayOut
                alert.addButton(withTitle: "Quit Anyway").roomsKind = .destructive
                if alert.runRoomsModal() == .alertFirstButtonReturn { return .terminateCancel }
            }
            if !LiveExit.isSystemEnd(quitReason: quitReason) {
                // Every job still running (an export, an upload) is one question: "2 jobs still running. Quit anyway?"
                // Rooms: what the editor is making goes into the same question.
                let work = RoomsSurface.isOn ? RoomEditModel.quitLoses : nil
                workSaid = work != nil && JobCenter.shared.quitCount > 0
                guard JobCenter.shared.confirmQuit(systemEnding: false, also: work) else { return .terminateCancel }
                if let editor = EditorViewModel.current, editor.isExporting { savingEditor = editor }
            }
            guard let coordinator = CoordinatorController.shared else { savingEditor?.abandonSaveForQuit(); return .terminateNow }
            // Before prepareForTermination, not after: that begins tearing the
            // session down, so asking afterwards would be asking about something
            // already half-ended.
            // Logout, shutdown and restart arrive as a quit Apple event whose reason
            // says so: those end cleanly and save, with no question.
            let reason = NSAppleEventManager.shared().currentAppleEvent?
                .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
            let systemEnding = LiveExit.isSystemEnd(quitReason: reason)
            guard coordinator.confirmQuitWhileLive(systemEnding: systemEnding, workSaid: workSaid) else { return .terminateCancel }
            savingEditor?.abandonSaveForQuit()
            coordinator.prepareForTermination()
            // A recording gets a graceful, WAITED-FOR finish before this
            // process exits, and the cameras and screen capture are stopped,
            // so no file is cut short and no camera light is left on.
            Task { @MainActor in
                await coordinator.windDownForQuit()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            CoordinatorController.shared?.zoomChatClient.shutdown()
        }
        // A reopen asked for by the setup guide (Screen Recording): the helper waits for this exit.
        AppReopen.launchIfRequested()
        // Belt and braces on top of the SDK shutdown above: whatever
        // teardown the Zoom SDK's ~80 dylibs still run at process exit
        // SEGV'd reliably (zVideoUIBridge/viper destructors - see the
        // crash reports), putting a "Greenroom quit unexpectedly" dialog
        // on EVERY quit of an SDK-touched session. By this point the
        // meeting is left, the SDK is uninited and the recording is finished -
        // there is nothing left worth crashing over. _exit skips the
        // remaining static destructors outright.
        _exit(0)
    }
}

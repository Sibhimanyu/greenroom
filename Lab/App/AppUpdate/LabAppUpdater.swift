//
//  LabAppUpdater.swift
//
//  Sparkle for the Lab app (LW13), all its own: the feed and public key in Lab/App/Info.plist, never Greenroom's. Sparkle's
//  windows are not used: this is its user driver, and what it would show is `LabAppUpdateModel`'s card. As in Greenroom
//  (App/UpdateGate.swift), a check Sparkle starts by itself is refused while anything is on; here a restart is too.
//
import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor
final class LabAppUpdater: NSObject, LabAppUpdateActions {
    static let shared = LabAppUpdater()

    let model: LabAppUpdateModel
    private var updater: SPUUpdater?
    private var isBusy: () -> Bool = { false }
    private var bag = Set<AnyCancellable>()
    private var started = false

    // What Sparkle is waiting to hear.
    private var found: ((SPUUserUpdateChoice) -> Void)?
    private var ready: ((SPUUserUpdateChoice) -> Void)?
    private var relaunch: (() -> Void)?
    private var cancel: (() -> Void)?
    private var version = ""
    /// "Update and restart" was pressed: what follows needs no second press, unless something started meanwhile.
    private var wanted = false
    private var expected: UInt64 = 0
    private var received: UInt64 = 0

    override private init() {
        #if DEBUG
        let debug = true
        #else
        let debug = false
        #endif
        let on = !LabAppDelegate.underTest && LabAppUpdateRules.on(
            debug: debug, bundlePath: Bundle.main.bundlePath,
            publicKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)
        model = LabAppUpdateModel(updatesOn: on)
        super.init()
        model.actions = self
    }

    var on: Bool { model.updatesOn }

    /// Once, with the app's model, from the main window.
    func start(_ app: LabModel) {
        guard !started else { return }
        started = true
        isBusy = { [weak app] in
            guard let app else { return false }
            return LabAppUpdateRules.busy(
                recording: app.fleet.state != .idle,
                session: !app.fleet.openWindows.isEmpty || app.laptops.rows.contains { $0.phase != .idle },
                upload: app.cloud.uploads.active != nil)
        }
        // Each publishes before it changes, so look on the next turn.
        for changes in [app.fleet.objectWillChange, app.fleet.take.objectWillChange, app.laptops.objectWillChange, app.cloud.uploads.objectWillChange] {
            changes.sink { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.look() } } }.store(in: &bag)
        }
        NotificationCenter.default.publisher(for: LabService.updateRequired)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.model.refused() } }
            .store(in: &bag)
        look()
        guard on else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try updater.start(); self.updater = updater } catch { LabLog.log("updates could not start: \((error as NSError).code)") }
    }

    private func look() {
        let now = isBusy()
        if model.busy != now { model.busy = now }
    }

    /// "Check for Updates…".
    func check() {
        look()
        guard !model.busy, let updater else { return }
        model.askedAgain()
        // An update already waiting is shown again; Sparkle starts no second check over it.
        if ready != nil || relaunch != nil { model.step = .ready(version: version); return }
        if updater.canCheckForUpdates { updater.checkForUpdates() }
    }

    // MARK: The card's buttons

    func update() {
        look()
        guard !model.busy else { return }
        wanted = true
        if let install = relaunch {
            relaunch = nil
            model.step = .installing
            install()
        } else if let reply = ready {
            ready = nil
            model.step = .installing
            reply(.install)
        } else if let reply = found {
            found = nil
            model.step = .downloading(nil)
            reply(.install)
        } else if let updater, updater.canCheckForUpdates {
            updater.checkForUpdates()
        }
    }

    func putOff() {
        wanted = false
        if let reply = found { found = nil; reply(.dismiss) }
        if let reply = ready { ready = nil; reply(.dismiss) }   // Sparkle installs it when Lab is next quit
        if let stop = cancel { cancel = nil; stop() }
    }

    private func part() -> Double? { expected > 0 ? Double(received) / Double(expected) : nil }
}

// MARK: - Sparkle's user driver

extension LabAppUpdater: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancel = cancellation
        model.step = .checking
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancel = nil
        version = appcastItem.displayVersionString
        found = reply
        model.step = .found(version: version, notes: LabAppUpdateRules.notes(appcastItem.itemDescription))
        look()
        if wanted { update() }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}   // the feed carries them
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        cancel = nil; wanted = false
        model.step = .upToDate
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        cancel = nil; wanted = false
        LabLog.log("update failed: \((error as NSError).code)")
        model.step = .failed
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancel = cancellation
        expected = 0; received = 0
        model.step = .downloading(nil)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { expected = expectedContentLength }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        model.step = .downloading(part())
    }

    func showDownloadDidStartExtractingUpdate() {
        cancel = nil
        model.step = .preparing(nil)
    }

    func showExtractionReceivedProgress(_ progress: Double) { model.step = .preparing(progress) }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        ready = reply
        look()
        model.step = .ready(version: version)
        // Pressed before the download and nothing has started since: go on. Else it is offered again when all is quiet.
        if wanted, !model.busy { update() } else { wanted = false }
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        model.step = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        model.step = .none
        acknowledgement()
    }

    func showUpdateInFocus() {}

    func dismissUpdateInstallation() {
        found = nil; ready = nil; cancel = nil; wanted = false
        // "Up to date" and "did not work" stay until read.
        if model.step != .upToDate, model.step != .failed { model.step = .none }
    }
}

// MARK: - Sparkle's delegate

extension LabAppUpdater: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck != .updates else { return }   // asked for; the card still waits
        let busy = MainActor.assumeIsolated { look(); return model.busy }
        guard busy else { return }
        throw NSError(domain: "GreenroomLab", code: 30, userInfo: [NSLocalizedDescriptionKey: "No check during a session, a recording or an upload."])
    }

    nonisolated func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated {
            look()
            guard model.busy else { return false }
            relaunch = installHandler
            wanted = false
            model.step = .ready(version: version)
            return true
        }
    }
}

// MARK: - In the window and the menu

extension View {
    /// The update card, at the top right of the main window.
    func labAppUpdate(_ app: LabModel) -> some View {
        overlay(alignment: .topTrailing) {
            LabAppUpdateHost(model: LabAppUpdater.shared.model).padding(.top, LabSpace.topBar + 8).padding(.trailing, 20)
        }
        .onAppear { LabAppUpdater.shared.start(app) }
    }
}

private struct LabAppUpdateHost: View {
    @ObservedObject var model: LabAppUpdateModel

    var body: some View {
        if let content = model.card {
            LabAppUpdateCard(content: content, primary: model.pressPrimary, secondary: model.pressSecondary)
        }
    }
}

/// "Check for Updates…" in the app menu; not there in a copy that never looks.
struct LabAppUpdateCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabAppUpdateModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if model.updatesOn {
                Button("Check for Updates\u{2026}") { openWindow(id: LabModel.mainWindowID); LabAppUpdater.shared.check() }
                    .disabled(model.busy)
            }
        }
    }
}

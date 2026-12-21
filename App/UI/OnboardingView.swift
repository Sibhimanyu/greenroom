//
//  OnboardingView.swift
//  Greenroom
//
//  First-launch setup wizard - walks a fresh user through everything the
//  READMEs know the hard way: credentials (via the settings-file import
//  fast path) and the permission prompts macOS will throw at them. Nothing
//  needs installing: Greenroom makes the picture and runs the meeting
//  itself. Detects live state wherever possible (credentials present,
//  Accessibility granted, each permission proven live) instead of just
//  instructing. Reopenable anytime from the main window's ? button.
//
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

struct OnboardingView: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @State private var step: SetupPage = .welcome
    @State private var refreshTick = 0 // bumped by a timer so detected state stays live
    @State private var importStatus = ""
    @State private var importStatusIsError = false
    /// A deep link into the YouTube step, handed to `YouTubeGuideStep`, which clears it.
    @State private var youtubeJump: YouTubeGuideSpot?
    /// The permission step to open on (from a fix or a relaunch), read once when the permissions page is built.
    @State private var permissionStart: SetupPermission?
    /// A deep link into the Zoom step, handed to `ZoomGuideStep`, which clears it.
    @State private var zoomJump: ZoomGuideSpot?
    /// Connectors the person skipped on the Connect step (only this open guide remembers it).
    @State private var skippedConnectors: Set<ConnectionsRules.Service> = []
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var share = ShareController.shared

    private enum SetupPage: Int, CaseIterable, Identifiable {
        case welcome, account, connect, zoom, layout, permissions, youtube, cues, ready
        var id: Self { self }
        var title: String {
            switch self {
            case .welcome: "Welcome"
            case .account: "Sign in"
            case .connect: "Connect"
            case .zoom: "Zoom"
            case .layout: "Workspace"
            case .permissions: "Permissions"
            case .youtube: "YouTube"
            case .cues: "Cues"
            case .ready: "Finish"
            }
        }
        var section: String {
            switch self {
            case .welcome: "Getting started"
            case .account, .connect: "Your accounts"
            case .zoom, .layout, .permissions: "The basics"
            case .youtube, .cues: "Optional features"
            case .ready: "Your setup"
            }
        }
        var nextTitle: String {
            switch self {
            case .welcome: SettingsTabs.buildHasAccount ? "Sign in to Greenroom" : "Connect your services"
            case .account: "Connect your services"
            case .connect: "Set up Zoom"
            case .zoom: "Set up your meeting"
            case .layout: "Check permissions"
            case .permissions: "Explore optional features"
            case .youtube, .cues: "Continue"
            case .ready: "Open Greenroom"
            }
        }
        var isOptional: Bool { self == .youtube || self == .cues }
    }

    /// The steps in order. The Sign in step exists where the build has an Account tab (`SettingsTabs.buildHasAccount`).
    private static let pages: [SetupPage] = SetupPage.allCases.filter { $0 != .account || SettingsTabs.buildHasAccount }
    private func page(before p: SetupPage) -> SetupPage? { Self.pages.firstIndex(of: p).flatMap { $0 > 0 ? Self.pages[$0 - 1] : nil } }
    private func page(after p: SetupPage) -> SetupPage? { Self.pages.firstIndex(of: p).flatMap { $0 + 1 < Self.pages.count ? Self.pages[$0 + 1] : nil } }
    private func number(_ p: SetupPage) -> Int { (Self.pages.firstIndex(of: p) ?? 0) + 1 }

    private var chatConfigured: Bool {
        !coordinator.sdkClientID.isEmpty && !coordinator.sdkClientSecret.isEmpty
    }
    private var hostingConfigured: Bool {
        !coordinator.s2sAccountID.isEmpty && !coordinator.s2sClientID.isEmpty && !coordinator.s2sClientSecret.isEmpty
    }
    private var zoomCredentials: [String] {
        [coordinator.sdkClientID, coordinator.sdkClientSecret,
         coordinator.s2sAccountID, coordinator.s2sClientID, coordinator.s2sClientSecret]
    }
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image("LogoMark")
                    .resizable().scaledToFit().frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set up Greenroom").font(.headline)
                    Text("\(step.section) · \(number(step)) of \(Self.pages.count)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close setup", systemImage: "xmark") { coordinator.completeOnboarding() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close now. Your changes are saved; reopen with the ? button.")
            }
            .padding(20)
            Divider()

            // Read the polling tick so external install/permission changes redraw this page.
            let _ = refreshTick
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(24)

            Divider()
            footer.padding(16)
        }
        .frame(width: 680, height: 700)
        .onReceive(timer) { _ in refreshTick += 1 }
        .onAppear { coordinator.loadSecretsIfNeeded() }
        .onChange(of: zoomCredentials) { _, _ in
            setupChecker.credentialsChanged()
            coordinator.zoomAssist.credentialsChanged()
        }
        .onAppear { goToGuideSpot() }
        .onChange(of: coordinator.zoomGuideSpot) { _, _ in goToGuideSpot() }
        .onAppear { goToYouTubeSpot(); goToPermissionSpot() }
        .onChange(of: coordinator.setupGuideSpot) { _, _ in goToPermissionSpot() }
        .onChange(of: coordinator.youtubeGuideSpot) { _, _ in goToYouTubeSpot() }
        .sheet(isPresented: showZoomChecks) { zoomCheckPanel }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: welcomeStep
        case .account: accountStep
        case .connect: connectStep
        case .zoom: credentialsStep
        case .layout: setupStep
        case .permissions: permissionsStep
        case .youtube: youtubeStep
        case .cues: cuesStep
        case .ready: readyStep
        }
    }

    // MARK: Steps

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            stepHeader("A calmer start to every meeting", "Set up your camera, meeting and workspace once. Greenroom brings them together when you press Start.")
            VStack(alignment: .leading, spacing: 20) {
                guideRow("1", "Connect your services", "Sign in to Greenroom if you like, then connect Zoom, YouTube and WorkDrive.")
                guideRow("2", "Make it yours", "Choose your working app, camera shape and permissions.")
                guideRow("3", "Add what you need", "Live suggestions are optional.")
            }
            Divider()
            Label("Your changes save as you go.", systemImage: "checkmark.circle")
                .font(.callout.weight(.medium))
            Text("Close whenever you like. Reopen with the ? button, or click any step below to jump straight there.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Sign in and Connect (docs/specs/connections-ux.md)

    private var accountStep: some View {
        let signingIn: Bool = { if case .signingIn = account.state { return true }; return false }()
        let code: String = { if case .signingIn(let c) = account.state { return c }; return "" }()
        return AccountGuideStep(profileName: account.profile?.name, profileEmail: account.profile?.email,
                                signingIn: signingIn, code: code, problem: account.problem,
                                onSignIn: { account.signIn() }, onCancel: { account.cancel() }, onSignOut: { account.signOut() })
            .id(SetupPage.account)
    }

    private var connectFacts: ConnectionsRules.GuideFacts {
        let channels = coordinator.youtubeStore.signedIn ? coordinator.youtubeChannels.filter { !$0.needsReconnect } : []
        var connecting = false
        if case .connecting = share.connection { connecting = true }
        return ConnectionsRules.GuideFacts(
            signedIn: account.isSignedIn, accountAvailable: SettingsTabs.buildHasAccount,
            zoomReady: coordinator.zoomRouteChoice.tone == .good, zoomLine: coordinator.zoomRouteChoice.status,
            youtubeChannels: channels.count, youtubeFirstName: channels.first?.name,
            workDriveReady: share.isConnected, workDriveConnecting: connecting, skipped: skippedConnectors)
    }

    private var connectStep: some View {
        ConnectGuideStep(
            cards: ConnectionsRules.guideCards(connectFacts),
            onPrimary: { service in
                switch service {
                case .zoom: coordinator.openZoomSetupGuide()
                case .youtube: coordinator.openYouTubeSetupGuide(at: .ownApp)
                case .workdrive: share.connectWorkDrive()
                }
            },
            onSkip: { skippedConnectors.insert($0) },
            onUndoSkip: { skippedConnectors.remove($0) })
        .task { if account.isSignedIn { await share.refreshConnection() } }
        .id(SetupPage.connect)
    }

    // "Check Zoom setup": the coordinator's one checker, shared with Settings -> Connections -> Zoom.
    private var setupChecker: ZoomSetupChecker { coordinator.zoomSetupChecker }
    private var isTesting: Bool { setupChecker.isRunning }
    private var testResults: [ZoomCheckLine] { setupChecker.lines }
    private var showZoomChecks: Binding<Bool> {
        Binding(get: { ZoomCheckSurface.guide.isShown(setupChecker.showingIn) },
                set: { if !$0, setupChecker.showingIn == .guide { setupChecker.showingIn = nil } })
    }
    private func runConnectionTest() { coordinator.checkZoomSetup() }

    /// A deep link ("Show me where", Settings' Set up / Edit setup, Home's
    /// pill): the Zoom step, which opens the asked part and scrolls to it.
    private func goToGuideSpot() {
        guard let spot = coordinator.zoomGuideSpot else { return }
        coordinator.zoomGuideSpot = nil
        step = .zoom
        // The step may not exist yet; it reads the spot when it appears.
        DispatchQueue.main.async { zoomJump = spot }
    }

    /// A fix or a relaunch asked for a permission step: the permissions page, on that step.
    private func goToPermissionSpot() {
        guard let spot = coordinator.setupGuideSpot else { return }
        coordinator.setupGuideSpot = nil
        permissionStart = spot
        step = .permissions
    }

    /// Settings -> Connections -> YouTube's "Set up… / Edit setup…": the YouTube step, own-app part open.
    private func goToYouTubeSpot() {
        guard let spot = coordinator.youtubeGuideSpot else { return }
        coordinator.youtubeGuideSpot = nil
        step = .youtube
        // The step may not exist yet; it reads the spot when it appears.
        DispatchQueue.main.async { youtubeJump = spot }
    }

    private var credentialsStep: some View {
        ZoomGuideStep(
            sdkClientID: $coordinator.sdkClientID,
            sdkClientSecret: $coordinator.sdkClientSecret,
            s2sAccountID: $coordinator.s2sAccountID,
            s2sClientID: $coordinator.s2sClientID,
            s2sClientSecret: $coordinator.s2sClientSecret,
            checkLines: testResults,
            isChecking: isTesting,
            checkDisabled: coordinator.phase.isInMeeting,
            signInComingSoon: ZoomSignInAvailability.isComingSoon,
            signIn: ZoomSignInAvailability.isComingSoon ? nil : AnyView(ZoomSignInSection.live(coordinator)),
            importStatus: importStatus,
            importFailed: importStatusIsError,
            jump: $zoomJump,
            assist: coordinator.zoomAssist.state,
            onOpenZoom: { url, part in coordinator.zoomAssist.open(url, part: part) },
            onStartOver: { coordinator.zoomAssist.startOver() },
            onUseDifferentApp: { coordinator.zoomAssist.useDifferentApp($0) },
            onRemove: { coordinator.zoomAssist.removeFromGreenroom($0) },
            onUndoRemoved: { coordinator.zoomAssist.undoRemoved($0) },
            onImport: { importSettingsFile() },
            onCheck: { setupChecker.showingIn = .guide; runConnectionTest() },
            onViewResults: { setupChecker.showingIn = .guide },
            setUp: coordinator.zoomAssist.setUpForMe,
            infoDefaults: coordinator.zoomAssist.formDefaults,
            onSetUpForMe: { coordinator.zoomAssist.beginSetUpForMe() },
            onStartSetUp: { coordinator.zoomAssist.startSetUpForMe($0, buildNew: $1) },
            onCancelSetUp: { coordinator.zoomAssist.cancelSetUpForMe() },
            onStopSetUp: { coordinator.zoomAssist.stopSetUpForMe() })
        .id(SetupPage.zoom)
    }

    /// The footer's plain note on the Zoom step while Zoom isn't connected yet.
    private var zoomFooterNote: String? {
        ZoomGuideFlowRules.flow(ZoomGuideFlowRules.facts(
            sdkFields: [coordinator.sdkClientID, coordinator.sdkClientSecret],
            s2sFields: [coordinator.s2sAccountID, coordinator.s2sClientID, coordinator.s2sClientSecret],
            lines: testResults, running: isTesting)).footerNote
    }

    private func credentialField(_ title: String, text: Binding<String>, secure: Bool = false) -> some View {
        LabeledContent(title) {
            Group {
                if secure { SecureField(title, text: text) }
                else { TextField(title, text: text) }
            }
            .labelsHidden()
            .textFieldStyle(.greenroom)
            .frame(maxWidth: 360)
        }
    }

    private var zoomCheckPanel: some View {
        ZoomCheckPanel(subject: "Zoom setup", lines: testResults, isRunning: isTesting,
                       footnote: ZoomSetupChecker.footnote,
                       againDisabled: coordinator.phase.isInMeeting, ids: coordinator.zoomCheckIDs,
                       onAgain: { runConnectionTest() }, onDone: { setupChecker.showingIn = nil },
                       onAction: { coordinator.performZoomCheckAction($0, kind: .ownApps) })
    }

    // MARK: "Your setup" - the choices that actually differ per person,
    // inline instead of discovered by wandering into Settings later. All
    // bound straight to the coordinator, so they persist immediately and
    // Settings shows the same values.


    private var setupMainSize: CGSize {
        DisplayResolver.mainDisplayScreen()?.visibleFrame.size ?? CGSize(width: 1440, height: 875)
    }

    private var chosenTemplate: LayoutTemplate? { coordinator.layoutLibrary.active }

    private var setupStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                stepHeader("How should a meeting start?", "Choose a workspace, how you appear on camera and whether to record. You can change these later in Settings.")

                // The same cards and thumbnails as Settings \u{2192} Workspaces. Picking one
                // is choosing it for Start: it writes the library's active layout.
                let thumbHeight = layoutThumbHeight(for: setupMainSize)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: layoutCardWidth + 12), spacing: 8, alignment: .top)],
                          alignment: .leading, spacing: 8) {
                    ForEach(coordinator.layoutLibrary.templates) { template in
                        OnboardingLayoutCard(title: template.starter == LayoutLibrary.leaveAlone ? WorkspaceSwitchRules.offValue : template.name, selected: coordinator.layoutLibrary.activeID == template.id,
                                             select: { chooseLayout(template.id) }) {
                            LayoutThumbnail(pieces: template.oneDisplay, aspect: layoutCardWidth / thumbHeight,
                                            look: LayoutPieceLook.thumbnail)
                        }
                    }
                }

                if let template = chosenTemplate {
                    if let appID = template.firstAppBundleID {
                        LabeledContent("Working app") {
                            AppPickerButton(
                                selectedID: appID,
                                fallbackName: AppCatalog.displayName(forBundleID: appID) ?? appID,
                                choose: { newID in
                                    var edited = template
                                    edited.replaceApp(appID, with: newID)
                                    coordinator.layoutLibrary.update(edited)
                                })
                        }
                        Text("Your reading, slides or notes open beside the meeting.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Fine-tune it in Settings \u{2192} Workspaces")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Greenroom opens and moves nothing. The meeting opens in its own window, and a small control bar floats at the bottom of the screen when that window is out of view.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()
                Text("When the meeting starts").font(.headline)
                Toggle("Record automatically", isOn: $coordinator.autoRecordOnStart)
            }
            .padding(.horizontal, 8)
        }
        .id(SetupPage.layout)
        .onAppear {
            LayoutIcons.reset()
            AppPickerCatalog.shared.refreshIfStale()
        }
    }

    private func chooseLayout(_ id: UUID?) {
        guard coordinator.layoutLibrary.activeID != id else { return }
        coordinator.layoutLibrary.select(id)
    }

    private var permissionsStep: some View {
        PermissionSetupView(
            model: PermissionSetupModel(browserBundleID: { [coordinator] in coordinator.browserBundleInUse },
                                        log: { [coordinator] in coordinator.log($0) },
                                        busy: { [coordinator] in coordinator.setupBusy },
                                        runningProof: { [coordinator] in coordinator.setupRunningProof($0) },
                                        micUID: { [coordinator] in coordinator.micDeviceUID }),
            start: permissionStart,
            inMeeting: coordinator.phase.isSessionUp,
            back: { step = .layout },
            finish: { step = .youtube })
        .id("permissions-" + (permissionStart?.rawValue ?? ""))
    }

    private var readyStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                stepHeader("Your setup, at a glance", "You can return to any step below. Everything you changed is already saved.")
                summaryRow("Zoom", detail: chatConfigured && hostingConfigured ? "Connection details saved" : "Connection details still needed", page: .zoom)
                if let failure = testResults.first(where: { $0.status == .failed }) {
                    Label(failure.detail, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red)
                }
                summaryRow("Connections", detail: connectionsSummary, page: .connect)
                summaryRow("Meeting workspace", detail: "\(WorkspaceSwitchRules.isOn(chosenTemplate) ? (chosenTemplate?.name ?? "") : WorkspaceSwitchRules.offValue)", page: .layout)
                summaryRow("Permissions", detail: permissionSummary, page: .permissions)
                Divider()
                Text("Your first meeting").font(.headline)
                Text("Choose New or My Meetings on the main screen, then press Start Meeting. To record without a meeting, choose Record.")
                Label("Greenroom sends its own picture into the meeting, so there is no camera to pick in Zoom.", systemImage: "web.camera")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Need a change later? Use Settings, or reopen this guide with the ? button.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
        }
        .id(SetupPage.ready)
    }

    private var connectionsSummary: String {
        ConnectionsRules.guideCards(connectFacts).map { c in
            "\(c.service.title): " + (c.skipped ? "skipped" : c.state.word.lowercased())
        }.joined(separator: " \u{00B7} ")
    }

    private var permissionSummary: String {
        let gaps = coordinator.setupGaps
        if gaps.isEmpty { return "Microphone, camera, screen and window arrangement are allowed" }
        return "Still needed: " + gaps.map { SetupStepRules.title($0) }.joined(separator: ", ")
    }

    private func summaryRow(_ title: String, detail: String, page: SetupPage) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Review") { step = page }
                .accessibilityLabel("Review \(title)")
        }
    }

    // MARK: YouTube (optional) - the same choice as Settings → Connections → YouTube, as
    // a guided step (YouTubeGuideStep), because someone who records wants to
    // know uploads can land on the channel before the first meeting.

    private var youtubeStep: some View {
        YouTubeGuideStep(
            clientID: $coordinator.youtubeClientID,
            clientSecret: $coordinator.youtubeClientSecret,
            uploadMode: $coordinator.youtubeUploadMode,
            madeForKids: $coordinator.youtubeMadeForKids,
            page: coordinator.youtubePage,
            message: coordinator.youtubeStore.message,
            signIn: { coordinator.openSettings(tab: "account") },
            connect: { Task { await coordinator.youtubeStore.connect() } },
            makeDefault: { coordinator.makeYouTubeChannelDefault($0) },
            disconnect: { id in Task { await coordinator.disconnectYouTubeChannel(id) } },
            removeOwnApp: { Task { await coordinator.removeYouTubeOwnApp() } },
            jump: $youtubeJump)
        .id(SetupPage.youtube)
        .task { await coordinator.youtubeStore.watch() }
    }

    // MARK: Cues (optional) - the same rows as Settings → Cues. In the
    // flow because the model download belongs to setup day, not to the first
    // minute of the first class.

    private var cuesStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepHeader(CuesAvailability.isReleased ? "Find links during meetings" : "Cues is coming soon",
                       CuesAvailability.isReleased
                           ? "Cues is a beta and very risky: it suggests links for what you mention in the meeting, and they can be wrong. Turn it on only if you want suggestions; you choose what to share."
                           : "Link suggestions will arrive in a later release. There is nothing to set up here yet.")
            if !CuesAvailability.isReleased {
                Form {
                    CuesComingSoonRows(compact: true)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            } else if #available(macOS 26.0, *) {
                Form {
                    CuesSetupRows(compact: true)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                Label("Speech is transcribed on this Mac. Search phrases go to book and reference services, and optionally YouTube. More controls live in Settings → Cues.", systemImage: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(Brand.netText)
            } else {
                CuesUnavailableText()
            }
        }
    }

    // MARK: Shared pieces

    private func stepHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title.bold())
            Text(subtitle).foregroundStyle(.secondary)
        }
    }

    private func guideRow(_ icon: String, _ title: String, _ detail: String, symbol: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Group {
                if symbol { Image(systemName: icon) }
                else { Text(icon).monospacedDigit() }
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(Brand.text)
            .frame(width: 24)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 16) {
            HStack(spacing: 4) {
                ForEach(Self.pages) { page in
                    Button { step = page } label: {
                        VStack(spacing: 8) {
                            Circle()
                                .fill(page == step ? Brand.green : Color.secondary.opacity(0.3))
                                .frame(width: page == step ? 12 : 8, height: 12)
                            Text(page.title)
                                .font(.caption)
                                .fontWeight(page == step ? .semibold : .regular)
                                .foregroundStyle(page == step ? Color.primary : Color.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(page.title), step \(number(page)) of \(Self.pages.count)")
                    .accessibilityValue(page == step ? "Current step" : "Jump to step")
                    .help("Go to \(page.title)")
                }
            }
            // The Permissions page carries its own Back / Skip / Continue, so the guide shows none here.
            if step != .permissions {
            HStack(spacing: 12) {
                Button("Back") {
                    if let previous = page(before: step) { step = previous }
                }
                .disabled(step == .welcome)
                if step.isOptional {
                    Button("Skip optional features") { step = .ready }
                } else if step == .zoom, let note = zoomFooterNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Changes save automatically").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(step == .account ? ConnectionsRules.guideNextTitle(onAccountPage: account.isSignedIn) : step.nextTitle) {
                    if let next = page(after: step) { step = next }
                    else { coordinator.completeOnboarding() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            }
        }
    }

    /// Returns true when the file was imported.
    @discardableResult
    private func importSettingsFile() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        // Never silent: a failed import with no message read as "nothing
        // happened" (Codex design audit #5).
        do {
            let report = try coordinator.importSettings(from: Data(contentsOf: url))
            importStatus = (["Imported from \(url.lastPathComponent). You can delete that file now."] + report.notes)
                .joined(separator: " ")
            importStatusIsError = false
            return true
        } catch {
            importStatus = "Import failed: \(error.localizedDescription)"
            importStatusIsError = true
            return false
        }
    }
}

/// The onboarding layout choice: the shared choice tile around the same
/// thumbnail Settings shows. Settings' `LayoutCard` (owned by the Settings
/// chunk) is left alone; onboarding has no rename, so this is just a Button.
private struct OnboardingLayoutCard<Thumbnail: View>: View {
    let title: String
    let selected: Bool
    let select: () -> Void
    @ViewBuilder let thumbnail: () -> Thumbnail

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                thumbnail().frame(width: layoutCardWidth)
                Text(title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: layoutCardWidth, height: 34, alignment: .top)
            }
            .padding(6)
        }
        .greenroomTile(role: .choice(selected: selected))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Start workspace" : "")
    }
}

//
//  HomeView+Setup.swift
//  Greenroom
//
//  Right side: the brand, the name field and the setup dock.
//
//  Part of HomeView (split out of HomeView.swift; behaviour unchanged). The state lives in
//  HomeView itself; this file only holds the members, so they are not `private`.
//
import AVFoundation
import SwiftUI

extension HomeView {
    // MARK: Right: setup

    var setupColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
            nameSection.padding(.top, Self.brandGap)
            setupSection.padding(.top, Self.fieldGap)
            HStack(spacing: 8) {
                readyRow
                previewButton
            }
            .frame(height: Self.readyRowHeight)
            .padding(.top, Self.summaryGap)
            actionRow.padding(.top, Self.readyGap)
            micBar
        }
    }

    /// The mark and the name, large, at the top of the column. The mark is the
    /// shipped asset, never recoloured or stretched (it has its own dark
    /// variant); the name is one colour (`Brand.name`). No subtitle: the
    /// toolbar's switcher says the mode.
    var brand: some View {
        HStack(spacing: 10) {
            Image("LogoMark")
                .resizable()
                .scaledToFit()
                .frame(height: Self.brandHeight)
                .accessibilityHidden(true)
            Text("Greenroom")
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(Brand.name)
        }
        .frame(height: Self.brandHeight)
        .accessibilityElement(children: .combine)
    }

    // MARK: Name / meeting

    @ViewBuilder var nameSection: some View {
        if mode.tab == .meeting {
            // R107: one Meeting row: the picker says which meeting (new first),
            // and a new one keeps its name field beside it.
            scheduledRow
            .labelStyle(.iconOnly)
            .frame(height: Self.fieldHeight)
            .onAppear {
                // Pre-fetch so the menu is ready by the time it is opened;
                // skipped silently when credentials or a scope are missing.
                if coordinator.scheduledMeetings.isEmpty && coordinator.zoomHostingReady {
                    coordinator.refreshScheduledMeetings()
                }
                Task { await crewClient.refreshUpcoming() }
            }
        } else {
            nameField
        }
    }

    /// The session folder's name: Record's row, and beside the picker for a new meeting.
    var nameField: some View {
        // The auto-name is the placeholder: it says what you will GET.
        // Left empty, the folder is named by date and time.
        TextField(folderPreview, text: $coordinator.className)
            .textFieldStyle(.greenroom)
            .controlSize(.large)
            .frame(height: Self.fieldHeight)
            .disabled(isLive)
            .onSubmit(submit)
            .accessibilityLabel("Name")
            .help("Names this session's folder in Documents/Greenroom. Leave it empty and the folder is named Green or Recording, with the date and time.")
    }

    // MARK: Setup: the dock

    /// Every setting in one row, each one click from its picker: no Edit step
    /// (owner, 2026-11-16, "B · Dock"). A setting that needs attention wears an
    /// amber dot; recording with the meeting lights its button green.
    var setupSection: some View {
        HStack(spacing: 2) {
            cameraChip
            micChip
            // Stage (S2.1, S2.2): no screen choices and no workspaces; the presenter is the screen, and the questions
            // get their own button.
            if mode == .stage {
                StagePresenterChip(isOpen: $shareOpen, renewCode: { coordinator.confirmRenewStageCode() })
                StageQuestionsChip(isOpen: $questionsOpen)
            } else {
                shareChip
                layoutChip
            }
            // R77.1: the Recording tile in both modes (Record mode: the layout).
            recordControl
            moreControl
        }
        .padding(6)
        .frame(height: Self.dockHeight)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quinary.opacity(0.7))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
        }
    }

    /// A share target that has gone away (the app quit, its window closed).
    var shareGone: Bool {
        let share = coordinator.shareTarget
        let kind: SetupSummary.ShareKind
        switch share.kind {
        case .display: kind = .display
        case .app: kind = .app
        case .window: kind = .window
        case .whiteboard: kind = .whiteboard
        case .presentation: kind = .presentation
        case .nothing: kind = .nothing
        }
        return SetupSummary.shareIsGone(kind: kind, appBundleID: share.appBundleID,
                                        windowTitle: share.windowTitle,
                                        runningApps: apps.map(\.bundleID),
                                        openWindows: windows.map { ($0.bundleID, $0.title) })
    }

    /// Short enough for the dock; the help says what the class would see.
    var shareValue: String {
        // R69.3: "In my video" when that is how everyone gets the screen.
        shareGone ? "Not open" : ShareDeliveryRules.shareChipValue(coordinator.shareDeliveryState,
            usual: ShareHintRules.tileLabel(kind: coordinator.shareTarget.kind, appName: shareAppName))
    }

    var shareAppName: String {
        coordinator.shareTarget.appBundleID.isEmpty ? "" : coordinator.shareTarget.displayName
    }

    /// The readiness problem that belongs to one dock button, if any.
    func problem(_ id: String) -> Bool {
        readiness.contains { $0.id == id && $0.problem != nil }
    }

    /// The folder the next Start will create, as the placeholder.
    var folderPreview: String {
        if let live = coordinator.sessionFolder { return live.lastPathComponent }
        // Not started yet: ask for a name in words. Left empty, the folder is
        // still named by date and time (the help says so).
        if coordinator.className.isEmpty { return PreviewModeRules.namePlaceholder(recordStyle: coordinator.meetingMode.isRecordStyle) }
        return SessionFolders.sessionFolderName(className: coordinator.className, started: Date(),
                                                fallback: coordinator.sessionMode == .stage ? "Stage" : coordinator.sessionMode.takesTheRecordPath ? "Recording" : "Green")
    }

    /// Return in a field starts, as the button does.
    func submit() {
        guard !startDisabled else { return }
        CrewPlanningState.shared.startDirectly { coordinator.start() }   // crew invites: an early scheduled meeting asks first
    }
}

//
//  HomeView+Action.swift
//  Greenroom
//
//  Readiness, the primary Start button and the live row.
//
//  Part of HomeView (split out of HomeView.swift; behaviour unchanged). The state lives in
//  HomeView itself; this file only holds the members, so they are not `private`.
//
import AVFoundation
import SwiftUI

extension HomeView {
    // MARK: Readiness

    typealias Fix = MenuBarProblem.Fix

    func fixFor(_ id: String) -> Fix { .forReadiness(id) }   // R116: one id-to-fix map

    /// R116: the coordinator's one list (the menu bar reads the same), fed Home's live permission state.
    var readiness: [ReadinessItem] { coordinator.readinessItems(cameraAccess: cameraAccess, screenAllowed: screenAllowed) }

    /// "Ready" as one chip when everything is fine; its click shows what each
    /// step did (the status log, which is the details). When something is
    /// wrong, only the problems, amber, each a click to its fix.
    var readyRow: some View {
        Group {
            switch ReadinessSummary.reduce(readiness) {
            case .ready:
                readyChip
            case .problems(let bad):
                ChipFlow(spacing: 6) { ForEach(bad) { problemPill($0) } }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.readyHeight, alignment: .leading)
    }

    /// The status line's ready state: a green dot and words. Its click shows
    /// what each step did (the status log).
    var readyChip: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { statusShown.toggle() }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(Brand.green).frame(width: 7, height: 7)
                    .background(Circle().fill(Brand.green.opacity(0.2)).frame(width: 13, height: 13))
                Text("Ready to start").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(height: Self.readyHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(statusShown ? "Ready. Click to hide the status details."
                          : "Ready: Zoom, camera, microphone and screen are fine. Click for the status details.")
        .accessibilityLabel("Ready to start")
        .accessibilityHint(statusShown ? "Hides the status details" : "Shows the status details")
    }

    func problemPill(_ item: ReadinessItem) -> some View {
        Button { fix(fixFor(item.id)) } label: {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(item.problem ?? item.title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(Brand.netText)
            .padding(.horizontal, 10)
            .frame(height: Self.readyHeight)
            .background(Capsule().fill(Brand.net.opacity(0.14)))
            .overlay(Capsule().strokeBorder(Brand.net.opacity(0.35), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Click to fix it.")
        .accessibilityLabel(item.problem ?? item.title)
        .accessibilityHint("Opens where to fix it")
    }

    func fix(_ fix: Fix) {
        switch fix {
        case .zoomSettings:
            // Settings -> Connections -> Zoom, or the setup guide when that is where the fix is.
            coordinator.openZoomFix()
        case .cameraPrivacy: coordinator.openSetup(at: .camera)
        case .micPrivacy: coordinator.fixMicrophone()
        case .screenPrivacy: coordinator.openSetup(at: .screenRecording)
        case .finishSetup: coordinator.openSetup(at: coordinator.setupGaps.first)
        }
    }

    // MARK: The button

    @ViewBuilder var actionRow: some View {
        if coordinator.stageSessionUp {
            stageLiveRow
        } else if isLive {
            liveRow
        } else if coordinator.sessionMode.takesTheRecordPath {
            primaryButton
        } else {
            // Spec: studio-recording R17.1: a quiet secondary action beside Start.
            HStack(spacing: 8) {
                primaryButton
                if JoinFeature.showsHomeEntry {
                    HomeJoinAction(height: Self.largeControlHeight, unavailable: coordinator.phase.startBlockReason) {
                        MeetingSheetWindowController.shared.open(title: "Join a meeting", coordinator: coordinator) {
                            JoinMeetingSheet()
                        }
                    }
                }
            }
        }
    }

    var primaryText: String {
        switch mode {
        case .create: return "Start Meeting"
        case .join: return "Start Meeting"
        case .record: return "Start Recording"
        case .stage: return StageSessionRules.startTitle   // S14.1: the take starts inside the console
        }
    }

    var primaryHelp: String {
        switch mode {
        case .create:
            return "Starts your screen and camera picture, creates a fresh meeting under your Zoom account with you as host, and tiles your windows \u{2014} the whole session in one click."
        case .join:
            return "Starts your screen and camera picture, starts the chosen meeting with you as host, and tiles your windows."
        case .stage:
            return StageSessionRules.startHelp
        case .record:
            return "Brings up the picture set in Settings \u{2192} Workspaces, counts down on the notch, then records. The recording bar controls it. No meeting, no windows moved."
        }
    }

    /// One button that follows the mode, a single rounded shape. No chevron:
    /// its menu held one item under a "Manual controls" heading that read as
    /// a second, mystery way to start; opening the layout's apps is in the
    /// Layout chip's menu now. Content-sized, Brand green in every mode
    /// (Record is marked by its red dot only).
    var primaryButton: some View {
        HStack(spacing: 0) {
            Button {
                CrewPlanningState.shared.start(isStage: mode == .stage) { coordinator.start() }   // crew invites: today's plans are offered first
            } label: {
                HStack(spacing: 6) {
                    primaryGlyph
                    Text(primaryText)
                        .contentTransition(.opacity)
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(maxWidth: Self.primaryFullWidth ? .infinity : nil)
                .frame(height: Self.largeControlHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(primaryHelp)
        }
        .foregroundStyle(.white)
        .background(Capsule().fill(Brand.buttonFill))
        .clipShape(Capsule())
        .unavailable(because: coordinator.startUnavailableReason)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mode)
        // The column keeps its 44pt slot (the window's height is arithmetic
        // from it); the standard 32pt large control sits in it.
        .frame(maxWidth: Self.primaryFullWidth ? nil : .infinity, minHeight: Self.buttonHeight, alignment: .leading)
    }

    /// Record's intent is a small red dot, not a red button.
    @ViewBuilder var primaryGlyph: some View {
        switch mode {
        case .create: Image(systemName: "play.fill")
        case .join: Image(systemName: "play.fill")
        case .record: Circle().fill(Color.red).frame(width: 9, height: 9)
        case .stage: Image(systemName: "play.fill")   // a session is not a recording: no red dot (S14.1)
        }
    }

    /// A Stage session that is up (S14.5): End session and Open console. Record and Stop recording are the console's.
    /// This is what Home shows when the console was closed with no take rolling.
    var stageLiveRow: some View {
        HStack(spacing: 10) {
            Button {
                coordinator.requestEnd(.endSession, from: .home)
            } label: {
                Label(coordinator.isStopping ? "Ending\u{2026}"
                        : coordinator.exitAsk != nil ? "Confirm: \(coordinator.exitConfirmHelp)"
                        : StageSessionRules.endSessionTitle,
                      systemImage: coordinator.exitAsk != nil ? "exclamationmark.circle.fill" : "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .greenroomGlassButton(prominent: true)
            .tint(.red)
            .disabled(coordinator.isStopping)
            .help(StageSessionRules.endSessionHelp)

            Button {
                coordinator.reopenStageConsole()
            } label: {
                Label(StageSessionRules.openConsoleTitle, systemImage: "rectangle.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .greenroomGlassButton()
            .disabled(coordinator.isStopping)
            .help(StageSessionRules.openConsoleHelp)
        }
        .controlSize(.extraLarge)
    }

    /// Only while a session is live: End Session and the recording control.
    /// Not drawn dimmed before, so Home asks one question at a time.
    var liveRow: some View {
        HStack(spacing: 10) {
            Button {
                coordinator.requestEnd(.endSession, from: .home)
            } label: {
                // Asks in place: pressed once it names what the second press does.
                Label(coordinator.isStopping ? "Ending\u{2026}"
                        : coordinator.exitAsk != nil ? "Confirm: \(coordinator.exitConfirmHelp)"
                        : coordinator.stageLive ? "End Session" : "Stop",
                      systemImage: coordinator.exitAsk != nil ? "exclamationmark.circle.fill" : "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .greenroomGlassButton(prominent: true)
            .tint(.red)
            .disabled(coordinator.isStopping)
            .help("Ends the meeting for everyone when you're hosting (leaves it otherwise), closes the chat window, and stops the camera. Ending the meeting from the Zoom window does the same \u{2014} both roads end the whole session.")

            Button {
                coordinator.toggleRecording(from: .home)
            } label: {
                Label(coordinator.isSavingRecording ? "Saving\u{2026}"
                        : coordinator.isRecording ? "Stop Recording" : "Record",
                      systemImage: coordinator.isSavingRecording ? "hourglass"
                        : coordinator.isRecording ? "stop.circle.fill" : "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .greenroomGlassButton()
            .tint(coordinator.isRecording && !coordinator.isSavingRecording ? .red : Color(nsColor: .labelColor))
            .disabled(coordinator.isSavingRecording || coordinator.phase.hasNoLiveMeetingOrTake)
            .help("Records exactly what participants see \u{2014} your shared screen with you in it. Saved to Documents/Greenroom when stopped.")
        }
        .controlSize(.extraLarge)
    }
}

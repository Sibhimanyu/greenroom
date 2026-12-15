//
//  CoordinatorController+ProgramConfig.swift
//  Greenroom
//
//  The coordinator's one hand on the program (docs/specs/studio-recording.md, R62.3): `programConfiguration` is the coordinator's
//  state as one `ProgramConfiguration` (made by the pure `ProgramConfigurationRules.make`), and `applyProgramConfiguration()` gives
//  it to `ProgramCompositor.apply`, which does only what changed. It runs when any input changes (the pipeline below listens to the
//  coordinator's own change notice, one hop later so it reads the new values), when a program is made, on each roster tick and when
//  the shot is chosen. Nothing else calls the program's setters. Also here: who watches the program (R62.2) and Home's preview feed.
//
import Combine
import Foundation

/// Who is in the room, from the roster tick: not a setting the owner chooses, but part of what the picture draws.
struct ProgramPeople: Equatable {
    var ownerName = "You"
    var names: [UInt32: String] = [:]
    var onCamera: [UInt32] = []
    var sharer: UInt32?
}

extension CoordinatorController {

    /// The coordinator's state as the program should see it right now.
    var programConfiguration: ProgramConfiguration {
        ProgramConfigurationRules.make(ProgramConfigurationRules.Inputs(
            shot: shot,
            cameraShape: recordingCameraShape,
            overlaySettings: overlaySettings,
            arrangement: cameraPicture.plan.arrangement,
            speakerFades: directorFades,
            mode: sessionMode,
            inMeeting: phase.isInMeeting,
            recording: phase.isRecording,
            onlyHomePreviewWatches: programViewers == [.homePreview],
            ownerName: programPeople.ownerName,
            camera2Name: secondCameraName,
            names: programPeople.names,
            onCamera: programPeople.onCamera,
            sharer: programPeople.sharer))
    }

    /// Hands the program the configuration as it is now. Idempotent, so any change anywhere may call it. `transition` is the
    /// switcher's choice for a changed shot (Cut is instant, Fade is 0.5 s); nil is every other change, which keeps the 0.3 s
    /// fade the Fades switch turns off (R35.4).
    func applyProgramConfiguration(transition: SwitcherTransition? = nil) {
        syncProgramViewers()
        guard let program else { return }
        let fadeSeconds: TimeInterval?
        switch transition {
        case .cut: fadeSeconds = nil
        case .fade: fadeSeconds = SwitcherRules.fadeSeconds
        case nil: fadeSeconds = directorFades ? DirectorRules.fadeSeconds : nil
        }
        program.apply(programConfiguration, shotFade: fadeSeconds)
    }

    /// Made once, with the coordinator: every change of any @Published input, read one hop later, is one apply.
    func startProgramConfigurationPipeline() {
        objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyProgramConfiguration()
                self?.shareDeliveryMayHaveChanged()   // R69.4: a changed choice, share, camera or meeting reaches the video channel
            }
            .store(in: &programConfigObservers)
    }

    // MARK: Who watches (R62.2)

    /// A viewer starts or stops watching the program. The first starts "the recording picture", the last stops it (logged once
    /// each way); the preview's feed is attached only while Home's preview is a viewer.
    func setProgramViewer(_ viewer: ProgramViewer, present: Bool) {
        var next = programViewers
        if present { next.insert(viewer) } else { next.remove(viewer) }
        guard next != programViewers else { return }
        let change = ProgramViewerRules.change(from: programViewers, to: next)
        programViewers = next
        if let change { log(ProgramViewerRules.line(for: change)) }
        syncProgramPreview()
    }

    /// The take is a viewer while a meeting, a Record session or a recording is up; the Recording panel while it is open.
    private func syncProgramViewers() {
        setProgramViewer(.take, present: phase.isSessionUp || phase.isRecording)
        setProgramViewer(.recordingPanel, present: directorPanelOpen)
        setProgramViewer(.projector, present: RoomScreen.isOpen)
        PresentationFeed.shared.setProjectorOpen(RoomScreen.isOpen)
        setProgramViewer(.meetingVideo, present: meetingVideoSwitch != nil && ShareDeliveryRules.wantsProgram(shareDeliveryState))
    }

    /// Home's preview feed follows the program (it is made with the stage) and Home's preview being a viewer.
    func syncProgramPreview() {
        programPreview.sync(program: program, wanted: programViewers.contains(.homePreview) && programPreviewWanted,
                            chatAndReactions: programPreviewChatAndReactions)
        consolePreview.sync(program: program, wanted: programViewers.contains(.console))
        cohostPreview.sync(program: program, wanted: programViewers.contains(.cohost))
    }

    /// Home's preview is up (a viewer), and what its tab draws (R106): the program, with or without chat and reactions,
    /// or the Meeting tab's separate pieces (no program feed).
    func setHomePreview(visible: Bool, picture: PreviewModeRules.Picture) {
        if case .program(let overlays) = picture {
            programPreviewWanted = true
            programPreviewChatAndReactions = overlays
        } else {
            programPreviewWanted = false
        }
        setProgramViewer(.homePreview, present: visible)
        syncProgramPreview()
    }
}

//
//  CoordinatorController+ProgramConfig.swift
//  Greenroom
//
//  The coordinator's one hand on the program (docs/specs/studio-recording.md, R62.3): `programConfiguration` is the coordinator's
//  state as one `ProgramConfiguration` (made by the pure `ProgramConfigurationRules.make`), and `applyProgramConfiguration()` gives
//  it to `ProgramCompositor.apply`, which does only what changed. It runs when any input changes (the pipeline below listens to the
//  coordinator's own change notice, one hop later so it reads the new values), when a program is made, on each roster tick and when
//  the shot is chosen. Nothing else calls the program's setters. R123: the same pipeline builds the ONE snapshot of program inputs
//  and hands it to the director (`syncProgramInputs`), so the director and the configuration read one value. Also here: who watches the program (R62.2) and Home's preview feed.
//
import Combine
import Foundation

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
            camera2Name: secondCameraName,
            room: programInputs.room,
            secondTile: roomOwnsSecondCamera && effectiveCamera2UID != nil))
    }

    /// Hands the program the configuration as it is now. Idempotent, so any change anywhere may call it. `transition` is the
    /// switcher's choice for a changed shot (Cut is instant, Fade is 0.5 s); nil is every other change, which keeps the 0.3 s
    /// fade the Fades switch turns off (R35.4).
    func applyProgramConfiguration(transition: SwitcherTransition? = nil) {
        applyRoomView()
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
                self?.syncProgramInputs()   // R123: the director's snapshot, then the configuration (once, whichever decided)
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
        setProgramViewer(.projector, present: projectorIsOpen)
        PresentationFeed.shared.setProjectorOpen(projectorIsOpen)
        setProgramViewer(.meetingVideo, present: meetingVideoSwitch != nil && ShareDeliveryRules.wantsProgram(shareDeliveryState))
    }

    /// Home's preview feed follows the program (it is made with the stage) and Home's preview being a viewer.
    func syncProgramPreview() {
        programPreview.sync(program: program, wanted: programViewers.contains(.homePreview) && programPreviewWanted,
                            chatAndReactions: programPreviewChatAndReactions)
        // A room has two pictures of the program; each is made only while it is the one on screen.
        let feeds = RoomsSurface.isOn ? LiveRoomPictureDemand.shared.feeds : (recorded: true, mine: false)
        consolePreview.sync(program: program, wanted: programViewers.contains(.console) && feeds.recorded)
        myViewPreview.sync(program: program, wanted: programViewers.contains(.console) && feeds.mine)
        let roomsCrew = RoomsSurface.isOn && roomIsOpen
        cohostPreview.sync(program: program, wanted: programViewers.contains(.cohost) && !roomsCrew)
        cohostRecordingPreview.sync(program: program, wanted: programViewers.contains(.cohost) && roomsCrew && cohostWantsRecording)
    }

    /// A Rooms room: whether an operator is looking at the recording\u{2019}s picture just now.
    func wantCohostRecording(_ wanted: Bool) {
        cohostWantsRecording = wanted
        let crew = programViewers.contains(.cohost) && program != nil
        let rooms = RoomsSurface.isOn && roomIsOpen
        if cohostRecordingPreview.isAttached != (crew && rooms && wanted) || cohostPreview.isAttached != (crew && !rooms) {
            syncProgramPreview()
        }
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

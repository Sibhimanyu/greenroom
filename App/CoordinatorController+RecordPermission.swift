//
//  CoordinatorController+RecordPermission.swift
//  Greenroom
//
//  Recording as a participant (docs/specs/studio-recording.md, R16). The coordinator owns
//  the `RecordPermissionRules` value, feeds it what Zoom says (the probe, the role, the
//  host's answer through `ParticipantRecordingEvents.onPrivilege`) and acts on the result:
//  sends the ask, shows the one sentence (panel, island, log), and starts or stops the
//  three things that need Zoom's raw data (meeting audio, voices, the people feed).
//
//  A host or co-host is "allowed" at once, so nothing changes for them. Nothing here runs
//  in a take with no meeting, or while nothing needs raw data.
//

import Foundation

extension CoordinatorController {

    /// Something needs Zoom's raw data: a take wants the meeting's audio, or the live shot / the open
    /// panel / the backup needs the people feed. Only inside a live meeting.
    var rawDataNeeded: Bool {
        guard zoomChatClient.isJoined else { return false }
        let director = program != nil
            && DirectorRules.needsPeopleFeed(shot: shot, panelOpen: directorPanelOpen, backupOn: false)
        return meetingAudioWaiting || zoomChatClient.audioFeed.isRunning || director
    }

    /// Re-reads need, role and Zoom's answer to "may I record" and lets the rules decide (R16.1).
    func refreshRecordPermission() {
        var events: [RecordPermissionRules.Event] = []
        let need = rawDataNeeded
        if need {
            let probe = zoomChatClient.recordProbe()
            events = [.roleChanged(zoomChatClient.recordRole), .canStart(probe.canStart), .supportAsk(probe.supportAsk)]
        }
        events.append(.needChanged(need))
        applyRecordPermission(events)
    }

    /// The Zoom side reported something: the host's answer, or our role changing.
    func recordPermissionEvent(_ event: RecordPermissionRules.Event) {
        var events = [event]
        // A role change or a grant changes what Zoom allows: ask it again rather than guess.
        if rawDataNeeded, case .roleChanged = event {
            let probe = zoomChatClient.recordProbe()
            events.append(.canStart(probe.canStart)); events.append(.supportAsk(probe.supportAsk))
        }
        applyRecordPermission(events)
    }

    /// The panel's Ask again (R16.4); the rules refuse it inside the minute.
    func askRecordPermissionAgain() {
        applyRecordPermission([.askAgainTapped(Date())])
    }

    private func applyRecordPermission(_ events: [RecordPermissionRules.Event]) {
        let old = recordPermission
        var next = old
        var ask = false
        for event in events { if next.apply(event).requestPrivilege { ask = true } }
        if ask {
            next.noteAsked(at: Date())
            if !zoomChatClient.requestRecordingPrivilege() {
                // Zoom would not send it: that is the same as a no.
                next.apply(.privilegeDenied)
            }
        }
        guard next != old else { return }
        recordPermission = next
        if next.state != old.state { recordPermissionStateChanged(from: old.state, to: next.state, sentence: next.sentence) }
    }

    private func recordPermissionStateChanged(from old: RecordPermissionRules.State, to now: RecordPermissionRules.State, sentence: String?) {
        log("Record permission: \(old) -> \(now).")
        showRecordPermissionPrompt(now == .asking)
        if now == .refused {
            // The panel's Ask again wakes up a minute on.
            DispatchQueue.main.asyncAfter(deadline: .now() + RecordPermissionRules.askAgainInterval + 1) { [weak self] in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            }
        }
        if let sentence, now != .asking {
            log(sentence)
            // Mid-take (R16.5): say it where it is seen, once.
            if old == .allowed, isRecording { Notifier.post(title: "Recording less of the meeting", body: sentence) }
        }
        if now == .allowed {
            // R16.3: the host said yes (or made us co-host): start what was waiting, with no click.
            if meetingAudioWaiting, let recorder, recorder.isRecording { launchMeetingAudio(for: recorder) }
            syncDirectorFeed()
        } else if old == .allowed {
            // R16.5: the feeds stop and the take carries on with My stage and the microphone.
            if zoomChatClient.audioFeed.isRunning {
                haltMeetingAudio()
                recorder?.dropVoices()
                soundVoicesDropped = true
                refreshSoundRoutes()
                meetingAudioWaiting = isRecording && recorder?.recordsMeetingAudio == true
            }
            syncDirectorFeed()
        }
    }

    /// R16.2: the island says it while asking, and takes it back when the answer comes.
    private func showRecordPermissionPrompt(_ show: Bool) {
        if let id = recordPermissionPrompt { NotchStatusController.shared.removePrompt(id); recordPermissionPrompt = nil }
        guard show else { return }
        let prompt = IslandPrompt(title: RecordPermissionRules.waitingSentence, detail: "Your own picture and sound are recorded meanwhile.",
                                  help: nil, uploadTitle: "OK", timeout: 12, style: .warning, dismissTitle: "OK")
        NotchStatusController.shared.showPrompt(prompt, onUpload: {}, onDismiss: {})
        recordPermissionPrompt = prompt.id
    }
}

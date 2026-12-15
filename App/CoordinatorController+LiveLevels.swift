//
//  CoordinatorController+LiveLevels.swift
//  Greenroom
//
//  The one place a live sound level is read from (the Stage console's meters, the co-host's levels): the
//  recorder's microphone reading and the Mac-sound reading. The microphone is only open for a take, a clip
//  buffer or a probe, so a read takes a short lease on a probe (`LiveLevelRules`): the meter moves before Record
//  (a sound check) and while a take is paused. The one-second sound tick lets the probe go when nobody reads.
//
import Foundation

extension CoordinatorController {

    /// The microphone's level in dBFS now, nil while nothing arrives. Reading it keeps the microphone open.
    func liveMicLevelDB() -> Double? {
        holdLevelProbe()
        return recorder?.micFlow()?.levelDB
    }

    /// The Mac's sound in dBFS now (nil when nothing plays or the take does not record it).
    func liveMacSoundLevelDB() -> Double? { recorder?.macSoundLevelDB() }

    private func holdLevelProbe() {
        levelLeaseUntil = LiveLevelRules.leaseEnd(readAt: ProcessInfo.processInfo.systemUptime)
        guard let recorder else { return }
        // Opened without asking: no permission prompt from a meter (the recorder's own mic poll never prompts).
        if !levelProbeOpen || !recorder.micProbeOn {
            levelProbeOpen = true
            recorder.microphoneUID = micDeviceUID
            recorder.setMicProbe(true)
        }
    }

    /// From the one-second sound tick: nobody read a level for the lease, so the probe closes.
    func releaseLevelProbeIfUnread() {
        guard levelProbeOpen,
              !LiveLevelRules.probeHeld(now: ProcessInfo.processInfo.systemUptime, leaseUntil: levelLeaseUntil) else { return }
        levelProbeOpen = false
        levelLeaseUntil = nil
        recorder?.setMicProbe(false)
    }
}

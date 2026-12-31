//
//  LabWakeHold.swift
//
//  Keeps the Mac from idle sleep while an upload, or the copies made for it, run. Only idle system sleep is held off:
//  the display may sleep. A process that dies loses the hold with it.
//
import Foundation

protocol LabWakeHolding: AnyObject {
    func hold()
    func release()
}

final class LabSystemWakeHold: LabWakeHolding {
    private var token: NSObjectProtocol?

    func hold() {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Greenroom Lab is uploading a recording")
    }

    func release() {
        guard let token else { return }
        ProcessInfo.processInfo.endActivity(token)
        self.token = nil
    }
}

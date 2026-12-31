//
//  ZoomRawRecording.swift
//  Greenroom
//
//  The one owner of Zoom's raw recording (docs/specs/studio-recording.md, R28.1). Zoom hands out raw
//  audio, and, without the raw-data licence, raw video and share frames, only while a raw recording
//  runs (canStartRawRecording / startRawRecording; the host has the privilege, a participant must be
//  granted it, R16). Two feeds need it: the meeting audio and the people video. Each `acquire`s and
//  `release`s; the ledger (`RawRecordingLedger`, pure) says when Zoom is really asked to start or stop,
//  so one feed stopping never stops the other. Main thread only.
//
//  Starting a raw recording shows Zoom's "this meeting is being recorded" notice to everyone, so the
//  people feed (the director's previews) shows it as soon as it is on, before the owner presses record.
//

import Foundation
import ZoomSDK

final class ZoomRawRecording {
    private var ledger = RawRecordingLedger()
    private var observers: [Int: (Bool) -> Void] = [:]
    private var nextToken = 0

    var isRunning: Bool { ledger.running }

    /// Called (main thread) when the raw recording turns on (true) or off (false).
    func observe(_ handler: @escaping (Bool) -> Void) -> Int {
        nextToken += 1
        observers[nextToken] = handler
        return nextToken
    }

    func stopObserving(_ token: Int) { observers.removeValue(forKey: token) }

    /// Nil when the raw recording runs (already, or now); else what Zoom said, as `(stage, error)`.
    func acquire(_ holder: RawRecordingHolder) -> (stage: String, error: ZoomSDKError)? {
        switch ledger.acquire(holder) {
        case .none:
            Self.note("\(holder) joins; already running (holders: \(Self.names(ledger.holders))).")
            return nil
        case .stop:
            return nil
        case .start:
            guard let record = ZoomSDK.shared().getMeetingService()?.getRecordController() else {
                ledger.startFailed(holder)
                Self.note("\(holder) asked; no record controller.")
                return ("record controller", ZoomSDKError_Uninit)
            }
            let can = record.canStartRawRecording()
            guard can == ZoomSDKError_Success else {
                ledger.startFailed(holder)
                Self.note("\(holder) asked; can start: no (\(ZoomMeetingSDKClient.errorName(can)) = \(can.rawValue)).")
                return ("canStartRawRecording", can)
            }
            let asked = ProcessInfo.processInfo.systemUptime
            let started = record.startRawRecording()
            let took = Int(((ProcessInfo.processInfo.systemUptime - asked) * 1000).rounded())
            guard started == ZoomSDKError_Success else {
                ledger.startFailed(holder)
                Self.note("\(holder) asked; start failed (\(ZoomMeetingSDKClient.errorName(started)) = \(started.rawValue)).")
                return ("startRawRecording", started)
            }
            ledger.started()
            Self.note("started for \(holder) (Zoom took \(took) ms on the main thread).")
            observers.values.forEach { $0(true) }
            return nil
        }
    }

    func release(_ holder: RawRecordingHolder) {
        guard ledger.release(holder) == .stop else {
            if ledger.running { Self.note("\(holder) let go; still held by \(Self.names(ledger.holders)).") }
            return
        }
        let r = ZoomSDK.shared().getMeetingService()?.getRecordController().stopRawRecording()
        ledger.stopped()
        Self.note("stopped (last holder \(holder) let go; \(r.map { ZoomMeetingSDKClient.errorName($0) } ?? "no controller")).")
        observers.values.forEach { $0(false) }
    }

    /// The meeting ended: Zoom ended it with the meeting; forget every hold.
    func meetingEnded() {
        let was = ledger.running
        ledger.reset()
        if was { Self.note("meeting ended; forgotten."); observers.values.forEach { $0(false) } }
    }

    private static func names(_ holders: Set<RawRecordingHolder>) -> String {
        holders.map { "\($0)" }.sorted().joined(separator: "+")
    }

    private static func note(_ message: String) {
        ZoomMeetingSDKClient.logLicenceLine("Raw recording owner: \(message)")
        DispatchQueue.main.async { ZoomMeetingSDKClient.videoLog("Raw recording owner: \(message)") }
    }
}

//
//  ZoomMeetingSDKClient+ShareChannel.swift
//  Greenroom
//
//  Starting and stopping the owner's screen as its own Zoom share (studio-recording R19).
//
//  How Zoom is asked (ZoomSDKRawDataShareSourceController.h, ZoomSDKASController.h):
//   1. `getMeetingService().getASController().canStartShare(&reason)`: Zoom's own yes or no, with
//      why not (locked to the host, disabled, someone else is sharing).
//   2. `getRawDataController().getRawDataShareSourceHelper(&helper)`.
//   3. `helper.setExternalShareSource(shareSender, shareAudioSource: nil)`. Its header says
//      "Starts sharing external source": this one call starts the share. Zoom then calls the
//      sender's `onStartSend(_:)` with a `ZoomSDKShareSender`, and frames go out through
//      `sendShareFrame(_:width:height:frameLength:format:)` until `onStopSend()`.
//   4. Stop: `getASController().stopShare()`; the SDK calls `onStopSend()`. The helper has no clear
//      call (its source argument is non-null), so the same sender is passed again at the next start.
//
//  Everything that goes wrong comes out as one plain key through `onShareChannelRefused`
//  (`ChannelRules.refusalSentence` has the words); the coordinator then shares nothing with the meeting
//  and says why (R29.7).
//
import Foundation
import ZoomSDK

extension ZoomMeetingSDKClient {

    /// Why Zoom says no, as the key `ChannelRules.refusalSentence(reason:)` reads.
    nonisolated static func shareRefusalKey(_ reason: ZoomSDKCannotShareReasonType) -> String {
        switch reason {
        case ZoomSDKCannotShareReasonType_Locked: return "host-only"
        case ZoomSDKCannotShareReasonType_Disabled: return "disabled"
        case ZoomSDKCannotShareReasonType_Other_Screen_Sharing,
             ZoomSDKCannotShareReasonType_Other_WB_Sharing,
             ZoomSDKCannotShareReasonType_Need_Grab_Other_Screen_Sharing: return "other-sharing"
        default: return "other"
        }
    }

    /// Start the share channel with `source` (the share plate). Refusals call `onRefused` on the main actor;
    /// nothing is left running when they do. Safe to call while already running (it does nothing).
    func startShareChannel(source: StageFrameSource, withSound: Bool = true, onRefused: @escaping (String) -> Void) {
        guard !shareChannelActive else { return }
        func refuse(_ key: String, _ detail: String, stopZoom: Bool = false) {
            ZoomShareSender.log("refused (\(key)): \(detail)")
            clearShareChannel()
            // A share Zoom may have half-started must not be left standing.
            if stopZoom { _ = askZoomToStopOwnShare() }
            onRefused(key)
        }
        guard isJoined, let service = ZoomSDK.shared().getMeetingService() else {
            return refuse("other", "not in a meeting yet")
        }
        var reason = ZoomSDKCannotShareReasonType_None
        if !service.getASController().canStartShare(&reason) {
            return refuse(Self.shareRefusalKey(reason), "canStartShare said no, reason \(reason.rawValue)")
        }
        guard let controller = ZoomSDK.shared().getRawDataController() else {
            return refuse("other", "the SDK gave no raw data controller")
        }
        var helper: ZoomSDKRawDataShareSourceController?
        let got = controller.getRawDataShareSourceHelper(&helper)
        guard got == ZoomSDKError_Success, let helper else {
            return refuse(got == ZoomSDKError_NoLicense ? "no-licence" : "other", "getRawDataShareSourceHelper returned \(Self.errorName(got))")
        }
        shareChannelActive = true
        ownShareStops.shareStarted()
        shareSender.reset()
        shareSender.attach(source)
        shareSender.onRefused = { [weak self] key in
            guard let self, self.shareChannelActive else { return }
            refuse(key, "the sender gave up", stopZoom: true)
        }
        shareSender.onStopped = { [weak self] in
            // R90: Zoom says "stopped" whoever caused it; the ledger knows if Greenroom asked.
            guard let self, self.shareChannelActive else { return }
            let ending = self.ownShareStops.ended(now: ProcessInfo.processInfo.systemUptime,
                                                  someoneElseSharing: self.shareViewer.current != nil)
            if let key = ending.refusalKey {
                refuse(key, "Zoom stopped asking for frames (\(ending))")
            } else {
                ZoomShareSender.log("Zoom stopped the share we asked it to stop.")
                self.clearShareChannel()
            }
        }
        shareViewer.onFailedToStart = { [weak self] in
            guard let self, self.shareChannelActive else { return }
            refuse("other", "Zoom reported the share failed to start")
        }
        // The share's sound goes with it (meeting-audio R11.3). If Zoom will not take a share with an audio
        // source, the share is asked for again without one: silent, but there.
        if withSound { shareAudio.arm() }
        var set = helper.setExternalShareSource(shareSender, shareAudioSource: withSound ? shareAudio : nil)
        if withSound, set != ZoomSDKError_Success {
            ZoomShareSender.log("Shared sound: setExternalShareSource with sound returned \(Self.errorName(set)) (\(set.rawValue)); trying the share without sound.")
            set = helper.setExternalShareSource(shareSender, shareAudioSource: nil)
        }
        guard set == ZoomSDKError_Success else {
            return refuse(set == ZoomSDKError_NoLicense ? "no-licence" : "other", "setExternalShareSource returned \(Self.errorName(set)) (\(set.rawValue))")
        }
        shareSender.armStartTimeout()
        ZoomShareSender.log("asked Zoom to start the share (setExternalShareSource returned success).")
    }

    /// Stop the share channel: the plate is let go and Zoom's share stopped, but only if this started one.
    func stopShareChannel() {
        guard shareChannelActive else { return }
        clearShareChannel()
        let result = askZoomToStopOwnShare()
        ZoomShareSender.log("stopShare returned \(result.map { Self.errorName($0) } ?? "no controller").")
    }

    /// R90: the one place that asks Zoom to stop the owner's share. The request is recorded first, so the
    /// "stopped" that follows is expected and says nothing. Nothing else calls `stopShare()`.
    @discardableResult
    func askZoomToStopOwnShare() -> ZoomSDKError? {
        ownShareStops.stopRequested(now: ProcessInfo.processInfo.systemUptime)
        return ZoomSDK.shared().getMeetingService()?.getASController().stopShare()
    }

    /// Forget the channel without touching Zoom (a refusal: there is nothing of ours to stop, or it ended already).
    func clearShareChannel() {
        shareChannelActive = false
        shareSender.onRefused = nil
        shareSender.onStopped = nil
        shareViewer.onFailedToStart = nil
        shareSender.attach(nil)
        shareSender.reset()
        shareAudio.disarm()
    }
}

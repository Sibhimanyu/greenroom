//
//  ZoomMeetingSDKClient+Recording.swift
//  Greenroom
//
//  Other people recording the meeting on their own computer.
//  Spec: docs/specs/participant-recording.md.
//
//  Zoom shows no window in custom UI mode, so a person's "ask to record" goes to
//  the record controller's delegate, ZoomSDKMeetingRecordDelegate
//  (ZoomSDKMeetingRecordController.h, `delegate` is an assigned property so the
//  client owns this object). Before this, nothing was listening and requests
//  went unanswered.
//
//  ZoomMeetingAudioFeed uses the same controller for startRawRecording and
//  stopRawRecording only; it never sets the delegate. Any record event the app
//  needs goes through ParticipantRecordingEvents, never a second delegate.
//
//  The protocol has no @optional, so every method is here; only the local
//  recording ones do anything.
//
import Foundation
import ZoomSDK

// MARK: - Events

@MainActor
final class ParticipantRecordingEvents: NSObject, ZoomSDKMeetingRecordDelegate {

    private(set) var requests = RecordRequestQueue()
    private(set) var recorders = LocalRecorders()
    /// Zoom's handlers, by request id. They are only good while Zoom keeps them.
    private var handlers: [String: ZoomSDKRequestLocalRecordingPrivilegeHandler] = [:]
    private var expiry: [String: Task<Void, Never>] = [:]
    private var made = 0

    /// Who is recording changed: redraw People and the tiles.
    var onChange: (() -> Void)?
    /// The queue changed: the island's notice follows it.
    var onRequestsChanged: (() -> Void)?
    /// Something worth a line in the status log.
    var onNote: ((String) -> Void)?
    /// Our own permission to record changed, or our role did (studio-recording R16.3, R16.5).
    /// The coordinator's `RecordPermissionRules` takes these; this is the one delegate, not a second.
    var onPrivilege: ((RecordPermissionRules.Event) -> Void)?

    static func log(_ message: String) { ZoomMeetingSDKClient.videoLog("Record: \(message)") }

    func install(on service: ZoomSDKMeetingService) {
        service.getRecordController().delegate = self
        Self.log("record delegate wired")
    }

    /// The meeting is over: nothing is answered, nothing stays marked.
    func reset() {
        requests.clear()
        handlers = [:]
        for (_, task) in expiry { task.cancel() }
        expiry = [:]
        let had = !recorders.ids.isEmpty
        recorders.reset()
        onRequestsChanged?()
        if had { onChange?() }
    }

    /// Someone left: their request has nothing to answer and their mark is gone.
    func usersLeft(_ ids: [UInt32]) {
        let gone = requests.drop(users: Set(ids))
        for r in gone { forget(r.id) }
        if !gone.isEmpty { onRequestsChanged?() }
        if recorders.left(ids) { onChange?() }
    }

    // MARK: Answering

    /// Allow or Deny from the notice. False when Zoom no longer has the request.
    @discardableResult
    func answer(_ id: String, allow: Bool) -> Bool {
        guard let request = requests.answer(id) else { return false }
        let handler = handlers[id]
        forget(id)
        let error = allow ? handler?.grantLocalRecordingPrivilege() : handler?.denyLocalRecordingPrivilege()
        let ok = error == ZoomSDKError_Success
        Self.log("\(allow ? "grant" : "deny") \(request.name) user=\(request.userID): \(ok ? "ok" : "refused (\(error.map { ZoomMeetingSDKClient.errorName($0) } ?? "no handler"))")")
        onNote?(allow ? RecordRequestWords.allowed(name: request.name) : RecordRequestWords.denied(name: request.name))
        onRequestsChanged?()
        return ok
    }

    private func forget(_ id: String) {
        handlers[id] = nil
        expiry.removeValue(forKey: id)?.cancel()
    }

    /// Spec: participant-recording R4.1. Sixty seconds from arrival is a no.
    private func scheduleExpiry(_ request: RecordRequest) {
        expiry[request.id]?.cancel()
        let wait = requests.secondsLeft(request, now: Date())
        let id = request.id
        expiry[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.expire()
        }
    }

    private func expire() {
        for r in requests.expire(now: Date()) {
            let handler = handlers[r.id]
            forget(r.id)
            let error = handler?.denyLocalRecordingPrivilege()
            Self.log("no answer from the host for \(r.name) user=\(r.userID): denied (\(error.map { ZoomMeetingSDKClient.errorName($0) } ?? "no handler"))")
            onNote?(RecordRequestWords.timedOut(name: r.name))
        }
        onRequestsChanged?()
    }

    // MARK: ZoomSDKMeetingRecordDelegate - the ones that matter

    func onLocalRecordingPrivilegeRequested(_ handler: ZoomSDKRequestLocalRecordingPrivilegeHandler?) {
        guard let handler else { return }
        made += 1
        let id = handler.requestId ?? "request-\(made)"
        let userID = UInt32(clamping: max(0, Int(handler.requesterId)))
        let request = RecordRequest(id: id, userID: userID, name: handler.requesterName ?? "", arrivedAt: Date())
        let replaced = requests.add(request)
        if let replaced { forget(replaced.id) }
        handlers[id] = handler
        // add keeps the first arrival, so the clock reads the stored request.
        if let stored = requests.pending.first(where: { $0.id == id }) { scheduleExpiry(stored) }
        Self.log("request from \(request.name) user=\(userID) id=\(id)\(replaced == nil ? "" : " (asked again)")")
        onRequestsChanged?()
    }

    func onLocalRecord(_ status: ZoomSDKRecordingStatus, userID: UInt32) {
        let state: LocalRecordingState
        switch status {
        case ZoomSDKRecordingStatus_Start: state = .start
        case ZoomSDKRecordingStatus_Pause: state = .pause
        case ZoomSDKRecordingStatus_Stop: state = .stop
        case ZoomSDKRecordingStatus_Connecting: state = .connecting
        case ZoomSDKRecordingStatus_Fail: state = .fail
        case ZoomSDKRecordingStatus_DiskFull: state = .diskFull
        default: state = .none
        }
        Self.log("local recording user=\(userID) status=\(status.rawValue)")
        if recorders.report(state, user: userID) { onChange?() }
    }

    // MARK: Deliberate no-ops (protocol has no @optional)

    func onRecord2MP4Done(_ success: Bool, path recordPath: String) {}
    func onRecord2MP4Progressing(_ percentage: Int32) {}
    func onCloudRecordingStatus(_ status: ZoomSDKRecordingStatus) {}
    /// Spec: studio-recording R16.3, R16.5. Our own right to record changed.
    func onRecordPrivilegeChange(_ canRec: Bool) {
        Self.log("record privilege now \(canRec ? "granted" : "not granted")")
        onPrivilege?(canRec ? .privilegeGranted : .privilegeRevoked)
        onChange?()
    }
    func onCustomizedRecordingSourceReceived(_ helper: CustomizedRecordingLayoutHelper) {}
    /// Spec: studio-recording R16.3, R16.4. The host's answer to our ask. Silence is a no.
    func onLocalRecordingPrivilegeRequest(_ status: ZoomSDKRequestLocalRecordingStatus) {
        Self.log("our ask to record: status=\(status.rawValue)")
        switch status {
        case ZoomSDKRequestLocalRecordingStatus_Granted: onPrivilege?(.privilegeGranted)
        default: onPrivilege?(.privilegeDenied)
        }
    }

    /// Our role changed (made co-host, host handed over): the rules re-read it.
    func noteRoleChange(_ role: RecordPermissionRules.Role) { onPrivilege?(.roleChanged(role)) }
    func onCloudRecordingStorageFull(_ gracePeriodDate: time_t) {}
    func onRequestCloudRecordingResponse(_ status: ZoomSDKRequestStartCloudRecordingStatus) {}
    func onStartCloudRecordingRequested(_ handler: ZoomSDKRequestStartCloudRecordingHandler?) {}
    func onEnableAndStartSmartRecordingRequested(_ handler: ZoomSDKRequestEnableAndStartSmartRecordingHandler?) {}
    func onSmartRecordingEnableActionCallback(_ handler: ZoomSDKSmartRecordingEnableActionHandler?) {}
}

// MARK: - The client's side: asking Zoom

extension ZoomMeetingSDKClient {

    private var recordController: ZoomSDKMeetingRecordController? {
        ZoomSDK.shared().getMeetingService()?.getRecordController()
    }

    /// We are host or co-host and Zoom lets us change who may record. False when the
    /// account has Record to computer files off. Spec: participant-recording R8.1.
    var canManageRecording: Bool {
        recordController?.canAllowDisallowRecording() == ZoomSDKError_Success
    }

    /// Zoom says this person may record on their own computer.
    func mayRecordLocally(userID: UInt32) -> Bool {
        recordController?.isSupportLocalRecording(userID) == ZoomSDKError_Success
    }

    /// Spec: participant-recording R8.6.
    func allowLocalRecording(_ allow: Bool, userID: UInt32) -> Bool {
        recordController?.allowLocalRecording(allow, user: userID) == ZoomSDKError_Success
    }
}

// MARK: - Asking the host to let us record (studio-recording R16)

extension ZoomMeetingSDKClient {

    /// Host, co-host or participant, as Zoom says right now.
    var recordRole: RecordPermissionRules.Role {
        if endsForAll { return .host }
        let me = ZoomSDK.shared().getMeetingService()?.getMeetingActionController().getMyself()
        return me?.getUserRole() == UserRole_CoHost ? .cohost : .participant
    }

    /// `canStartRawRecording` and `isSupportRequestLocalRecordingPrivilege`, asked once.
    func recordProbe() -> (canStart: Bool, supportAsk: Bool) {
        let controller = recordController
        return (controller?.canStartRawRecording() == ZoomSDKError_Success,
                controller?.isSupportRequestLocalRecordingPrivilege() == ZoomSDKError_Success)
    }

    /// Sends the ask; the host sees Zoom's Allow/Deny and the answer comes back through
    /// `ParticipantRecordingEvents.onPrivilege`. False when Zoom would not send it.
    @discardableResult
    func requestRecordingPrivilege() -> Bool {
        let r = recordController?.requestLocalRecordingPrivilege()
        ParticipantRecordingEvents.log("ask the host to allow recording: \(r.map { ZoomMeetingSDKClient.errorName($0) } ?? "no controller")")
        return r == ZoomSDKError_Success
    }
}

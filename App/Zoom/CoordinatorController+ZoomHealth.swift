//
//  CoordinatorController+ZoomHealth.swift
//  Greenroom
//
//  The Meeting SDK sign-in is the Mac's check of the person's own Zoom app keys (it runs when Start warms up and when a meeting
//  starts). Its answer is kept as `zoomOwnAppHealth` and told to the account (docs/specs/connect-when-needed.md CM31), so the Mac and
//  the web both say "Zoom turned down your own Zoom app" with Remove. Rules: ZoomPresenceRules.
//
import Foundation
import ZoomSDK

extension CoordinatorController {
    /// `ZoomMeetingSDKClient.ensureReady`, noting whether Zoom accepted the person's own keys.
    func ensureZoomSDKReady(signer: ZoomMeetingSDKClient.Signer) async throws {
        var own = false
        if case .local = signer { own = true }
        do {
            try await zoomChatClient.ensureReady(signer: signer)
            noteZoomHealth(ZoomPresenceRules.health(afterSuccessUsingOwnKeys: own, before: zoomOwnAppHealth))
        } catch {
            var failure = ZoomPresenceRules.AuthFailure.other
            if let e = error as? ZoomMeetingSDKError {
                switch e {
                case .jwtGenerationFailed: failure = .keysRefused
                case .authRejected(let code):
                    if code == ZoomSDKAuthError_KeyOrSecretWrong || code == ZoomSDKAuthError_JwtTokenWrong
                        || code == ZoomSDKAuthError_KeyOrSecretEmpty || code == ZoomSDKAuthError_AccountNotEnableSDK { failure = .keysRefused }
                default: break
                }
            }
            noteZoomHealth(ZoomPresenceRules.health(afterFailure: failure, usingOwnKeys: own, before: zoomOwnAppHealth))
            throw error
        }
    }

    private func noteZoomHealth(_ h: ZoomPresenceRules.Health) {
        guard h != zoomOwnAppHealth else { return }
        zoomOwnAppHealth = h
        objectWillChange.send()
        ConnectionsStore.shared.zoomPresenceChanged()
    }

    /// The own-app problem to show, if any: this Mac's last try, or the account's verdict (another Mac, or the web).
    var zoomOwnAppProblem: Bool {
        guard zoomRoute.usesGreenroomApp == false, ConnectionsStore.shared.localSet(.zoom) else { return false }
        return ZoomPresenceRules.showsBroken(local: zoomOwnAppHealth, account: ConnectionsStore.shared.listing?.row(.zoom)?.problem)
    }
}

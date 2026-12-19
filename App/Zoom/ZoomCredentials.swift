//
//  ZoomCredentials.swift
//  Greenroom
//
//  Where Zoom credentials come from. THE one place that decides.
//  `ZoomRouteRules.route` picks ONE route and Start takes both halves from
//  it: signed in with Zoom (REST as the person, the JWT from the signing
//  function) or your own Zoom apps (the pasted S2S app and SDK keys).
//  Settings' choice (`prefersSignIn`) IS the route (owner, 2026-11-26): a
//  chosen way that is not ready makes Start say what is missing, never fall
//  back to the other. Settings, Home, Start and the session log all read
//  this, so none of them can disagree with Start.
//
//  The coordinator owns the typed fields and the choice (Settings binds to
//  them); this module reads them through two closures, so there is no copy
//  to drift. Interface: `route`, `restSource`, `access` (nil = no Zoom),
//  `hostingReady`, `sdkReady`, `sdkSigner()`, `missingText`. Credentials
//  handling is unchanged from when it lived in the coordinator.
//
import Foundation

@MainActor
final class ZoomCredentials {
    let user: ZoomUserAuth
    private let keys: () -> ZoomOwnKeys
    private let prefersSignIn: () -> Bool

    init(user: ZoomUserAuth, keys: @escaping () -> ZoomOwnKeys, prefersSignIn: @escaping () -> Bool) {
        self.user = user
        self.keys = keys
        self.prefersSignIn = prefersSignIn
    }

    var ownKeys: ZoomOwnKeys { keys() }

    var routeFacts: ZoomRouteFacts {
        let k = keys()
        return ZoomRouteFacts(signedIn: user.isSignedIn,
                              accountName: user.profile?.name ?? "",
                              accountEmail: user.profile?.email ?? "",
                              endpointSet: !ZoomOAuth.sdkSignatureEndpoint.isEmpty,
                              ownSDKComplete: k.sdkComplete,
                              ownS2SComplete: k.s2sComplete,
                              sdkClientID: k.sdkClientID,
                              prefersSignIn: prefersSignIn(),
                              signInComingSoon: ZoomSignInAvailability.isComingSoon)
    }

    /// The route Start will use right now.
    var route: ZoomRoute { ZoomRouteRules.route(routeFacts) }

    /// What Settings -> Connections -> Zoom shows for the chosen way (`ZoomRouteChoiceRules`).
    var routeChoice: ZoomRouteChoice {
        let k = keys()
        return ZoomRouteChoiceRules.choice(ZoomRouteChoiceFacts(
            route: routeFacts,
            ownSDKStarted: k.sdkStarted,
            ownS2SStarted: k.s2sStarted,
            signingIn: user.phase == .signingIn))
    }

    var restSource: ZoomCredentialRules.RESTSource {
        let facts = routeFacts
        return ZoomAccountRules.restSource(route: ZoomRouteRules.route(facts), facts: facts)
    }

    /// nil when neither a Zoom sign-in nor pasted S2S credentials exist.
    var access: ZoomRESTAccess? {
        switch restSource {
        case .signedIn: return .signedIn(user)
        case .ownApps:
            let k = keys()
            return .ownApps(accountID: k.s2sAccountID, clientID: k.s2sClientID, clientSecret: k.s2sClientSecret)
        case .none: return nil
        }
    }

    /// Can Greenroom create, list and host meetings right now?
    var hostingReady: Bool { restSource != .none }

    /// The SDK's JWT follows the same route as REST.
    var sdkAuthChoice: ZoomCredentialRules.SDKAuth { ZoomRouteRules.sdkAuth(route) }

    /// Can the Meeting SDK be authorised right now?
    var sdkReady: Bool { sdkAuthChoice == .worker || sdkAuthChoice == .ownKeys }

    /// Why Start can't run, in the route's words.
    var missingText: String {
        ZoomRouteWords.line(route) + " Settings (\u{2318},) \u{2192} Connections \u{2192} Zoom."
    }

    /// How the SDK gets its JWT, or the plain-words reason it can't.
    func sdkSigner() throws -> ZoomMeetingSDKClient.Signer {
        switch sdkAuthChoice {
        case .ownKeys:
            let k = keys()
            return .local(clientID: k.sdkClientID, clientSecret: k.sdkClientSecret)
        case .worker:
            let user = self.user
            let identity = user.profile.map { $0.accountID + "/" + $0.id } ?? "signed-in"
            return .fetched(identity: identity) {
                try await user.sdkSignature(endpoint: ZoomOAuth.sdkSignatureEndpoint)
            }
        case .notFinished:
            throw NSError(domain: "Greenroom", code: 25, userInfo: [NSLocalizedDescriptionKey: ZoomCredentialRules.notFinishedText])
        case .missingKeys:
            throw NSError(domain: "Greenroom", code: 21, userInfo: [NSLocalizedDescriptionKey: missingText])
        }
    }
}

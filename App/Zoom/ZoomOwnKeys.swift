//
//  ZoomOwnKeys.swift
//  Greenroom
//
//  The pasted keys of "your own Zoom apps" as one plain value, and the pure
//  rules over them: which halves are filled in, and which REST source answers
//  when the route has no usable way. The Keychain sits behind `storedSecret`
//  (a lookup closure) so the rules are tested without it; secrets are only
//  ever asked about as present / absent, never copied or printed here.
//  Foundation only.
//
import Foundation

// Spec: studio-recording R-arch (account-meetings refactor, behaviour-preserving)

struct ZoomOwnKeys {
    var sdkClientID: String
    var sdkClientSecret: String
    var s2sAccountID: String
    var s2sClientID: String
    var s2sClientSecret: String
    /// The secrets have been copied from the Keychain into the fields above.
    var secretsLoaded: Bool
    /// Whether the Keychain holds a non-empty secret under this item name
    /// (`SecretStore.get` in the app). Asked only before the lazy load.
    var storedSecretPresent: (String) -> Bool

    static let sdkSecretItem = "zoomSDKClientSecret"
    static let s2sSecretItem = "zoomS2SClientSecret"

    /// A secret counts once it is stored, even before the lazy load reads it,
    /// so Home's readiness and Settings' line are right from launch.
    func secretPresent(_ value: String, item: String) -> Bool {
        if secretsLoaded { return !value.isEmpty }
        return storedSecretPresent(item)
    }

    var sdkSecretPresent: Bool { secretPresent(sdkClientSecret, item: Self.sdkSecretItem) }
    var s2sSecretPresent: Bool { secretPresent(s2sClientSecret, item: Self.s2sSecretItem) }

    var sdkComplete: Bool { !sdkClientID.isEmpty && sdkSecretPresent }
    var s2sComplete: Bool { !s2sAccountID.isEmpty && !s2sClientID.isEmpty && s2sSecretPresent }
    var complete: Bool { sdkComplete && s2sComplete }

    /// Anything of the Meeting app / the Hosting app typed yet (Settings' "started" lines).
    var sdkStarted: Bool { !sdkClientID.isEmpty || sdkSecretPresent }
    var s2sStarted: Bool { !s2sAccountID.isEmpty || !s2sClientID.isEmpty || s2sSecretPresent }
}

enum ZoomAccountRules {
    /// REST follows the route. With no usable route the chosen way still answers if its REST
    /// half works, so a half set-up account can be listed and tested, but never the way that
    /// is not chosen. While Sign in with Zoom is coming soon a saved sign-in choice never answers.
    static func restSource(route: ZoomRoute, facts: ZoomRouteFacts) -> ZoomCredentialRules.RESTSource {
        if route.isUsable { return ZoomRouteRules.restSource(route) }
        if facts.choosesSignIn { return facts.signedIn ? .signedIn : .none }
        return facts.ownS2SComplete ? .ownApps : .none
    }
}

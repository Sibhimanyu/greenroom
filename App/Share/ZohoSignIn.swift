//
//  ZohoSignIn.swift
//  Greenroom
//
//  The browser half of "Sign in with Zoho": an ASWebAuthenticationSession on accounts.zoho.com that comes back to
//  greenroom://oauth/zoho (spec W3). The decisions (address, callback reading, PKCE) are in ZohoRules.swift.
//  Also where the client id and the optional client secret are read from the app bundle (W7).
//
import AppKit
import AuthenticationServices

/// `Contents/Resources/ZohoOAuth.plist`, written at build time from `Config/Secrets.xcconfig` (see project.yml). An
/// empty or missing secret means no `client_secret` is sent.
enum ZohoCredentials {
    private static let plist: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "ZohoOAuth", withExtension: "plist"),
              let d = NSDictionary(contentsOf: url) as? [String: Any] else { return [:] }
        return d
    }()

    static var clientID: String {
        let v = (plist["ClientID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.isEmpty ? ZohoConfig.defaultClientID : v
    }

    static var clientSecret: String { (plist["ClientSecret"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
}

@MainActor
final class ZohoSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    struct Result { var callback: ZohoCallback; var verifier: String }

    func authenticate(clientID: String) async -> Result {
        let verifier = ZohoPKCE.verifier(from: ZohoPKCE.randomBytes())
        let state = ZohoAuthRules.randomState()
        let url = ZohoAuthRules.authURL(clientID: clientID, state: state, challenge: ZohoPKCE.challenge(for: verifier))
        let callback: ZohoCallback = await withCheckedContinuation { continuation in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: ZohoConfig.callbackScheme) { returned, error in
                if let returned {
                    continuation.resume(returning: ZohoAuthRules.parseCallback(returned, expectedState: state))
                } else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    continuation.resume(returning: .cancelled)
                } else {
                    continuation.resume(returning: .failed(error?.localizedDescription ?? "The sign-in did not finish."))
                }
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            session = s
            if !s.start() { continuation.resume(returning: .failed("The sign-in could not start.")) }
        }
        session = nil
        return Result(callback: callback, verifier: verifier)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }
}

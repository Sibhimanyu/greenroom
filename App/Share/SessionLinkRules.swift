//
//  SessionLinkRules.swift
//  Greenroom
//
//  `greenroom-rooms://session?id=<id>` (the web page's "Edit in Greenroom", workdrive-sharing.md W155): which id a link carries, and what
//  the Mac does with it once it knows who is signed in and what the library holds. Foundation only.
//
import Foundation

enum SessionLinkRules {
    /// The library id in a `greenroom-rooms://session?id=` link; nil for any other link or a malformed id.
    static func sessionID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == AppIdentity.linkScheme, url.host?.lowercased() == "session" else { return nil }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value ?? ""
        return id.range(of: "^m?[0-9]{1,24}$", options: .regularExpression) != nil ? id : nil
    }

    /// What to do with a link.
    enum Step: Equatable {
        /// The session is in this account's library: open it.
        case open
        /// Not signed in: say so, keep the link, carry on after sign-in.
        case signIn
        /// Signed in, the library answered, and this session is not in it: this account has no access.
        case notShared
        /// Signed in but the library could not be read (offline): try again, not a verdict.
        case unreachable
        /// Can edit, and this account has not connected WorkDrive: connect it first (option C, W156).
        case connectWorkDrive
    }

    static func step(signedIn: Bool, listLoaded: Bool, listProblem: String?, hasRow: Bool, needsWorkDrive: Bool = false) -> Step {
        guard signedIn else { return .signIn }
        if hasRow { return needsWorkDrive ? .connectWorkDrive : .open }
        if !listLoaded || listProblem != nil { return .unreachable }
        return .notShared
    }

    enum Button: Equatable { case signIn, switchAccount, tryAgain, connectWorkDrive }

    /// The banner on the Sessions page for a link that did not open: its words and the one button.
    struct Notice: Equatable {
        var sessionID: String
        var title: String
        var text: String
        var button: Button
        var buttonTitle: String
    }

    /// `email` is the signed-in account (empty while the Mac is still asking the service who it is).
    static func notice(for step: Step, sessionID: String, email: String) -> Notice? {
        switch step {
        case .open: return nil
        case .signIn:
            return Notice(sessionID: sessionID, title: "Sign in to open this session",
                          text: "Sign in with the account the session was shared with. It opens as soon as you are in.",
                          button: .signIn, buttonTitle: "Sign in")
        case .notShared:
            let who = email.isEmpty ? "this account" : email
            return Notice(sessionID: sessionID, title: "This session is not shared with \(who)",
                          text: "Sign in with the email address the host shared it with. Switching signs out of \(who) first.",
                          button: .switchAccount, buttonTitle: "Switch account")
        case .connectWorkDrive:
            return Notice(sessionID: sessionID, title: "Connect WorkDrive to edit",
                          text: "Editing a session shared with you needs your own Zoho WorkDrive, where the host shares the folder. Connect it once; the session opens as soon as it is.",
                          button: .connectWorkDrive, buttonTitle: "Connect WorkDrive")
        case .unreachable:
            return Notice(sessionID: sessionID, title: "Couldn\u{2019}t reach Greenroom",
                          text: "Check the connection, then try again.", button: .tryAgain, buttonTitle: "Try again")
        }
    }

    /// The addresses an onward share may add: split on commas, spaces and semicolons, lower-cased, no repeats, nobody who already has
    /// access; `invalid` are the pieces that are not an email address.
    static func parseEmails(_ text: String, existing: [String]) -> (valid: [String], invalid: [String]) {
        let have = Set(existing.map { $0.lowercased() })
        var valid: [String] = [], invalid: [String] = []
        let pieces = text.components(separatedBy: CharacterSet(charactersIn: ", ;\n\t")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for p in pieces {
            let e = p.lowercased()
            if e.range(of: "^[a-z0-9._+\\-]{1,64}@[a-z0-9.\\-]{1,190}\\.[a-z]{2,24}$", options: .regularExpression) == nil { invalid.append(p); continue }
            if !have.contains(e), !valid.contains(e) { valid.append(e) }
        }
        return (valid, invalid)
    }
}

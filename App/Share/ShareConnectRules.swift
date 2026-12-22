//
//  ShareConnectRules.swift
//  Greenroom
//
//  Connect when needed, on the Mac (docs/specs/connect-when-needed.md CM10 to CM20): the Share sheet asks for what is missing at the
//  moment Share is pressed, inside the sheet, and then carries on by itself. This file is the pure half (Tests/ShareConnectTests.swift):
//    - the step Share is on (share, sign in, connect WorkDrive, waiting) and the words of its button;
//    - when a share that was waiting for a sign-in or a connection goes ahead;
//    - what the service answered about each invitation email (`InviteDelivery`) and the line under each person: Sent / Sent from
//      Greenroom's address + "Allow Zoho Mail" / Didn't send + Copy link, and which ones are sent again once Mail is allowed;
//    - the line under an editor whose WorkDrive access is not there yet (the web's wording, `editorLine`).
//  Foundation only. `ShareModalViews` draws it; `ShareController` and `ShareEngine` carry it out.
//
import Foundation

/// What the service said about one invitation email (`delivery` in the share answer; server/questions/appsail/share-mail.js).
struct InviteDelivery: Equatable, Codable {
    enum Mail: String, Codable, Equatable {
        /// From the sharer's own Zoho Mail.
        case sent
        /// From Greenroom's own address (the sharer has not allowed Zoho Mail).
        case sentFallback = "sent_fallback"
        /// No way to send: Zoho Mail is off and Greenroom has no sender.
        case notSetUp = "not_set_up"
        case failed
    }
    var email: String
    var mail: Mail
    /// The address it left from, when the service said.
    var via: String?
}

enum ShareConnectRules {
    // MARK: The step Share is on

    enum Step: Equatable {
        /// Signed in and connected: Share does it.
        case share
        /// Not signed in: the button signs in, then the share goes on.
        case signIn
        /// Signed in, no WorkDrive: the button connects it, then the share goes on.
        case connect
        /// The browser is open for the sign-in or the connection; the sheet carries on when it is done.
        case waitingSignIn, waitingConnect
        /// The Greenroom service has no Zoho client: nothing the person can do here.
        case notSetUp
        case checking
    }

    static func step(readiness: ShareReadiness, signingIn: Bool) -> Step {
        switch readiness {
        case .ready: return .share
        case .signedOut: return signingIn ? .waitingSignIn : .signIn
        case .needsWorkDrive: return .connect
        case .connecting: return .waitingConnect
        case .notSetUp: return .notSetUp
        case .checking: return .checking
        }
    }

    /// The primary button's words. `pending`: people on the list who are not shared with yet.
    static func primaryTitle(_ step: Step, pending: Int) -> String {
        switch step {
        case .signIn: return "Sign in to share"
        case .connect: return "Connect WorkDrive to share"
        case .waitingSignIn: return "Signing in\u{2026}"
        case .waitingConnect: return "Connecting\u{2026}"
        case .share, .notSetUp, .checking: return ShareModalRules.shareTitle(pending: pending)
        }
    }

    /// The reason the button is off for a step (nil: it can be pressed). A missing sign-in or connection is never a reason: the button
    /// is the way forward. Only the wait for the browser and a server with no Zoho client are.
    static func stepReason(_ step: Step) -> String? {
        switch step {
        case .waitingSignIn: return "Finish signing in in your browser. This sheet carries on when you are back."
        case .waitingConnect: return "Finish connecting WorkDrive in your browser. This sheet carries on when you are back."
        case .notSetUp: return CloudRules.notSetUpReason
        case .checking: return "Checking your account. One moment."
        case .share, .signIn, .connect: return nil
        }
    }

    /// A share that waited for a sign-in or a connection goes ahead the moment the sheet is ready, once.
    static func shouldResume(waiting: Bool, readiness: ShareReadiness) -> Bool { waiting && readiness == .ready }

    /// What the upload area says: a session not in the cloud yet is uploaded first, and the share follows by itself.
    static func uploadHeadline(inCloud: Bool, sharing: Bool) -> String {
        if !inCloud { return "Uploading to the cloud first" }
        return sharing ? "Updating the cloud copy" : "Uploading"
    }
    static let uploadFirstNote = "It is shared the moment it is there. You can close this: it carries on."

    // MARK: After a failed share: the connection ran out in the middle

    /// A problem that stops everything until the person signs in or connects again; the share is carried on after (not a raw error).
    static func interruptedByConnection(_ p: ShareProblem) -> Bool {
        switch p {
        case .signedOut, .notConnected, .reconnect: return true
        default: return false
        }
    }

    // MARK: Delivery: what happened to each invitation email

    enum DeliveryTone: Equatable { case ok, warn, bad }
    enum DeliveryAction: Equatable {
        /// "Allow Zoho Mail" (the connect page asking for the Mail permission).
        case allowMail
        case copyLink
        case tryAgain
    }
    struct DeliveryLine: Equatable {
        var text: String
        var tone: DeliveryTone
        var action: DeliveryAction?
        var actionTitle: String? {
            switch action {
            case .allowMail: return MailNotice.allowTitle
            case .copyLink: return "Copy link"
            case .tryAgain: return "Try again"
            case nil: return nil
            }
        }
    }

    /// The line under a person. `mailBlocked`: the sender's organisation refuses Greenroom Zoho Mail (`Greenroom.mail.blocked`):
    /// plain words, no Allow button (it would only loop). `mailOn`: Zoho Mail is already allowed, so a fallback is about to be
    /// sent again by itself and needs no button.
    static func deliveryLine(_ d: InviteDelivery, mailBlocked: Bool, mailOn: Bool) -> DeliveryLine {
        switch d.mail {
        case .sent:
            return DeliveryLine(text: "Sent", tone: .ok, action: nil)
        case .sentFallback:
            let from = d.via.flatMap { $0.isEmpty ? nil : $0 } ?? "Greenroom\u{2019}s address"
            let text = "Sent from \(from)"
            if mailBlocked { return DeliveryLine(text: text + ". Your organisation doesn\u{2019}t allow Greenroom to send from your mail.", tone: .ok, action: nil) }
            return DeliveryLine(text: text, tone: .ok, action: mailOn ? nil : .allowMail)
        case .notSetUp, .failed:
            let text = "Didn\u{2019}t send. Copy the link and send it yourself."
            if d.mail == .failed && !mailBlocked { return DeliveryLine(text: text, tone: .bad, action: .copyLink) }
            return DeliveryLine(text: text, tone: .warn, action: .copyLink)
        }
    }

    /// Who is sent again from the sender's own address once Zoho Mail is allowed: the invitations that left from Greenroom's address
    /// or did not leave. In the order given. `listed`: who the service still has on the session; nobody else is sent to.
    static func fallbackResend(_ deliveries: [String: InviteDelivery], order: [String], listed: Set<String>) -> [String] {
        order.filter { e in
            guard listed.contains(e.lowercased()), let d = deliveries[e.lowercased()] else { return false }
            return d.mail != .sent
        }
    }

    /// The service's share answer (`{..., delivery: {email, mail, via?}}`): nil when it says nothing about email (an older service,
    /// or a person who already had access).
    static func decodeDelivery(_ data: Data) -> InviteDelivery? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = o["delivery"] as? [String: Any],
              let email = d["email"] as? String, let m = d["mail"] as? String, let mail = InviteDelivery.Mail(rawValue: m) else { return nil }
        let via = d["via"] as? String
        return InviteDelivery(email: email, mail: mail, via: via?.isEmpty == false ? via : nil)
    }

    // MARK: Editors: the line under a person who can edit

    struct EditorLine: Equatable {
        var text: String
        /// "Reconnect": the owner's own connect.
        var action: String?
    }

    /// Under a Can edit person in the owner's sheet, the web's wording (`R.editorLine`): `needsConnect` is words only; `ownerOffline` is
    /// the owner's own reconnect. Every other state is `DirectEditRules.grantLine`'s.
    static func editorLine(_ state: EditGrantState, name: String) -> EditorLine? {
        let who = name.isEmpty ? "They" : name
        switch state {
        case .needsConnect: return EditorLine(text: "\(who) needs to connect WorkDrive. We\u{2019}ll set it up when they do.", action: nil)
        case .ownerOffline: return EditorLine(text: "Reconnect your WorkDrive to finish giving \(who) access.", action: "Reconnect")
        default: return nil
        }
    }

    // MARK: Looking again

    /// WorkDrive's state is asked again every 30 seconds while Settings or the Share sheet is open, and when the app comes to the front.
    static let refreshEvery: TimeInterval = 30
    /// A look is due when none was made yet, the interval has passed, or the app was just activated (then at least 2 s after the last).
    static func refreshDue(last: Date?, now: Date, activated: Bool) -> Bool {
        guard let last else { return true }
        let gap = now.timeIntervalSince(last)
        return activated ? gap >= 2 : gap >= refreshEvery
    }
}

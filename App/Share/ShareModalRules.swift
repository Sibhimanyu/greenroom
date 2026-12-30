//
//  ShareModalRules.swift
//  Greenroom
//
//  Pure rules (Tests/ShareModalRulesTests.swift) for the one Share modal, the one-click Save to cloud and the chooser cards
//  (docs/specs/workdrive-sharing.md W120 to W129): whether sharing can start (signed in, WorkDrive connected), what the Add
//  field does with what was typed, who is listed, why the Share button is off, the words for storing / uploading / shared,
//  and the confirmation dialogs' words. Foundation only: no app types.
//
import Foundation

/// What this account can do about the cloud right now, from the sign-in and the WorkDrive connection.
enum ShareReadiness: Equatable {
    /// The WorkDrive question has not been answered yet.
    case checking
    case signedOut
    /// The Greenroom service has no Zoho client yet.
    case notSetUp
    case needsWorkDrive
    /// Zoho's page is open in the browser.
    case connecting
    case ready
}

/// `ShareController.Connection` without its app types.
enum ShareConnectionKind: Equatable {
    case unknown, notSetUp, notConnected, connecting, connected
}

/// One person on the list: someone who has the session, or someone about to.
struct SharePersonRow: Identifiable, Equatable {
    var email: String
    var role: ShareRole
    /// Host: no menu, no remove.
    var isHost = false
    /// Not shared yet: the list is a draft until Share is pressed.
    var isPending = false
    /// The plain line under a Can edit person whose WorkDrive access is not active (W172); nil when active or not said.
    var grantLine: String?
    /// The line is a problem (Zoho refused), not a wait.
    var grantIsProblem = false
    /// A button beside the line ("Reconnect": the owner's own WorkDrive connect); nil for words only.
    var grantAction: String?
    /// What happened to this person's invitation email (Sent / Sent from Greenroom's address / Didn't send); nil when not known.
    var delivery: ShareConnectRules.DeliveryLine?
    /// A Can view person's section limit; nil is the whole session (sections.md SC12).
    var scope: SharePersonScope?
    var id: String { email.lowercased() }
}

/// What the Add field did with a text.
struct ShareEntryResult: Equatable {
    var added: [String] = []
    /// What stays in the field (an address that was refused).
    var leftover = ""
    var message: String?
}

/// What the modal is showing below the people.
enum ShareModalPhase: Equatable {
    case form
    case uploading(fraction: Double, doneBytes: Int64, totalBytes: Int64, paused: Bool)
    case shared(people: Int)
    case failed(String)
}

enum ShareModalRules {
    // MARK: ready or not

    static func readiness(signedIn: Bool, connection: ShareConnectionKind) -> ShareReadiness {
        guard signedIn else { return .signedOut }
        switch connection {
        case .unknown: return .checking
        case .notSetUp: return .notSetUp
        case .notConnected: return .needsWorkDrive
        case .connecting: return .connecting
        case .connected: return .ready
        }
    }

    /// What "Save to cloud" does when pressed: upload at once, or ask for what is missing in a small modal.
    enum CloudStart: Equatable { case upload, askToSignIn, askToConnect, notSetUp, wait }

    static func cloudStart(_ r: ShareReadiness) -> CloudStart {
        switch r {
        case .ready: return .upload
        case .signedOut: return .askToSignIn
        case .needsWorkDrive, .connecting: return .askToConnect
        case .notSetUp: return .notSetUp
        case .checking: return .wait
        }
    }

    // MARK: what the modal says when something is missing

    static func missingTitle(_ r: ShareReadiness) -> String {
        switch r {
        case .signedOut: return "Sign in to Greenroom"
        case .needsWorkDrive, .connecting: return "Connect your WorkDrive"
        case .notSetUp: return "The cloud is not set up yet"
        case .checking: return "Checking your account\u{2026}"
        case .ready: return ""
        }
    }

    static func missingBody(_ r: ShareReadiness) -> String {
        switch r {
        case .signedOut: return "Sharing goes by email, so you sign in to Greenroom first. It opens in your browser and brings you back here."
        case .needsWorkDrive: return "The session is stored in your own Zoho WorkDrive. Connect it once. The people you share with never need WorkDrive."
        case .connecting: return "Finish connecting in your browser. This window carries on when it is done."
        case .notSetUp: return CloudRules.notSetUpReason
        case .checking: return "One moment."
        case .ready: return ""
        }
    }

    /// The button in the missing-state panel (nil when nothing can be pressed).
    static func missingButton(_ r: ShareReadiness) -> String? {
        switch r {
        case .signedOut: return "Sign in to Greenroom"
        case .needsWorkDrive: return "Connect WorkDrive"
        default: return nil
        }
    }

    // MARK: words

    static let storedLine = "Stored in your WorkDrive \u{B7} only people you add can open it"
    static let roleHelp = "Can view: they watch and read. Can edit: their saved versions appear for you and everyone else. Your own copy is never changed."
    static let noteHelp = "A note goes with the invitation."

    /// "48 min", "1 h 5 min", "Under a minute" (nil: unknown).
    static func lengthWords(_ seconds: Double?) -> String? {
        guard let s = seconds, s > 0 else { return nil }
        if s < 60 { return "Under a minute" }
        let m = Int((s / 60).rounded())
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// The header's small line: "48 min · Editable session".
    static func headerLine(length: Double?) -> String {
        [lengthWords(length), "Editable session"].compactMap { $0 }.joined(separator: " \u{B7} ")
    }

    /// "12.4 MB of 38 MB · 32%", or "Paused while a recording runs · 32%".
    static func uploadLine(fraction: Double, done: Int64, total: Int64, paused: Bool) -> String {
        let pct = "\(Int(min(max(fraction, 0), 1) * 100))%"
        if paused { return "Paused while a recording runs \u{B7} \(pct)" }
        guard total > 0 else { return "Getting ready\u{2026}" }
        return "\(ShareSizeRules.bytesLine(done)) of \(ShareSizeRules.bytesLine(total)) \u{B7} \(pct)"
    }

    static func sharedLine(people: Int) -> String {
        "Shared with \(ShareAgoRules.people(people)). They open it from Shared with me in Greenroom."
    }

    /// The address of the session's page on the web (the portal), nil until the session exists on the service.
    static func pageLink(origin: String, sessionID: String?) -> String? {
        guard let id = sessionID, !id.isEmpty else { return nil }
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))
        return origin + "/app/session/?id=" + (id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id)
    }

    // MARK: the Add field

    /// Whether the text holds an address that Add or Return would take.
    static func canAdd(_ text: String) -> Bool { !ShareEmailRules.parse(text).valid.isEmpty }

    /// Return or Add: the valid addresses join the draft; a refused one stays in the field with the reason.
    static func enter(_ text: String, existing: [String], ownEmail: String?) -> ShareEntryResult {
        let parsed = ShareEmailRules.parse(text)
        var out = ShareEntryResult()
        var notes: [String] = []
        func has(_ list: [String], _ e: String) -> Bool { list.contains { $0.caseInsensitiveCompare(e) == .orderedSame } }
        for e in parsed.valid {
            if let own = ownEmail, own.caseInsensitiveCompare(e) == .orderedSame {
                notes.append("\(e) is you. The session is already yours.")
            } else if has(existing, e) {
                notes.append("\(e) is already on the list.")
            } else {
                out.added.append(e)
            }
        }
        if !parsed.invalid.isEmpty {
            out.leftover = parsed.invalid.joined(separator: ", ")
            notes.insert(parsed.invalid.count == 1
                         ? "\u{201C}\(parsed.invalid[0])\u{201D} is not an email address."
                         : "These are not email addresses: \(parsed.invalid.joined(separator: ", ")).", at: 0)
        }
        out.message = notes.first
        return out
    }

    // MARK: the list

    /// The host first, then people who have it, then the draft; nobody twice.
    static func rows(host: String?, existing: [(email: String, role: ShareRole)], draft: [(email: String, role: ShareRole)],
                     grants: [String: EditGrant] = [:], scopes: [String: SharePersonScope] = [:],
                     deliveries: [String: InviteDelivery] = [:], mailBlocked: Bool = false, mailOn: Bool = false) -> [SharePersonRow] {
        var out: [SharePersonRow] = []
        func has(_ e: String) -> Bool { out.contains { $0.email.caseInsensitiveCompare(e) == .orderedSame } }
        if let host, !host.isEmpty { out.append(SharePersonRow(email: host, role: .editor, isHost: true)) }
        for p in existing where !has(p.email) {
            var row = SharePersonRow(email: p.email, role: p.role)
            if p.role == .editor, let g = grants[p.email.lowercased()] {
                row.grantLine = DirectEditRules.grantLine(g, owner: "", person: DirectEditRules.firstName(email: p.email), forOwner: true)
                row.grantIsProblem = row.grantLine != nil && !DirectEditRules.isWaiting(g)
                row.grantAction = ShareConnectRules.editorLine(g.state, name: DirectEditRules.firstName(email: p.email))?.action
            }
            if let d = deliveries[p.email.lowercased()] { row.delivery = ShareConnectRules.deliveryLine(d, mailBlocked: mailBlocked, mailOn: mailOn) }
            row.scope = ShareScopeRules.effective(scopes[p.email.lowercased()], role: p.role)
            out.append(row)
        }
        for p in draft where !has(p.email) {
            var row = SharePersonRow(email: p.email, role: p.role, isPending: true)
            row.scope = ShareScopeRules.effective(scopes[p.email.lowercased()], role: p.role)
            out.append(row)
        }
        return out
    }

    /// The plain line under a limited person: "Shared: Asha's talk · only their part" (nil: the whole session).
    static func scopeLine(_ row: SharePersonRow, names: [String: String]) -> String? { ShareScopeRules.line(row.scope, names: names) }

    /// "Host", "Has access", "Will get access when you share".
    static func subline(_ row: SharePersonRow) -> String {
        if row.isHost { return "Host" }
        return row.isPending ? "Gets access when you share" : "Has access"
    }

    /// Two letters for the avatar: "meera.iyer@x.com" is MI, "ravi@x.com" is RA.
    static func initials(_ email: String) -> String {
        let local = email.split(separator: "@").first.map(String.init) ?? email
        let parts = local.split(whereSeparator: { ".-_+ ".contains($0) }).filter { !$0.isEmpty }
        let letters: [Character]
        if parts.count >= 2 { letters = [parts[0].first!, parts[1].first!] } else { letters = Array(local.prefix(2)) }
        let s = String(letters).uppercased()
        return s.isEmpty ? "?" : s
    }

    // MARK: the buttons

    /// Why Share is off (nil: it can run). `typed` is what is in the Add field.
    static func shareReason(readiness: ShareReadiness, pending: Int, typed: String, anotherJob: Bool, ownJobRunning: Bool,
                            scopeProblem: String? = nil) -> String? {
        if ownJobRunning { return "Uploading now. It finishes first." }
        if let scopeProblem { return scopeProblem }
        // A missing sign-in or WorkDrive is not a reason: the button asks for it and the share goes on (ShareConnectRules).
        switch readiness {
        case .notSetUp: return CloudRules.notSetUpReason
        case .checking: return "Checking your account. One moment."
        case .signedOut, .needsWorkDrive, .connecting, .ready: break
        }
        if pending == 0 {
            let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            if canAdd(t) { return anotherJob ? CloudRules.busyReason : nil }
            if !t.isEmpty { return "\u{201C}\(t)\u{201D} is not an email address." }
            return "Add at least one email address."
        }
        if anotherJob { return CloudRules.busyReason }
        return nil
    }

    /// "Share", "Share with 1 person", "Share with 3 people".
    static func shareTitle(pending: Int) -> String { pending <= 0 ? "Share" : "Share with \(ShareAgoRules.people(pending))" }

    /// What the primary button reads for a phase.
    static func primaryTitle(phase: ShareModalPhase, pending: Int) -> String {
        switch phase {
        case .uploading: return "Uploading\u{2026}"
        case .shared where pending == 0: return "Done"
        default: return shareTitle(pending: pending)
        }
    }

    /// The phase from what the controller knows.
    static func phase(uploading: (fraction: Double, done: Int64, total: Int64, paused: Bool)?, published: Bool, people: Int, problem: String?) -> ShareModalPhase {
        if let u = uploading { return .uploading(fraction: u.fraction, doneBytes: u.done, totalBytes: u.total, paused: u.paused) }
        if let problem, !published { return .failed(problem) }
        if published, people > 0 { return .shared(people: people) }
        return .form
    }

    // MARK: Save to cloud

    static func cloudUploadLine(fraction: Double) -> String { "Saving to your cloud \(Int(min(max(fraction, 0), 1) * 100))%" }
    /// A session that ended with nothing recorded: no YouTube, no cloud copy, no share.
    static let noRecordingLine = "This session has no recording."
    static let cloudDoneLine = "In your cloud. Only you can open it."
}

// MARK: - The chooser cards

enum ShareOptionKind: String, Equatable, CaseIterable, Identifiable {
    case youtube, cloud, share
    var id: String { rawValue }
}

enum ShareOptionState: Equatable {
    case available
    /// Running now; the fraction draws a bar (nil: a spinner).
    case busy(String, fraction: Double?)
    case done(String)
    case unavailable(String)
}

struct ShareOption: Identifiable, Equatable {
    var kind: ShareOptionKind
    var title: String
    var blurb: String
    var symbol: String
    var state: ShareOptionState
    var id: String { kind.rawValue }
}

enum ShareOptionRules {
    enum YouTube: Equatable { case noVideo, available, uploading, uploaded }

    /// The three choices, in order. A missing sign-in or WorkDrive does not switch Save to cloud or Share off: pressing them asks
    /// for it in the small modal. Only a real reason (no recording, another upload running) does.
    static func choices(youtube: YouTube, cloud: CloudStatus, busy: Bool, sharedWith: Int) -> [ShareOption] {
        let yt: ShareOption = {
            let base = ShareOption(kind: .youtube, title: "Upload to YouTube\u{2026}",
                                   blurb: "Pick a title and who can watch, then it goes to your channel.",
                                   symbol: "play.rectangle.fill", state: .available)
            var c = base
            switch youtube {
            case .noVideo: c.state = .unavailable(ShareModalRules.noRecordingLine)
            case .available: break
            case .uploading: c.state = .busy("Uploading\u{2026}", fraction: nil)
            case .uploaded: c.state = .done("On YouTube")
            }
            return c
        }()

        var cl = ShareOption(kind: .cloud, title: "Save to cloud",
                             blurb: "Keep a copy in your own WorkDrive. Only you can open it.",
                             symbol: "icloud.and.arrow.up", state: .available)
        if let f = cloud.uploading {
            cl.state = .busy(ShareModalRules.cloudUploadLine(fraction: f), fraction: f)
        } else if cloud.inCloud && cloud.changedSinceUpload {
            cl.title = "Update the cloud copy"; cl.symbol = "arrow.triangle.2.circlepath.icloud"
            cl.blurb = "You changed this session since the last upload."
            if busy { cl.state = .unavailable(CloudRules.busyReason) }
        } else if cloud.inCloud {
            cl.symbol = "icloud"; cl.state = .done(ShareModalRules.cloudDoneLine)
        } else if busy {
            cl.state = .unavailable(CloudRules.busyReason)
        }

        var sh = ShareOption(kind: .share, title: "Share\u{2026}",
                             blurb: "Invite people by email. They can view or edit the session.",
                             symbol: "person.2.fill", state: .available)
        // Someone else's session (W150): no copy of it goes to this person's own cloud; Share only if they can edit; never "Save to cloud".
        if cloud.sharedWithMe && !cloud.isOwner { return CloudRules.shareRoute(cloud) == .onward ? [yt, sh] : [yt] }
        if sharedWith > 0 { sh.title = "Share with more people\u{2026}"; sh.state = .done("Shared with \(ShareAgoRules.people(sharedWith))") }
        if youtube == .noVideo {
            cl.state = .unavailable(ShareModalRules.noRecordingLine); sh.state = .unavailable(ShareModalRules.noRecordingLine)
        }
        return [yt, cl, sh]
    }
}

// MARK: - Confirmations

/// The words and buttons of a confirmation, so every one of them reads the same.
struct ShareConfirm: Equatable {
    struct Choice: Equatable, Identifiable {
        var id: String
        var label: String
        var destructive = false
    }
    var title: String
    var message: String
    var symbol: String
    var choices: [Choice]
    var cancel = "Cancel"
}

enum ShareConfirmRules {
    static func stopSharing(title: String) -> ShareConfirm {
        ShareConfirm(title: "Stop sharing \u{201C}\(title)\u{201D}?",
                     message: "People lose access. Copies they already downloaded stay with them. Your session on this Mac is never deleted.",
                     symbol: "person.2.slash",
                     choices: [.init(id: "keep", label: "Stop sharing, keep it in my cloud"),
                               .init(id: "delete", label: "Stop sharing and delete the cloud copy", destructive: true)])
    }

    static func deleteEverywhere(title: String, onThisMac: Bool, sharedWith: Int) -> ShareConfirm {
        ShareConfirm(title: CloudRules.deleteEverywhereTitle(title),
                     message: CloudRules.deleteEverywhereMessage(onThisMac: onThisMac, sharedWith: sharedWith),
                     symbol: "trash", choices: [.init(id: "delete", label: "Delete from cloud", destructive: true)])
    }

    /// `editedOnly`: the cloud copy lacks the original (a recording edited in rooms), so there is nothing to choose.
    static func removeFromMac(title: String, editedOnly: Bool = false) -> ShareConfirm {
        if editedOnly {
            return ShareConfirm(title: CloudRules.removeFromMacTitle(title),
                                message: "The cloud copy holds only the edited video, so the original is on this Mac only. "
                                    + "It stays here.",
                                symbol: "laptopcomputer.slash", choices: [], cancel: "OK")
        }
        return ShareConfirm(title: CloudRules.removeFromMacTitle(title), message: CloudRules.removeFromMacMessage,
                     symbol: "laptopcomputer.slash", choices: [.init(id: "remove", label: "Remove from this Mac", destructive: true)])
    }
}

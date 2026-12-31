//
//  DirectEditRules.swift
//  Greenroom
//
//  The pure half of editing in the owner's WorkDrive folder directly (docs/specs/workdrive-sharing.md W160 to W172): who may save
//  a version or send a render straight into the folder and who waits, which media files an edit still has to upload (named by
//  what they hold, so the same music is there once), what a render file is called, what a failure does to what was being sent,
//  and the plain line under a person whose edit access is not active yet. Foundation only (Tests/DirectEditRulesTests.swift).
//  `DirectEditor` does the sending.
//
import Foundation

enum DirectEditRules {
    // MARK: who may

    enum SaveRoute: Equatable {
        /// The Mac writes the files into the owner's WorkDrive folder with the person's own token, then registers the version.
        case direct
        /// Can edit, but the access is not active yet (WorkDrive not connected, no copy yet, still being given): the version is kept
        /// on this Mac with the stage it reached and goes when the access is active.
        case queued
        /// Can view only.
        case viewOnly
    }

    /// W161: the owner always writes direct; a person with Can edit writes direct once their grant is active (a service that
    /// does not say reads as active, so the first write finds out); a Can edit person whose grant is not active queues.
    static func saveRoute(isOwner: Bool, canEdit: Bool, grant: EditGrant?) -> SaveRoute {
        if isOwner { return .direct }
        guard canEdit else { return .viewOnly }
        guard let grant else { return .direct }
        return grant.state == .active ? .direct : .queued
    }

    /// W169: "Send the render to the session" is offered to the owner and to an editor whose grant is active, and only when the
    /// session has a ready cloud copy.
    static func canSendRender(isOwner: Bool, canEdit: Bool, grant: EditGrant?, copyReady: Bool) -> Bool {
        guard copyReady else { return false }
        if isOwner { return true }
        return canEdit && grant?.state == .active
    }

    // MARK: media

    /// A file an edit uses that is not inside the session folder: where it is, how big, and what it holds.
    struct MediaCandidate: Equatable {
        var original: String
        var size: Int64
        /// `ShareHash.digest`.
        var digest: String
    }

    /// What to do about one of them.
    struct MediaStep: Equatable {
        var original: String
        /// Its path in the package (`shared-media/ab12cd34-music.mp3`).
        var shared: String
        var size: Int64
        /// Already in the package with the same name and size: nothing to upload.
        var existing: DirectFileRef?
        var needsUpload: Bool { existing == nil }
    }

    /// W168: each referenced file gets its content name; one already in the package (same name, same size) is skipped; two
    /// paths holding the same bytes are one file.
    static func mediaPlan(_ candidates: [MediaCandidate], existing: [DirectFileRef]) -> [MediaStep] {
        var seen = Set<String>()
        var steps: [MediaStep] = []
        for c in candidates {
            let shared = SharePathRules.contentName(original: c.original, digest: c.digest)
            guard seen.insert(shared).inserted else { continue }
            let there = existing.first { $0.path == shared && $0.size == c.size }
            steps.append(MediaStep(original: c.original, shared: shared, size: c.size, existing: there))
        }
        return steps
    }

    /// The bytes still to send for a plan.
    static func uploadBytes(_ steps: [MediaStep]) -> Int64 { steps.filter(\.needsUpload).reduce(0) { $0 + $1.size } }

    // MARK: renders

    /// The file name of a render in `renders/`: the name the person gave it and when it was sent, so two renders of the same
    /// name never meet (`Intro-edit-20261219T1030Z.mp4`).
    static func renderFileName(localName: String, at date: Date) -> String {
        let ext = (localName as NSString).pathExtension.lowercased()
        let stem = CarrierRules.safeName((localName as NSString).deletingPathExtension)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmm'Z'"
        return "\(stem)-\(f.string(from: date))" + (ext.isEmpty ? "" : ".\(ext)")
    }

    static let sendSwitchTitle = "Send the render to the session"

    static func sendSwitchLine(sessionTitle: String) -> String {
        let name = sessionTitle.trimmingCharacters(in: .whitespaces)
        return name.isEmpty
            ? "Also puts the finished video in the session\u{2019}s cloud folder, so the people with it can play it and publish it."
            : "Also puts the finished video in the cloud folder of \u{201C}\(name)\u{201D}, so the people with it can play it and publish it."
    }

    // MARK: what a failure does to what was being sent

    enum AfterFailure: Equatable {
        /// It waits (with the stage it reached) and goes again when the reason is gone.
        case keep(note: String)
        /// It cannot go: the person is told, and it is dropped.
        case drop
    }

    static let queuedLine = "Your versions will be sent when you connect WorkDrive."

    static func afterFailure(_ p: ShareProblem) -> AfterFailure {
        switch p {
        case .notConnected, .reconnect, .notSetUp: return .keep(note: queuedLine)
        case .noNetwork, .rateLimited, .serverTrouble: return .keep(note: "Your versions will be sent when you are back online.")
        case .signedOut: return .keep(note: "Your versions will be sent when you sign in to Greenroom.")
        case .editAccessChanged, .ownerNotConnected, .notVerified: return .keep(note: p.message)
        default: return .drop
        }
    }

    // MARK: the line under a person

    /// W172, the plain line for an edit access that is not active (nil when it is active, or nothing is known).
    /// - owner: the owner's name; person: who the line is about (a first name or an email); `forOwner`: the line is read by the
    ///   owner (about someone else), not by the person themselves.
    static func grantLine(_ grant: EditGrant, owner: String, person: String, forOwner: Bool) -> String? {
        switch grant.state {
        case .active, .unknown: return nil
        default: break
        }
        // The owner's two lines say what the web says (CM15), whatever words the service sent.
        if forOwner, let line = ShareConnectRules.editorLine(grant.state, name: person) { return line.text }
        if !grant.message.isEmpty { return grant.message }
        let host = owner.isEmpty ? "The owner" : owner
        let name = person.isEmpty ? "This person" : person
        switch grant.state {
        case .needsConnect:
            return forOwner ? "\(name) needs to connect WorkDrive to edit. Until then they can view it."
                            : "Connect WorkDrive to edit this session. Until then you can view it."
        case .needsCopy:
            return forOwner ? "\(name) can edit once this session is saved to the cloud."
                            : "You can edit once \(owner.isEmpty ? "the owner" : owner) saves this session to the cloud."
        case .applying: return forOwner ? "Getting edit access in WorkDrive for \(name)\u{2026}" : "Getting edit access in WorkDrive\u{2026}"
        case .refused:
            if grant.code == "R214" { return ShareProblem.unknownZohoEmail(forOwner ? person : "").message }
            if forOwner { return "\(name) can only view: Zoho refused to share with them (outside the organisation)." }
            return ShareProblem.sharingRefused(owner: owner).message
        case .ownerOffline:
            return forOwner ? "Reconnect WorkDrive in Greenroom so \(name) can edit."
                            : "\(host) needs to reconnect WorkDrive in Greenroom before you can edit."
        case .removing: return forOwner ? "\(name) still has WorkDrive access until you reconnect WorkDrive." : nil
        case .active, .unknown: return nil
        }
    }

    /// "Meera" from "meera.iyer@x.com": the first part of the address, for the owner's view of a person.
    static func firstName(email: String) -> String {
        let local = email.split(separator: "@").first.map(String.init) ?? email
        let part = local.split(whereSeparator: { ".-_+ ".contains($0) }).first.map(String.init) ?? local
        return part.prefix(1).uppercased() + part.dropFirst()
    }

    /// Whether a line is a problem (shown as a warning) or just a wait (shown quietly).
    static func isWaiting(_ grant: EditGrant) -> Bool { grant.state == .applying || grant.state == .needsCopy }

    // MARK: the Renders list

    struct RenderRow: Identifiable, Equatable {
        var id: String
        var name: String
        /// "Ravi \u{B7} 4:12 pm \u{B7} 1.2 GB \u{B7} 4 min 12 s", or "Sending\u{2026}".
        var line: String
        var isSending: Bool
        /// This render is what plays on the web and goes to YouTube.
        var isUsed: Bool
    }

    static let useRenderTitle = "Use for preview and YouTube"
    static let usedRenderTitle = "Used for preview and YouTube"

    static func playSource(renderID: String) -> String { "render:" + renderID }
    /// The automatic choice (latest ready render, then the export, then the recording).
    static let automaticSource = ""

    /// The renders people sent, newest first. A failed or canceled one is not listed.
    static func renderRows(_ list: RenderList, you: String, now: Date, calendar: Calendar = .current) -> [RenderRow] {
        list.renders.filter { $0.state == .ready || $0.state == .uploading }.map { r in
            let who = r.by.isEmpty ? "Someone" : (!you.isEmpty && r.by == you ? "You" : r.by)
            var parts = [who]
            if r.state == .uploading { parts.append("Sending\u{2026}") } else {
                if let at = r.at {
                    let f = DateFormatter()
                    f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
                    f.dateFormat = calendar.isDate(at, inSameDayAs: now) ? "h:mm a" : "d MMM, h:mm a"
                    parts.append(f.string(from: at).replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm"))
                }
                if r.size > 0 { parts.append(ShareSizeRules.bytesLine(r.size)) }
                if let l = r.lengthSeconds, l > 0 { parts.append(lengthWords(l)) }
            }
            return RenderRow(id: r.id, name: r.name, line: parts.joined(separator: " \u{B7} "), isSending: r.state == .uploading,
                             isUsed: list.play == playSource(renderID: r.id))
        }
    }

    /// "4 min 12 s", "1 h 3 min", "40 s".
    private static func lengthWords(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return "\(h) h \(m) min" }
        if m > 0 { return s == 0 ? "\(m) min" : "\(m) min \(s) s" }
        return "\(s) s"
    }
}

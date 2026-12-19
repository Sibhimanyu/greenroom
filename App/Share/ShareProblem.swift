//
//  ShareProblem.swift
//  Greenroom
//
//  Everything that can go wrong while sharing, in plain words (docs/specs/workdrive-sharing.md W30 to W33), and the
//  one mapping from an HTTP status, a Zoho error id or a URL error to it. Foundation only (Tests/ShareProblemTests.swift).
//
import Foundation

enum ShareProblem: Error, Equatable {
    /// The Zoho admin has not allowed Greenroom.
    case adminBlock
    /// Not signed in to Greenroom, or the device link was removed.
    case signedOut
    /// The server has no Zoho client yet (the owner has not set ZOHO_CLIENT_ID and ZOHO_CLIENT_SECRET).
    case notSetUp
    /// This Greenroom account has not connected WorkDrive.
    case notConnected
    /// Zoho refused the stored connection: connect WorkDrive again.
    case reconnect
    /// The person who shared it has to connect WorkDrive again before others can open it. The text names them.
    case ownerNotConnected(String)
    case noNetwork
    /// `organization` true: the team's storage; false: the person's My Folders.
    case storageFull(organization: Bool)
    case tooBig
    /// The folder or file is gone, or the person's access to it was taken away.
    case accessRemoved
    case nameExists
    case licenseSuspended
    case rateLimited
    case virus
    /// Zoho had trouble (500s).
    case serverTrouble(Int)
    /// Zoho refused to share the owner's folder with this person (R905, R910 and the rest of `ShareProblemRules.sharingRefusalIDs`):
    /// the owner's Zoho organisation does not allow sharing outside it. Names the owner when known ("" when not).
    case sharingRefused(owner: String)
    /// R214: Zoho does not know the email the person was added with. Names it when known ("" when not).
    case unknownZohoEmail(String)
    /// A direct write to the owner's WorkDrive folder was refused (401, 403, R004): the person's edit access changed. The service
    /// is asked to check it again; what was being sent waits.
    case editAccessChanged
    /// The service looked in WorkDrive and the file is not there in full (verify_failed, size_mismatch): it waits and goes again.
    case notVerified
    /// A send sat too long and the service stopped it (stale).
    case sendStale
    /// 403 `section_only` (sections.md SC16): the session was shared in part, so it cannot be downloaded; it is watched on the web. No retry.
    case sectionOnly
    case other(String)

    var message: String {
        switch self {
        case .adminBlock:
            return "Your Zoho admin hasn't allowed Greenroom yet. Ask them to allow it, then try again."
        case .signedOut: return "You are signed out of Greenroom. Sign in again to continue."
        case .notSetUp: return "WorkDrive isn't set up on the server yet."
        case .notConnected: return "Connect WorkDrive first. It is in Settings, under Account."
        case .reconnect: return "WorkDrive needs to be connected again. It is in Settings, under Account."
        case .ownerNotConnected(let text): return text.isEmpty ? "The person who shared this needs to reconnect WorkDrive in Greenroom." : text
        case .noNetwork: return "No internet connection. Sharing will carry on when you are back online."
        case .storageFull(let organization):
            return organization ? "Your Zoho WorkDrive team is out of storage." : "Your My Folders in WorkDrive is full."
        case .tooBig: return "This file is too big for your WorkDrive edition."
        case .accessRemoved: return "This share is gone, or you no longer have access to it."
        case .nameExists: return "A file with this name is already in WorkDrive."
        case .licenseSuspended: return "Your WorkDrive plan is suspended. Ask your Zoho admin."
        case .rateLimited: return "Zoho asked Greenroom to slow down. It will try again shortly."
        case .virus: return "Zoho found a virus in a file and stopped."
        case .serverTrouble: return "Zoho is having trouble right now. Greenroom will try again."
        case .sharingRefused(let owner):
            let who = owner.isEmpty ? "The owner" : owner
            let ask = owner.isEmpty ? "the owner" : owner
            return "\(who)\u{2019}s Zoho organisation doesn\u{2019}t allow sharing outside it, so you can view this session but not edit it. "
                + "Ask \(ask) to allow outside sharing, or connect a WorkDrive in the same organisation."
        case .unknownZohoEmail(let email):
            return "Zoho doesn\u{2019}t know the email \(email.isEmpty ? "you were added with" : email). Connect WorkDrive with the account you use in Zoho."
        case .editAccessChanged: return "Your edit access in WorkDrive changed. Greenroom is checking it again."
        case .notVerified: return "Greenroom could not confirm the whole file reached WorkDrive. It will try again."
        case .sendStale: return "This send took too long and was stopped. Send it again."
        case .sectionOnly: return ShareScopeRules.sectionOnlyLine
        case .other(let text): return text.isEmpty ? "Something went wrong with Zoho." : text
        }
    }

    /// Worth trying the same file again after a wait.
    var isRetryable: Bool {
        switch self {
        case .noNetwork, .rateLimited, .serverTrouble: return true
        default: return false
        }
    }

    /// The whole job stops until the person acts (every other file would fail the same way).
    var stopsEverything: Bool {
        switch self {
        case .adminBlock, .signedOut, .notSetUp, .notConnected, .reconnect, .ownerNotConnected, .storageFull, .licenseSuspended,
             .accessRemoved, .sharingRefused, .unknownZohoEmail, .editAccessChanged, .sectionOnly: return true
        default: return false
        }
    }

    /// The person has to sign in to Greenroom or connect WorkDrive (shown in Settings, under Account).
    var needsSignIn: Bool { self == .signedOut || self == .adminBlock || self == .notConnected || self == .reconnect }
}

enum ShareProblemRules {
    /// - Parameters:
    ///   - status: the HTTP status.
    ///   - zohoID: `errors[0].id` from the body (F7003, R008...), when there is one.
    ///   - text: a title or description from the body, searched for the admin-block words.
    static func map(status: Int, zohoID: String?, text: String? = nil) -> ShareProblem {
        if ZohoAuthRules.looksLikeAdminBlock(text) { return .adminBlock }
        switch zohoID {
        case "F7003"?, "A001"?: return .reconnect
        case "F7004"?: return .reconnect          // wrong scope: connecting again asks for the right ones
        case "R004"?, "R009"?: return .accessRemoved
        case "R008"?: return .accessRemoved
        case "R214"?: return .unknownZohoEmail("")
        case let id? where sharingRefusalIDs.contains(id): return .sharingRefused(owner: "")
        case "V001"?: return .virus
        default: break
        }
        switch status {
        case 200...299: return .other("")
        case 401: return .reconnect
        case 402: return .licenseSuspended
        case 403, 404: return .accessRemoved
        case 409: return .nameExists
        case 413: return .tooBig
        case 422: return .virus
        case 429: return .rateLimited
        case 507: return .storageFull(organization: true)
        case 509: return .storageFull(organization: false)
        case 500...599: return .serverTrouble(status)
        default: return .other("Zoho answered with an error (\(status)).")
        }
    }

    static func map(urlError code: URLError.Code) -> ShareProblem {
        switch code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
            return .noNetwork
        default: return .other("The connection to Zoho failed.")
        }
    }

    static func map(error: Error) -> ShareProblem {
        if let p = error as? ShareProblem { return p }
        if let u = error as? URLError { return map(urlError: u.code) }
        return .other((error as NSError).localizedDescription)
    }

    /// Reads `{"errors":[{"id":"F7003","title":"..."}]}`.
    static func zohoError(in data: Data) -> (id: String?, text: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (nil, nil) }
        if let first = (json["errors"] as? [[String: Any]])?.first {
            return (first["id"] as? String, first["title"] as? String ?? first["detail"] as? String)
        }
        return (nil, json["message"] as? String ?? json["error_description"] as? String)
    }

    /// Wait before try number `attempt` (1 for the first retry): 2, 4, 8... seconds, at most a minute.
    static func backoff(attempt: Int) -> TimeInterval { min(pow(2, Double(max(attempt, 1))), 60) }

    static let maxAttempts = 5

    /// Zoho's answers to "share this folder with that person" that mean the owner's organisation does not allow it (W172).
    static let sharingRefusalIDs: Set<String> = ["R905", "R910", "R911", "R914", "R952", "R953", "R955", "R956", "R260", "R971", "R973", "R974"]

    /// A write into the owner's folder the person's own token was not allowed to make: 401, 403 or R004. It is not "the share is gone":
    /// the service re-checks the person's grant (`package/direct?recheck=1`) and what was being sent waits (W167).
    static func isDirectRefusal(_ p: ShareProblem) -> Bool { p == .accessRemoved || p == .reconnect }
}

//
//  YouTubeErrorRules.swift
//  Greenroom
//
//  Google's upload and sign-in errors in plain words, each with the buttons
//  that get the person going again. The upload sheet, the session page's
//  share card and the failure toast all show what this returns, so they
//  never disagree. Google's own long prose stays in the status log.
//
//  Pure: Foundation only.
//
import Foundation

enum YouTubeLegacyVideoRules {
    static let message = "This video was uploaded from a channel that isn’t connected. Open it in YouTube Studio."
    static func needsStudio(channelID: String?, status: Int) -> Bool {
        (channelID?.isEmpty ?? true) && (status == 403 || status == 404)
    }
    static func studioURL(videoID: String) -> URL? {
        guard !videoID.isEmpty, videoID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return URL(string: "https://studio.youtube.com/video/\(videoID)/edit")
    }
}

/// A button under a YouTube problem.
enum YouTubeAction: String, Equatable, CaseIterable {
    case signIn, connect, reconnect, addChannel, openStudio, tryAgain, createChannel, openCloudConsole, chooseChannel

    var title: String {
        switch self {
        case .signIn: return "Sign in to Greenroom"
        case .connect: return "Connect YouTube"
        case .reconnect: return "Reconnect YouTube"
        case .addChannel: return "Add a channel"
        case .openStudio: return "Upload in YouTube Studio"
        case .tryAgain: return "Try again"
        case .createChannel: return "Create a channel"
        case .openCloudConsole: return "Open Google Cloud"
        case .chooseChannel: return "Choose another channel"
        }
    }
}

struct YouTubeProblem: Equatable {
    enum Kind: Equatable {
        /// The Cloud project's daily videos.insert bucket is empty.
        case quotaUsedUp
        /// YouTube's own per-account limit on uploads.
        case accountUploadLimit
        /// The channel asked for is not one of the connected ones.
        case channelMissing
        /// The account's YouTube connection ended or needs connecting again.
        case signInEnded
        /// Nobody is signed in to Greenroom.
        case notSignedIn
        /// Signed in to Greenroom, but no channel is connected.
        case notConnected
        /// A token from before the scope widened.
        case needsPermission
        /// The Google account has no YouTube channel.
        case noChannel
        /// Your own Google app without YouTube Data API v3 turned on.
        case apiNotEnabled
        /// The connection kept dropping, or Google's servers had trouble.
        case connection
        /// YouTube refused this channel: the signed-in person does not own or manage it.
        case channelCantTake
        case unreadable
        case other
    }

    var kind: Kind
    var title: String
    var detail: String
    var actions: [YouTubeAction]
}

enum YouTubeErrorRules {

    /// Said under every problem.
    static let savedNote = "The recording is still on this Mac."

    /// `error.errors[0].reason` and `error.message` from a Google API error
    /// body, or the OAuth `error` / `error_description` pair.
    static func parse(_ data: Data) -> (reason: String?, message: String?) {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (nil, nil)
        }
        if let error = json["error"] as? [String: Any] {
            let reason = (error["errors"] as? [[String: Any]])?.first?["reason"] as? String
                ?? error["status"] as? String
            return (reason, error["message"] as? String)
        }
        return (json["error"] as? String, json["error_description"] as? String)
    }

    /// Reasons that mean "this channel can't take it": forbidden, a channel the sign-in has no rights on, or none.
    static let channelRefusedReasons: Set<String> = [
        "forbidden", "insufficientPermissions", "ACCESS_TOKEN_SCOPE_INSUFFICIENT", "youtubeSignupRequired",
        "channelClosed", "channelSuspended", "channelNotFound",
    ]

    /// An HTTP error from the YouTube Data API. `channelName`, when the upload went to a known channel, makes a
    /// refusal of that channel say which channel it was.
    static func problem(status: Int, reason: String?, message: String, sharedApp: Bool,
                        channelName: String? = nil) -> YouTubeProblem {
        if let channelName, let reason, channelRefusedReasons.contains(reason) {
            return channelCantTake(channelName)
        }
        switch reason ?? "" {
        case "quotaExceeded", "dailyLimitExceeded":
            return problem(.quotaUsedUp, sharedApp: sharedApp)
        case "uploadLimitExceeded":
            return problem(.accountUploadLimit, sharedApp: sharedApp)
        case "insufficientPermissions", "ACCESS_TOKEN_SCOPE_INSUFFICIENT":
            return problem(.needsPermission, sharedApp: sharedApp)
        case "youtubeSignupRequired":
            return problem(.noChannel, sharedApp: sharedApp)
        case "accessNotConfigured", "SERVICE_DISABLED":
            return problem(.apiNotEnabled, sharedApp: sharedApp)
        default:
            break
        }
        if status == 401 { return problem(.signInEnded, sharedApp: sharedApp) }
        if status >= 500 || reason == "backendError" { return problem(.connection, sharedApp: sharedApp) }
        var p = problem(.other, sharedApp: sharedApp)
        let words = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { p.detail = words }
        return p
    }

    /// The channel asked for is not connected (account-safety.md AM1). `name`: empty when it is not known.
    static func channelMissing(_ name: String) -> YouTubeProblem {
        let channel = name.isEmpty ? "The channel this was for" : name
        return YouTubeProblem(kind: .channelMissing, title: "That YouTube channel isn\u{2019}t connected",
                              detail: "\(channel) isn\u{2019}t connected. Connect it, or choose another channel.",
                              actions: [.connect, .chooseChannel, .openStudio])
    }

    /// YouTube would not take the upload to this channel. Names it, and says what to check.
    static func channelCantTake(_ channelName: String) -> YouTubeProblem {
        let name = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let which = name.isEmpty ? "this channel" : "\u{201C}\(name)\u{201D}"
        return YouTubeProblem(
            kind: .channelCantTake,
            title: "YouTube won\u{2019}t take uploads to \(which)",
            detail: "Check that you own or manage \(name.isEmpty ? "it" : which) (a channel you were only added to in YouTube Studio can\u{2019}t take uploads from apps), or pick another channel.",
            actions: [.addChannel, .openStudio])
    }

    static func problem(_ kind: YouTubeProblem.Kind, sharedApp: Bool) -> YouTubeProblem {
        switch kind {
        case .quotaUsedUp:
            return YouTubeProblem(
                kind: kind,
                title: "YouTube\u{2019}s daily upload limit for \(sharedApp ? "Greenroom" : "your Google app") is used up",
                detail: "Try again tomorrow, or use Upload in YouTube Studio.",
                actions: [.openStudio])
        case .accountUploadLimit:
            return YouTubeProblem(
                kind: kind, title: "This YouTube account has reached its upload limit for now",
                detail: "YouTube limits how many videos one account can upload in a day. Try again later, or upload in YouTube Studio.",
                actions: [.openStudio])
        case .signInEnded:
            return YouTubeProblem(
                kind: kind, title: "The YouTube connection has ended",
                detail: "It was removed or needs a new permission. Reconnect YouTube, then upload.",
                actions: [.reconnect, .openStudio])
        case .notSignedIn:
            return YouTubeProblem(
                kind: kind, title: "Sign in to Greenroom to connect YouTube",
                detail: "Connect YouTube to your Greenroom account, or upload in YouTube Studio.",
                actions: [.signIn, .openStudio])
        case .notConnected:
            return YouTubeProblem(
                kind: kind, title: "YouTube isn\u{2019}t connected",
                detail: "Connect YouTube to upload from Greenroom, or upload in YouTube Studio.",
                actions: [.connect, .openStudio])
        case .needsPermission:
            return YouTubeProblem(
                kind: kind, title: "Google needs a new permission",
                detail: "Reconnect YouTube and allow Greenroom to manage your YouTube videos.",
                actions: [.reconnect])
        case .noChannel:
            return YouTubeProblem(
                kind: kind, title: "This Google account has no YouTube channel yet",
                detail: "Create a channel on YouTube, or connect the account that has one.",
                actions: [.createChannel, .reconnect])
        case .apiNotEnabled:
            return YouTubeProblem(
                kind: kind, title: "YouTube is turned off for your Google app",
                detail: "Turn on YouTube Data API v3 for your Google app in Google Cloud, then try again.",
                actions: [.openCloudConsole, .tryAgain])
        case .connection:
            return YouTubeProblem(
                kind: kind, title: "The upload couldn\u{2019}t reach YouTube",
                detail: "The connection kept dropping. Check the internet connection and try again.",
                actions: [.tryAgain, .openStudio])
        case .channelCantTake:
            return channelCantTake("")
        case .channelMissing:
            return channelMissing("")
        case .unreadable:
            return YouTubeProblem(
                kind: kind, title: "The recording couldn\u{2019}t be read",
                detail: "It may have been moved or deleted. Check Sessions.",
                actions: [.openStudio])
        case .other:
            return YouTubeProblem(
                kind: kind, title: "YouTube didn\u{2019}t take the upload",
                detail: "Try again, or upload in YouTube Studio.",
                actions: [.tryAgain, .openStudio])
        }
    }
}

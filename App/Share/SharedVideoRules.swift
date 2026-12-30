//
//  SharedVideoRules.swift
//  Greenroom
//
//  The shared video follows the saved edit (docs/specs/workdrive-sharing.md SV1 to SV12), as pure decisions: what is still owed after a
//  save, how long to wait for another save, whether this account may send, when a render has to wait, and which files are leftovers.
//  `SharedVideoUpdater` does the work. Foundation only (Tests/SharedVideoRulesTests.swift).
//
import Foundation

enum SharedVideoRules {
    /// SV1: another save of the same take within this starts the wait again, so a burst of saves makes one video.
    static let wait: TimeInterval = 20
    /// SV12: on unless turned off.
    static let settingKey = "updateSharedVideoOnSave"
    static func isOn(stored: Bool?) -> Bool { stored ?? true }

    // MARK: what is still owed (SV1, SV6)

    /// A take whose newest saved version has not been sent. One per take; kept on disk, so it survives a restart.
    struct Owed: Codable, Equatable {
        /// The session folder and the take's video file, both as paths on this Mac.
        var folder: String
        var take: String
        var versionID: String
        /// Not before this (the wait after the last save).
        var readyAt: Date
        /// The last try failed for something trying again will not change (a file of the edit is gone): only Try again or a new
        /// save starts it, never a launch.
        var stopped: Bool?
        /// The account that saved the edit (AM2). Nil: from before stamps.
        var ownerID: String?
        var ownerEmail: String?
    }

    struct Queue: Codable, Equatable {
        var items: [Owed] = []
        /// SV13: takes whose recording was sent with its chat drawn in, and what had been taken out of it then. Optional: a queue
        /// saved by an older build has none.
        var recorded: [String: String]?

        func owed(_ take: String) -> Owed? { items.first { $0.take == take } }

        /// A save: it replaces what was owed for the take and the wait starts again.
        mutating func saved(folder: String, take: String, versionID: String, now: Date, wait: TimeInterval = SharedVideoRules.wait,
                            owner: AccountRules.Owner? = nil) {
            drop(take)
            items.append(Owed(folder: folder, take: take, versionID: versionID, readyAt: now.addingTimeInterval(wait),
                              ownerID: owner?.id, ownerEmail: owner?.email))
        }

        mutating func drop(_ take: String) { items.removeAll { $0.take == take } }

        mutating func setStopped(_ take: String, _ stopped: Bool) {
            guard let i = items.firstIndex(where: { $0.take == take }) else { return }
            items[i].stopped = stopped ? true : nil
        }

        /// Seconds still to wait before the take's video may be made (0 when due, nil when nothing is owed).
        func waitLeft(_ take: String, now: Date) -> TimeInterval? { owed(take).map { max(0, $0.readyAt.timeIntervalSince(now)) } }
    }

    // MARK: a recording that shows chat or reactions (SV13)

    /// What `Owed.versionID` says when it is the recording itself, with no saved edit.
    static let recordingID = "recording"

    /// SV12 is about saved edits: chat that was in the picture is part of the recording, so its video is made whatever it says.
    static func settingApplies(versionID: String) -> Bool { versionID != recordingID }

    /// What was taken out of a take's chat and reactions, as one comparable line.
    static func stamp(_ removed: TimelineEdits) -> String {
        (removed.hiddenChatIDs.sorted().map { "c:" + $0 } + removed.hiddenReactionIDs.sorted().map { "r:" + $0 }
            + (removed.reactionsOn.map { [$0 ? "R:on" : "R:off"] } ?? [])
            + (removed.reactionsShown.map { ["S:" + ($0.everything ? "all" : $0.list.sorted().joined())] } ?? [])).joined(separator: "|")
    }

    /// The take's file is clean (R63.6), so one that shows chat or reactions needs a finished video for the web. `sent`: the stamp
    /// of the one sent before; the same stamp is not sent twice, and a take whose last message was taken out is sent once more.
    static func recordingNeedsVideo(overlaysShow: Bool, hasSavedEdit: Bool, stamp: String, sent: String?) -> Bool {
        guard !hasSavedEdit else { return false }
        return overlaysShow ? sent != stamp : (sent != nil && sent != stamp)
    }

    // MARK: whether it may be sent (SV2, SV11)

    enum Offer: Equatable {
        case yes
        /// Not in the cloud, view only, signed out: nothing is made.
        case no
        /// The library or WorkDrive has not answered yet: keep what is owed and ask again.
        case unknown
    }

    struct OfferFacts: Equatable {
        var signedIn: Bool
        /// The folder belongs to a library session (shared by this Mac, or received).
        var hasSession: Bool
        var connection: ShareConnectionKind
        var libraryLoaded: Bool
        var rowFound: Bool
        var isOwner = false
        var canEdit = false
        var grant: EditGrant?
        var copyReady = false
    }

    static func offer(_ f: OfferFacts) -> Offer {
        guard f.signedIn, f.hasSession else { return .no }
        if f.connection == .notConnected || f.connection == .notSetUp { return .no }
        guard f.connection == .connected, f.libraryLoaded else { return .unknown }
        guard f.rowFound else { return .no }
        return DirectEditRules.canSendRender(isOwner: f.isOwner, canEdit: f.canEdit, grant: f.grant, copyReady: f.copyReady) ? .yes : .no
    }

    // MARK: never while something runs (SV3, SV4)

    enum Busy: Equatable {
        case recording, meeting, session

        var line: String {
            switch self {
            case .recording: return "Waiting for the recording to finish"
            case .meeting: return "Waiting for the meeting to finish"
            case .session: return "Waiting for the session to end"
            }
        }
    }

    static func busy(recording: Bool, meeting: Bool, session: Bool) -> Busy? {
        recording ? .recording : meeting ? .meeting : session ? .session : nil
    }

    // MARK: what to do with what is owed

    enum Step: Equatable {
        case drop
        /// Keep it and ask again later.
        case later
        /// Show the row, held, with this line.
        case hold(String)
        case render
    }

    static func step(settingOn: Bool, offer: Offer, busy: Busy?) -> Step {
        guard settingOn else { return .drop }
        switch offer {
        case .no: return .drop
        case .unknown: return .later
        case .yes: return busy.map { .hold($0.line) } ?? .render
        }
    }

    // MARK: files (SV5)

    static let folderName = "SharedVideo"

    static func fileName(take: String, versionID: String, token: String) -> String {
        let stem = ((take as NSString).lastPathComponent as NSString).deletingPathExtension
        return "\(stem)-\(versionID)-\(token).mp4"
    }

    /// Files in the folder that no upload wants any more (a video's time map goes and stays with it).
    static func leftovers(names: [String], wanted: Set<String>) -> [String] {
        let keep = wanted.union(wanted.map { TimeMapRules.sidecarURL(forVideo: URL(fileURLWithPath: $0)).lastPathComponent })
        return names.filter { !keep.contains($0) }
    }

    // MARK: uploads (SV1, SV8)

    /// An automatic upload of the take still waiting (or stopped) is replaced by the newer video; one already going finishes first.
    static func replaced(_ job: RenderUploadJob, by newer: RenderUploadJob, running: Bool) -> Bool {
        !running && job.auto != nil && job.file != newer.file && job.folder == newer.folder && job.auto?.takeFile == newer.auto?.takeFile
    }
}

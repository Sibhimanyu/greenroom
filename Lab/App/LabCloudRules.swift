//
//  LabCloudRules.swift
//
//  Pure rules for uploading and sharing in Lab (docs/specs/lab-web.md LW3, LW6): what state a recording's copy is in,
//  what can be done with it, what stands between a press on Upload and the upload, and the words. Foundation only; the
//  views draw exactly what these answer.
//
import Foundation

/// The upload job that is running.
struct LabActiveUpload: Equatable {
    var folderPath: String
    /// Making the copies for the web (0 to 1); nil once files are going up.
    var preparing: Double?
    var done: Int64 = 0
    var total: Int64 = 0
}

/// Where one recording's copy stands, as this Mac shows it.
enum LabUploadState: Equatable {
    /// Never uploaded, or the person canceled: it is only on this Mac.
    case none
    /// Started by an account that is not signed in now.
    case waitingAccount(email: String)
    case waitingRecording
    case queued
    case preparing(Double)
    case uploading(done: Int64, total: Int64)
    case paused
    case uploaded(changed: Bool)
    case failed(message: String, needsConnect: Bool)
}

enum LabCloudAction: Equatable {
    case upload, uploadAgain, tryAgain, connect, pause, resume, cancel, share, openWeb
}

struct LabCloudMenuItem: Equatable {
    var action: LabCloudAction
    var title: String
    /// Why it cannot be pressed now.
    var reason: String?
}

enum LabCloudRules {
    static let recordingReason = "Uploads wait until the recording is stopped."
    static let emptyReason = "There is nothing recorded to upload."
    static let unavailableReason = "Not available yet"
    static let unavailableLine = "Upload and sharing are not available yet"
    static let restrictedNote = "Only you and people who can edit see what testers clicked and typed."

    static func needsConnect(_ message: String) -> Bool {
        message == ShareProblem.notConnected.message || message == ShareProblem.reconnect.message
    }

    /// `ownerEmail` is set only when nobody is signed in and `record` is the last account's.
    static func state(record: ShareRecord?, active: LabActiveUpload?, recording: Bool, waitingFor ownerEmail: String?, changed: Bool) -> LabUploadState {
        guard let record else { return .none }
        if let ownerEmail { return record.jobOpen ? .waitingAccount(email: ownerEmail) : .none }
        if record.jobOpen {
            if record.paused == true { return .paused }
            if let active, active.folderPath == record.folderPath {
                if let p = active.preparing { return .preparing(p) }
                return .uploading(done: active.done, total: active.total)
            }
            if let message = record.lastProblem { return .failed(message: message, needsConnect: needsConnect(message)) }
            return recording ? .waitingRecording : .queued
        }
        if record.lastUpdated != nil { return .uploaded(changed: changed) }
        if let message = record.lastProblem { return .failed(message: message, needsConnect: needsConnect(message)) }
        return .none
    }

    /// Whether there is a finished copy in WorkDrive that can be shared and opened.
    static func hasCopy(_ record: ShareRecord?) -> Bool { record?.lastUpdated != nil && record?.sessionID != nil }

    /// What can be done now, for the session page's strip and the card's menu alike.
    static func actions(_ state: LabUploadState, hasCopy: Bool, recording: Bool, hasTakes: Bool,
                        available: Bool = true) -> [LabCloudMenuItem] {
        guard available else {
            return [LabCloudMenuItem(action: .upload, title: "Upload to WorkDrive\u{2026}", reason: unavailableReason),
                    LabCloudMenuItem(action: .share, title: "Share\u{2026}", reason: unavailableReason)]
        }
        let blocked: String? = recording ? recordingReason : hasTakes ? nil : emptyReason
        func item(_ a: LabCloudAction, _ title: String, _ reason: String? = nil) -> LabCloudMenuItem {
            LabCloudMenuItem(action: a, title: title, reason: reason)
        }
        let copy = hasCopy ? [item(.share, "Share\u{2026}"), item(.openWeb, "Open on the Web")] : []
        switch state {
        case .none: return [item(.upload, "Upload to WorkDrive\u{2026}", blocked)]
        case .waitingAccount: return []
        case .waitingRecording, .queued, .preparing, .uploading:
            return [item(.pause, "Pause Upload"), item(.cancel, "Cancel Upload\u{2026}")] + copy
        case .paused: return [item(.resume, "Resume Upload", recording ? recordingReason : nil), item(.cancel, "Cancel Upload\u{2026}")] + copy
        case .uploaded(let changed): return (changed ? [item(.uploadAgain, "Upload Again\u{2026}", blocked)] : []) + copy
        case .failed(_, let connect):
            return [connect ? item(.connect, "Connect WorkDrive", nil) : item(.tryAgain, "Try Upload Again", blocked),
                    item(.cancel, "Cancel Upload\u{2026}")] + copy
        }
    }

    /// The words beside a recording. Empty when there is nothing to say on a card (`onCard`).
    static func line(_ state: LabUploadState, onCard: Bool = false) -> String {
        switch state {
        case .none: return onCard ? "" : "Only on this Mac"
        case .waitingAccount(let email): return onCard ? "Waiting for sign-in" : AccountRules.waitingLine(email)
        case .waitingRecording: return "Upload waits for the recording to stop"
        case .queued: return "Waiting to upload"
        case .preparing(let p): return "Preparing to upload \(percent(p))"
        case .uploading(let done, let total):
            if total <= 0 { return "Uploading" }
            let p = percent(ShareProgressRules.fraction(done: done, total: total))
            return onCard ? "Uploading \(p)" : "Uploading \(p) \u{00B7} \(ShareSizeRules.bytesLine(done)) of \(ShareSizeRules.bytesLine(total))"
        case .paused: return "Upload paused"
        case .uploaded(let changed): return changed ? "Changed since upload" : "In your WorkDrive"
        case .failed(let message, _): return onCard ? "Upload stopped" : message
        }
    }

    static func percent(_ fraction: Double) -> String { "\(Int((min(1, max(0, fraction)) * 100).rounded(.down)))%" }
}

// MARK: - What stands between a press on Upload and the upload

enum LabUploadStep: Equatable {
    case signIn
    case waitingBrowser
    /// Asking the service whether WorkDrive is connected.
    case checking
    case connect
    case connecting
    /// The server has no WorkDrive set up.
    case notSetUp
    case ready
}

enum LabUploadGate {
    static func step(signedIn: Bool, linking: Bool, accountKnown: Bool, workdrive: CarrierStatus?, connecting: Bool) -> LabUploadStep {
        if linking { return .waitingBrowser }
        guard signedIn else { return .signIn }
        guard accountKnown, let workdrive else { return .checking }
        if !workdrive.configured { return .notSetUp }
        if workdrive.connected { return .ready }
        return connecting ? .connecting : .connect
    }

    static func buttonTitle(_ step: LabUploadStep) -> String? {
        switch step {
        case .signIn: return "Sign in and upload"
        case .connect: return "Connect and upload"
        case .ready: return "Upload"
        case .waitingBrowser, .checking, .connecting, .notSetUp: return nil
        }
    }

    static func line(_ step: LabUploadStep) -> String {
        switch step {
        case .signIn: return "Sign in with your Greenroom account first. The upload starts after that."
        case .waitingBrowser: return "Waiting for your browser"
        case .checking: return "Checking your account\u{2026}"
        case .connect: return "Connect your WorkDrive first. The upload starts after that."
        case .connecting: return "Waiting for your browser. Allow Greenroom to use your WorkDrive."
        case .notSetUp: return ShareProblem.notSetUp.message
        case .ready: return "It goes to the \u{201C}\(ShareEngine.rootFolderName)\u{201D} folder in your WorkDrive."
        }
    }

    static func sizeLine(_ bytes: Int64?) -> String {
        guard let bytes else { return "Measuring\u{2026}" }
        return "\(ShareSizeRules.bytesLine(bytes)), plus copies made for watching on the web."
    }
}

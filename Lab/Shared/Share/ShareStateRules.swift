//
//  ShareStateRules.swift
//
//  Lab's copy of App/Share/ShareStateRules.swift, cut to what Lab keeps about an upload, the email list and the progress
//  fraction. Who it is shared with is read from the service, not kept here. Foundation only.
//
import Foundation

enum ShareRole: String, Codable, CaseIterable, Equatable {
    case viewer, editor

    var title: String { self == .viewer ? "Can view" : "Can edit" }
}

// MARK: - The owner's side

/// One uploaded recording, kept per account so an upload carries on after a restart.
struct ShareRecord: Codable, Equatable, Identifiable {
    var id: String { folderPath }
    /// The session folder on this Mac.
    var folderPath: String
    var title: String
    /// The session on the service (who it is shared with, where the package lives).
    var sessionID: String?
    /// The WorkDrive folder `Greenroom Lab/<name>`, in the owner's own WorkDrive.
    var remoteFolderID: String?
    /// Sub-folders made so far, by their path from the session folder ("web/cameras").
    var remoteFolders: [String: String] = [:]
    /// Files in WorkDrive now (hash-confirmed after each upload). Survives a restart; the plan is rebuilt from it.
    var uploaded: [ShareFile] = []
    var remoteFileIDs: [String: String] = [:]
    var created = ""
    var lastUpdated: Date?
    /// A job was started and not finished: carry it on at the next launch.
    var jobOpen = false
    var lastProblem: String?
    var stopped = false
    /// The person pressed Pause: not carried on until they press Resume.
    var paused: Bool?
}

extension ShareRecord {
    /// Everything this Mac believed about the cloud copy goes.
    mutating func forgetCopy() {
        sessionID = nil; remoteFolderID = nil; remoteFolders = [:]; uploaded = []; remoteFileIDs = [:]
        lastUpdated = nil; created = ""
    }
}

enum ShareEmailRules {
    /// Splits "a@x.com, b@y.com\nc@z.com" and drops what is not an address. Keeps order, drops repeats.
    static func parse(_ text: String) -> (valid: [String], invalid: [String]) {
        let parts = text.split(whereSeparator: { ",; \n\t".contains($0) }).map { String($0).trimmingCharacters(in: .whitespaces) }
        var valid: [String] = [], invalid: [String] = []
        for p in parts where !p.isEmpty {
            if isAddress(p) {
                if !valid.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { valid.append(p) }
            } else { invalid.append(p) }
        }
        return (valid, invalid)
    }

    static func isAddress(_ s: String) -> Bool {
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              !s.contains(" ") else { return false }
        return true
    }
}

enum ShareProgressRules {
    static func fraction(done: Int64, total: Int64) -> Double { total <= 0 ? 0 : min(max(Double(done) / Double(total), 0), 1) }
}

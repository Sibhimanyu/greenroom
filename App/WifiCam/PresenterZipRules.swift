//
//  PresenterZipRules.swift
//  Greenroom
//
//  Stage mode (stage-mode S8): what a zip of an HTML deck may hold, decided from its listing BEFORE anything is
//  unpacked. The listing is `zipinfo -l` output; this file turns it into entries and says yes or no (no symlinks, no
//  absolute or `..` names, at most 5000 entries, at most 1 GB once unpacked). Foundation only; the tests compile this
//  file as it is.
//

import Foundation

enum PresenterZipRules {
    static let maxEntries = 5000
    static let maxUncompressedBytes: Int64 = 1_073_741_824
    /// The listing text is read up to this size; a longer one is a refusal (a zip with millions of names).
    static let maxListingBytes = 8 * 1024 * 1024

    struct Entry: Equatable {
        var name: String
        var isSymlink: Bool
        var size: Int64
    }

    enum Verdict: Equatable {
        case ok
        /// A short reason for the log.
        case refused(String)
    }

    /// The entries of `zipinfo -l` output, or nil when the text is not a listing the footer agrees with (the line count in
    /// "N files, X bytes uncompressed" must equal the entries read, so a line this parser skipped cannot hide an entry).
    static func parse(zipinfoLong output: String) -> [Entry]? {
        var entries: [Entry] = []
        var footerCount: Int?
        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine)
            if let n = footer(line) { footerCount = n; continue }
            let parts = line.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: true)
            guard parts.count == 10, let mode = parts[0].first, "-dlbcps?".contains(mode), parts[0].count >= 10,
                  let size = Int64(parts[3]), size >= 0 else { continue }
            entries.append(Entry(name: String(parts[9]), isSymlink: mode == "l", size: size))
        }
        guard let footerCount, footerCount == entries.count else { return nil }
        return entries
    }

    private static func footer(_ line: String) -> Int? {
        guard let r = line.range(of: #"^(\d+) files?, \d+ bytes uncompressed"#, options: .regularExpression) else { return nil }
        return Int(line[r].prefix { $0.isNumber })
    }

    static func verdict(_ entries: [Entry]) -> Verdict {
        guard !entries.isEmpty else { return .refused("the zip is empty") }
        guard entries.count <= maxEntries else { return .refused("more than \(maxEntries) entries") }
        var total: Int64 = 0
        for e in entries {
            if e.isSymlink { return .refused("a symbolic link (\(e.name))") }
            if !PresenterDeckRules.isSafeEntry(e.name) { return .refused("an unsafe path (\(e.name))") }
            total += e.size
            if total > maxUncompressedBytes { return .refused("more than 1 GB once unpacked") }
        }
        return .ok
    }

    /// After unpacking: the bytes on disk are counted too, because a zip can lie about its sizes.
    static func unpackedSizeAllowed(_ bytes: Int64) -> Bool { bytes <= maxUncompressedBytes }
}

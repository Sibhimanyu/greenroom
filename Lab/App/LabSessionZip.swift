//
//  LabSessionZip.swift
//
//  The session folder as a zip, which keeps the folder as its top level (`zip`, which can leave files out; the folder
//  itself is not touched). Left out: the video files of layers the watcher hid, and always the copies made for watching
//  on the web (`web/`, `lab-web.json`, `thumbnail.jpg`), which may show what has been hidden since and can be made again.
//
import Foundation

enum LabSessionZip {
    /// `zip -x` patterns for the web copies of the session folder `name`, and of nothing deeper with the same names.
    static func webPatterns(folderName name: String) -> [String] {
        // `zip` has no working escape for its wildcard characters: each becomes "any one character".
        let folder = String(name.map { "*?[]\\".contains($0) ? "?" : $0 })
        return ["web/*", LabWebCopyRules.fileName, LabWebCopyRules.thumbnailName].map { "\(folder)/\($0)" }
    }

    /// nil when it was saved. `hidden` is `LabSessionFile.hiddenFilePatterns`.
    static func export(_ source: URL, hidden: [String], to destination: URL) -> String? {
        // `zip` adds to an existing archive, and the person already agreed to replace it.
        try? FileManager.default.removeItem(at: destination)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = source.deletingLastPathComponent()
        p.arguments = ["-r", "-q", destination.path, source.lastPathComponent, "-x"] + hidden + webPatterns(folderName: source.lastPathComponent)
        let err = Pipe(); p.standardError = err
        do { try p.run() } catch { return "The session could not be exported: \(error.localizedDescription)" }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? nil : "The session could not be exported."
    }
}

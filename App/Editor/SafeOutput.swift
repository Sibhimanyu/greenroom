//
//  SafeOutput.swift
//  Greenroom
//
//  The one way a video lands on disk (Foundation only, Tests/ExportSafetyTests.swift): it is written to a temporary file on the
//  destination's volume and swapped into place only when it is complete. A failure, a cancel or a quit removes only the temporary
//  file, so a file that was already at the destination survives untouched.
//
//  Spec: editor-redesign "Export safety" EX2, EX3
//
import Foundation

enum SafeOutput {
    private final class Scratch: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: Set<URL> = []
        func add(_ url: URL) { lock.lock(); folders.insert(url); lock.unlock() }
        func remove(_ url: URL) { lock.lock(); folders.remove(url); lock.unlock(); try? FileManager.default.removeItem(at: url) }
        func all() -> [URL] { lock.lock(); defer { lock.unlock() }; return Array(folders) }
    }
    private static let scratch = Scratch()

    /// Runs `render` on a temporary file and moves the result to `destination`. `sidecar` (the time map) goes beside the video
    /// under `sidecarURL`, only once the video is in place; an older sidecar there is removed when there is none to write.
    static func write(to destination: URL, inputs: [URL], sidecar: Data? = nil, sidecarURL: URL? = nil,
                      render: (URL) async throws -> Void) async throws {
        // EX3: before anything is touched.
        guard !ExportRules.isInput(destination, of: inputs) else { throw ExportProblem.outputIsInput }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let folder = try scratchFolder(for: destination)
        scratch.add(folder)
        defer { scratch.remove(folder) }
        let temporary = folder.appendingPathComponent(destination.lastPathComponent)
        try await render(temporary)
        // Cancel counts until the swap; after it the video is made.
        try Task.checkCancellation()
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: destination)
        }
        guard let sidecarURL else { return }
        if let sidecar {
            try? sidecar.write(to: sidecarURL, options: .atomic)
        } else {
            try? fm.removeItem(at: sidecarURL)
        }
    }

    /// Quit: the process is ending, so every temporary file still being written goes now.
    static func abandonAll() {
        for folder in scratch.all() { scratch.remove(folder) }
    }

    /// A folder on the destination's own volume, so the swap is a rename and not a copy.
    private static func scratchFolder(for destination: URL) throws -> URL {
        let fm = FileManager.default
        if let folder = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true) {
            return folder
        }
        let folder = destination.deletingLastPathComponent().appendingPathComponent(".greenroom-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

//
//  TakeVersionStore.swift
//  Greenroom
//
//  The disk side of versions (`TakeVersionRules` has the format and every decision). Every read and write of a file in
//  `<take>.versions/` goes through an `NSFileCoordinator`, so a sync provider (WorkDrive, iCloud) sees whole files and waits for
//  ours. A write is a temp file in the same folder renamed into place (`Data.write(.atomic)`), so a half-written version never
//  looks valid. A version file is only ever created, never replaced; deleting writes a tombstone and unlinks nothing.
//  `VersionList` is what the views watch: it rescans when this Mac writes and when a file arrives from another Mac
//  (`NSFilePresenter` on the session folder), so the history and Watch's "Latest" follow it.
//
//  Spec: editor-redesign R137 to R150
//

import AppKit
import Combine
import Foundation

enum TakeVersionStore {
    static func folder(for take: URL) -> URL { TakeFiles.versionsFolder(for: take) }
    static func sessionFolder(of take: URL) -> URL { take.deletingLastPathComponent() }

    // MARK: Reading

    /// The history of a take, oldest first. A take that has no versions folder has none.
    static func scan(take: URL) -> [VersionEntry] {
        let dir = folder(for: take)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let files = names.filter { !$0.hasPrefix(".") }.map { VersionFile(name: $0, data: coordinatedRead(dir.appendingPathComponent($0))) }
        return VersionScan.entries(from: files)
    }

    /// The latest version's edit with paths resolved for this Mac, or nil.
    static func resolvedEdit(of entry: VersionEntry, take: URL) -> TakeEditDocument? {
        entry.version.map { VersionPaths.resolved($0.edit, sessionFolder: sessionFolder(of: take)) }
    }

    // MARK: Writing

    enum SaveError: Error { case couldNotWrite }

    /// Keeps `edit` as the next version. Instant: one small file. `now` and `random` are for the tests.
    @discardableResult
    static func save(edit: TakeEditDocument, lengthSeconds: Double?, take: URL, parent: String?, timeMap: TimeMap? = nil,
                     author: String = authorName(), now: Date = Date(),
                     random: UInt32 = UInt32.random(in: 0...UInt32.max)) throws -> TakeVersion {
        let id = VersionID.make(created: now, random: random)
        // The time is kept to the second, as the id has it, so the file and its contents say the same.
        let created = VersionID.date(of: id) ?? now
        let version = TakeVersion(id: id, created: created, author: author, parent: parent,
                                  summary: VersionSummary.make(of: edit, lengthSeconds: lengthSeconds),
                                  edit: VersionPaths.snapshot(edit, sessionFolder: sessionFolder(of: take)), timeMap: timeMap)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(version) else { throw SaveError.couldNotWrite }
        let dir = folder(for: take)
        // Never a session folder again (R161): with the take gone there is nothing to keep a version of.
        guard makeFolder(for: take) else { throw SaveError.couldNotWrite }
        let url = dir.appendingPathComponent(VersionID.versionFile(id))
        guard !FileManager.default.fileExists(atPath: url.path), coordinatedWrite(data, to: url) else { throw SaveError.couldNotWrite }
        return version
    }

    static func setMeta(id: String, name: String?, note: String?, take: URL, now: Date = Date()) {
        var meta = VersionMeta()
        meta.name = name.flatMap { $0.isEmpty ? nil : $0 }
        meta.note = note.flatMap { $0.isEmpty ? nil : $0 }
        meta.updated = VersionTime.string(from: now)
        guard let data = try? JSONEncoder().encode(meta) else { return }
        let dir = folder(for: take)
        guard makeFolder(for: take) else { return }
        _ = coordinatedWrite(data, to: dir.appendingPathComponent(VersionID.metaFile(id)))
    }

    /// `<take>.versions/` inside the session folder, only while the take is there.
    private static func makeFolder(for take: URL) -> Bool {
        let fm = FileManager.default
        let dir = folder(for: take)
        if fm.fileExists(atPath: dir.path) { return true }
        return (try? fm.createDirectory(at: dir, withIntermediateDirectories: false)) != nil
    }

    /// Hides a version. Nothing is unlinked.
    static func delete(id: String, take: URL, now: Date = Date()) {
        let stone = VersionTombstone(deleted: VersionTime.string(from: now))
        guard let data = try? JSONEncoder().encode(stone) else { return }
        _ = coordinatedWrite(data, to: folder(for: take).appendingPathComponent(VersionID.tombstoneFile(id)))
    }

    /// Brings a deleted version back: its tombstones (a sync copy may have made more than one) are removed.
    static func undelete(id: String, take: URL) {
        let dir = folder(for: take)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        where VersionID.prefix(of: name) == id && name.contains(".deleted") {
            coordinatedRemove(dir.appendingPathComponent(name))
        }
    }

    /// Versions deleted more than `retentionDays` ago go to the Mac's Trash (never unlinked).
    static func purgeExpired(take: URL, now: Date = Date()) {
        let dir = folder(for: take)
        for entry in scan(take: take) where entry.isDeleted && VersionRules.isPurgeable(deletedAt: entry.deletedAt, now: now) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where VersionID.prefix(of: name) == entry.id {
                try? FileManager.default.trashItem(at: dir.appendingPathComponent(name), resultingItemURL: nil)
            }
        }
    }

    /// The Mac user's full name, for "author".
    static func authorName() -> String {
        let name = NSFullUserName()
        return name.isEmpty ? NSUserName() : name
    }

    // MARK: Coordinated file access

    static func coordinatedRead(_ url: URL) -> Data? {
        var result: Data?
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { readURL in
            result = try? Data(contentsOf: readURL)
        }
        return result
    }

    @discardableResult
    static func coordinatedWrite(_ data: Data, to url: URL) -> Bool {
        var ok = false
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { writeURL in
            ok = (try? data.write(to: writeURL, options: .atomic)) != nil
        }
        return ok && error == nil
    }

    static func coordinatedRemove(_ url: URL) {
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &error) { removeURL in
            try? FileManager.default.removeItem(at: removeURL)
        }
    }
}

// MARK: - What the views watch

/// The history of one take, kept up to date: after this Mac writes, when a file arrives from another Mac, and when the app comes
/// back to the front. One per place that shows versions (the editor, the Watch page).
@MainActor
final class VersionList: NSObject, ObservableObject {
    @Published private(set) var entries: [VersionEntry] = []
    private(set) var take: URL?
    private var presenter: Presenter?
    private var activation: AnyCancellable?

    var latest: VersionEntry? { VersionRules.latest(entries) }
    var visible: [VersionEntry] { VersionRules.shown(entries) }

    /// The latest version's edit as this Mac reads it (paths resolved); kept with `entries`.
    private(set) var latestEdit: TakeEditDocument?

    func watch(take: URL?) {
        if take == self.take, presenter != nil || take == nil { refresh(); return }
        stop()
        self.take = take
        guard let take else { entries = []; latestEdit = nil; return }
        let presenter = Presenter(folder: TakeVersionStore.sessionFolder(of: take), versions: TakeVersionStore.folder(for: take)) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        self.presenter = presenter
        NSFileCoordinator.addFilePresenter(presenter)
        activation = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        refresh()
        // Old tombstoned versions go to the Trash, once per take opened.
        DispatchQueue.global(qos: .utility).async { TakeVersionStore.purgeExpired(take: take) }
    }

    func stop() {
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        presenter = nil
        activation = nil
        take = nil
        entries = []
        latestEdit = nil
    }

    func refresh() {
        guard let take else { return }
        let found = TakeVersionStore.scan(take: take)
        if found != entries {
            latestEdit = VersionRules.latest(found).flatMap { TakeVersionStore.resolvedEdit(of: $0, take: take) }
            entries = found
        }
    }

    /// Watches the session folder (the versions folder may not exist yet) and tells when something inside `<take>.versions` moves.
    private final class Presenter: NSObject, NSFilePresenter {
        let presentedItemURL: URL?
        let presentedItemOperationQueue = OperationQueue()
        private let prefix: String
        private let changed: () -> Void

        init(folder: URL, versions: URL, changed: @escaping () -> Void) {
            presentedItemURL = folder
            prefix = versions.standardizedFileURL.path
            self.changed = changed
            super.init()
        }

        private func note(_ url: URL) {
            if url.standardizedFileURL.path.hasPrefix(prefix) { changed() }
        }

        func presentedSubitemDidAppear(at url: URL) { note(url) }
        func presentedSubitemDidChange(at url: URL) { note(url) }
        func presentedSubitem(at url: URL, didMoveTo newURL: URL) { note(url); note(newURL) }
        func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping (Error?) -> Void) {
            note(url)
            completionHandler(nil)
        }
    }
}

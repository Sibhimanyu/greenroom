//
//  LabStores.swift
//
//  Lab's two small files on disk: the paired devices
//  (~/Library/Application Support/Greenroom Lab/devices.json) and the sessions
//  (one folder each under ~/Documents/Greenroom Lab/). Both take their root as a
//  parameter so tests use a temporary folder. Nothing here touches Greenroom's folders.
//
import Foundation

struct LabDeviceStore {
    var directory: URL
    static let fileName = "devices.json"

    init(directory: URL = LabIdentity.supportDirectory()) { self.directory = directory }

    private var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    func load() -> [LabPairedDevice] {
        guard let data = try? Data(contentsOf: fileURL),
              let devices = try? JSONDecoder().decode([LabPairedDevice].self, from: data) else { return [] }
        // Older builds could list a built-in "This Mac (demo)" device (ids start "lab-demo-"); it is gone, so forget it.
        return devices.filter { !$0.id.hasPrefix("lab-demo-") }
    }

    @discardableResult
    func save(_ devices: [LabPairedDevice]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(devices).write(to: fileURL, options: .atomic)
            return true
        } catch { return false }
    }
}

struct LabSessionStore {
    var root: URL

    init(root: URL = LabIdentity.recordingsDirectory()) { self.root = root }

    /// Every folder under the root that holds a Lab session, newest first. A folder with no
    /// `lab-session.json` is not a Lab session and is left out (it may be something else the person keeps there).
    func list() -> [LabSessionSummary] {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let found = names.compactMap { name -> LabSessionSummary? in
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let url = folder.appendingPathComponent(LabSessionRules.sessionFileName)
            guard let data = try? Data(contentsOf: url),
                  let file = try? decoder.decode(LabSessionFile.self, from: data) else { return nil }
            let title = SessionMetadata.load(in: folder).title ?? file.name
            let notes = ScreenroomNotesFile.load(in: folder).map(\.text).joined(separator: "\n")
            return LabSessionSummary(folderName: name, title: title, createdAt: file.createdAt,
                                     deviceCount: file.devices.count,
                                     testerLabels: file.testerLabels, notesText: notes, deviceNames: file.devices.map(\.name))
        }
        return LabSessionRules.sorted(found)
    }

    /// What a session was set up with (`lab-session.json`), nil when the folder is not a Lab session.
    func file(in folderName: String) -> LabSessionFile? {
        let url = root.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(LabSessionRules.sessionFileName)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(LabSessionFile.self, from: data)
    }

    /// Rewrites `lab-session.json`: a device added to a live session after Record joins its list.
    @discardableResult
    func save(_ file: LabSessionFile, in folderName: String) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let url = folder(folderName).appendingPathComponent(LabSessionRules.sessionFileName)
        return (try? encoder.encode(file).write(to: url, options: .atomic)) != nil
    }

    func folder(_ folderName: String) -> URL { root.appendingPathComponent(folderName, isDirectory: true) }

    /// The session's shown name; its folder keeps the old one.
    func rename(_ folderName: String, to title: String) -> Bool {
        var meta = SessionMetadata.load(in: folder(folderName))
        meta.title = title
        return meta.save(in: folder(folderName))
    }

    /// A take's shown name; its files keep "Take N".
    func rename(take: String, in folderName: String, to title: String) -> Bool {
        var meta = SessionMetadata.load(in: folder(folderName))
        var names = meta.names ?? [:]
        names[take] = title == take ? nil : title
        meta.names = names.isEmpty ? nil : names
        return meta.save(in: folder(folderName))
    }

    enum CreateError: Error, Equatable { case blocked(String), disk }

    /// Makes the folder and writes `session.json` (SessionMetadata, kind "lab") and `lab-session.json`.
    func create(_ draft: LabSessionDraft, devices: [LabPairedDevice], now: Date = Date()) -> Result<LabSessionSummary, CreateError> {
        if let why = LabSessionRules.createBlockReason(draft, knownDeviceIDs: Set(devices.map(\.id))) {
            return .failure(.blocked(why))
        }
        let folder = SessionFolders.uniqueSessionFolder(named: LabSessionRules.folderName(for: draft, started: now), in: root)
        let file = LabSessionRules.file(for: draft, devices: devices, created: now)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(file).write(to: folder.appendingPathComponent(LabSessionRules.sessionFileName), options: .atomic)
            var meta = SessionMetadata()
            meta.title = file.name
            meta.kind = LabSessionRules.kind
            guard meta.save(in: folder) else { throw CreateError.disk }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return .failure(.disk)
        }
        return .success(LabSessionSummary(folderName: folder.lastPathComponent, title: file.name, createdAt: now,
                                          deviceCount: file.devices.count,
                                          testerLabels: file.testerLabels))
    }
}

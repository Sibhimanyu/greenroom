//
//  LabCloudTake.swift
//
//  A recording in WorkDrive, made ready to watch (docs/specs/lab-web.md LW5, LW10): what `view` says it is made of, its
//  data files, and the heat the server works out. Everything is held in memory and nothing is written to disk; the video
//  and sound are streamed (`LabStream`). A person who may only view is given less by the server, and this copes with any
//  of it being left out.
//
import AVFoundation
import Foundation

/// `GET /api/lab/sessions/<id>/view`.
struct LabWebView: Decodable, Equatable {
    struct Media: Decodable, Equatable { var url: String; var type: String?; var offset: Double? }
    struct Ref: Decodable, Equatable { var url: String }
    struct Device: Decodable, Equatable {
        var name: String
        var screen: Media?
        var camera: Media?
        var mic: Media?
        var sound: Media?
        /// "pointer", "events", "web", "gaze", "screens", "activity".
        var data: [String: Ref]?
        var tasks: [LabSectionSpan]?
    }
    struct Take: Decodable, Equatable {
        var no: Int
        var name: String
        var seconds: Double?
        var log: Ref?
        var transcript: Ref?
        var controlRoom: Media?
        var devices: [Device]
    }
    var takes: [Take]
    var notes: Ref?
    var canEdit: Bool?
    /// The marker of the notes this person added (LW12).
    var you: String?
}

/// `GET /api/lab/sessions/<id>/heat`: [ms, x, y] clicks and [ms, x, y, weight] pointer samples.
struct LabWebHeat: Decodable, Equatable {
    var clicks: [[Double]]?
    var pointer: [[Double]]?
    var inputOff: Bool?

    var track: LabPointerTrack {
        var track = LabPointerTrack()
        func unit(_ v: Double) -> Bool { v >= 0 && v <= 1 }
        for r in pointer ?? [] where r.count >= 3 && unit(r[1]) && unit(r[2]) {
            track.t.append(Int(r[0])); track.x.append(r[1]); track.y.append(r[2])
        }
        track.clicks = (clicks ?? []).filter { $0.count >= 3 && unit($0[1]) && unit($0[2]) }.map { LabPointerClick(t: Int($0[0]), x: $0[1], y: $0[2], button: "left") }
        return track
    }
}

/// One take of a WorkDrive recording, ready for the player.
struct LabCloudTake {
    var number: Int
    var name: String
    var seconds: Double
    var canEdit: Bool
    var contents: LabTakeContents
    /// Seconds after the take's zero at which each sound starts.
    var offsets: [URL: Double] = [:]
    var events: [LabEvent] = []
    var notes: [ScreenroomNote] = []
    var marks: [UUID: LabNoteMark] = [:]
    /// Who added each note on the recording's page, as a marker.
    var addedBy: [UUID: String] = [:]
    var transcript: LabTranscript?
    var sections: [String: [LabSectionSpan]] = [:]
    var heat: [String: LabWebHeat] = [:]
    var gaze: [String: LabGazeRules.File] = [:]
    var screens: [String: LabScreenFile] = [:]
    var activity: [String: LabRecordingActivity] = [:]
    var keys: [String: [Int]] = [:]
    /// The events' id of each machine, where it can be told.
    var deviceIDs: [String: String] = [:]
    var stream: LabStreamLoader
    /// Some of the details did not come.
    var partial = false
    /// Recorded on a laptop in a session, not from a Mac.
    var fromWeb = false
    var you: String?
}

enum LabCloudTakeRules {
    /// The folder names of a take's machines: their names, made different where two are the same.
    static func folderNames(_ devices: [LabWebView.Device]) -> [String] { LabTakeFiles.folderNames(for: devices.map(\.name)) }

    /// The names the player asks the loader for, and their signed addresses. The same names come of a fresh `view`.
    static func media(_ take: LabWebView.Take) -> [String: LabStreamFile] {
        var out: [String: LabStreamFile] = [:]
        func add(_ name: String, _ m: LabWebView.Media?, _ mime: String) { if let m { out[name] = LabStreamFile(address: m.url, mime: m.type ?? mime) } }
        for (i, d) in take.devices.enumerated() {
            add("\(i)-screen.mp4", d.screen, "video/mp4")
            add("\(i)-camera.mp4", d.camera, "video/mp4")
            add("\(i)-mic.m4a", d.mic, "audio/mp4")
            add("\(i)-sound.m4a", d.sound, "audio/mp4")
        }
        add("room.m4a", take.controlRoom, "audio/mp4")
        return out
    }

    static func contents(_ take: LabWebView.Take) -> (LabTakeContents, [URL: Double]) {
        let have = media(take)
        var offsets: [URL: Double] = [:]
        func url(_ name: String, _ m: LabWebView.Media?) -> URL? {
            guard have[name] != nil else { return nil }
            let url = LabStreamLoader.url(name: name)
            if let offset = m?.offset, offset != 0 { offsets[url] = offset }
            return url
        }
        let folders = folderNames(take.devices)
        let devices = take.devices.enumerated().map { i, d in
            LabTakeContents.DeviceTracks(folderName: folders[i], screenFile: url("\(i)-screen.mp4", d.screen), cameraFile: url("\(i)-camera.mp4", d.camera),
                                         micFile: url("\(i)-mic.m4a", d.mic), soundFile: url("\(i)-sound.m4a", d.sound))
        }
        return (LabTakeContents(name: "Take \(take.no)", devices: devices, controlRoomVoice: url("room.m4a", take.controlRoom)), offsets)
    }

    /// The take's notes out of `notes.jsonl`: those timed from it, or untimed ones when there is only one take.
    static func notes(_ data: Data, take: String, takeCount: Int) -> (notes: [ScreenroomNote], marks: [UUID: LabNoteMark]) {
        struct Tag: Decodable { var tag: String?; var tagName: String? }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var notes: [ScreenroomNote] = [], marks: [UUID: LabNoteMark] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let bytes = Data(line.utf8)
            guard let note = try? decoder.decode(ScreenroomNote.self, from: bytes),
                  note.timedFrom == take || (note.timedFrom == nil && takeCount == 1) else { continue }
            notes.append(note)
            if let t = try? decoder.decode(Tag.self, from: bytes), let tag = t.tag.flatMap(LabTag.init(rawValue:)) {
                marks[note.id] = LabNoteMark(tag: tag, name: t.tagName ?? tag.defaultName)
            }
        }
        return (notes.sorted { $0.atMs < $1.atMs }, marks)
    }

    static func addedBy(_ data: Data) -> [UUID: String] {
        struct Line: Decodable { var id: UUID; var addedBy: String? }
        var out: [UUID: String] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if let l = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)), let mark = l.addedBy { out[l.id] = mark }
        }
        return out
    }

    /// With one machine in the take, whatever id its events carry is its own.
    static func deviceID(_ events: [LabEvent]) -> String? {
        let ids = events.compactMap(\.device)
        return Dictionary(grouping: ids, by: { $0 }).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
    }
}

/// Reads a take of a WorkDrive recording.
struct LabCloudTakeLoader {
    let client: LabRecordingsClient
    let sessionID: String
    var transport: ServiceTransport?

    func view() async throws -> LabWebView { try await client.view(sessionID) }

    func load(_ view: LabWebView, take number: Int) async -> LabCloudTake? {
        guard let t = view.takes.first(where: { $0.no == number }) ?? view.takes.first else { return nil }
        let (contents, offsets) = LabCloudTakeRules.contents(t)
        let client = self.client, id = sessionID, no = t.no
        let fetcher = LabStreamFetcher(files: LabCloudTakeRules.media(t), origin: client.origin, transport: transport ?? URLSessionServiceTransport(timeout: 60),
                                       renew: {
            let fresh = try await client.view(id)
            guard let again = fresh.takes.first(where: { $0.no == no }) else { throw LabStreamFetcher.Failure.badAddress }
            return LabCloudTakeRules.media(again)
        })
        var out = LabCloudTake(number: t.no, name: t.name, seconds: t.seconds ?? 0, canEdit: view.canEdit == true,
                               contents: contents, offsets: offsets, stream: LabStreamLoader(fetcher: fetcher))

        // One at a time: the server holds only so many files open for one person.
        func read(_ ref: LabWebView.Ref?) async -> Data? {
            guard let ref else { return nil }
            do { return try await client.data(at: ref.url) }
            catch { out.partial = true; return nil }
        }
        if let data = await read(t.log) { out.events = LabEventRules.sorted(LabEventRules.decodeList(data) ?? LabEventRules.parseLines(data)) }
        out.you = view.you
        if let data = await read(view.notes) {
            (out.notes, out.marks) = LabCloudTakeRules.notes(data, take: "Take \(t.no)", takeCount: view.takes.count)
            out.addedBy = LabCloudTakeRules.addedBy(data)
        }
        if let data = await read(t.transcript) { out.transcript = LabTranscript.decode(data) }
        for (i, d) in t.devices.enumerated() {
            let folder = contents.devices[i].folderName
            out.sections[folder] = d.tasks ?? []
            let data = d.data ?? [:]
            if d.screen != nil {
                do { out.heat[folder] = try await client.heat(id, take: t.no, device: i) } catch { out.partial = true }
            }
            if let bytes = await read(data["gaze"]) { out.gaze[folder] = try? JSONDecoder().decode(LabGazeRules.File.self, from: bytes) }
            if let bytes = await read(data["screens"]), let file = try? JSONDecoder().decode(LabScreenFile.self, from: bytes),
               file.version == LabScreenFile.currentVersion { out.screens[folder] = file }
            guard out.canEdit else { continue }
            let raw = await read(data["events"])
            let activity = LabRecordingActivity.read(web: await read(data["web"]), activity: await read(data["activity"]), events: raw)
            out.activity[folder] = activity
            if let raw, let events = try? JSONDecoder().decode(RecordingEvents.self, from: raw) {
                out.keys[folder] = events.keys.map { Int(($0.t * 1000).rounded()) }
            }
        }
        if t.devices.count == 1, let first = contents.devices.first?.folderName { out.deviceIDs[first] = LabCloudTakeRules.deviceID(out.events) }
        return out
    }
}

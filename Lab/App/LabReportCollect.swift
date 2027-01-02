//
//  LabReportCollect.swift
//
//  Reads a session folder into a `LabReport`: events, notes, the transcript when a take has one, a still of the screen at
//  each note (AVAssetImageGenerator on the take's screen.mp4) and the click and pointer maps (the heatmap code the player
//  uses). Only the log, the notes, pointer positions and the screen are read: never keys or clipboard text. A screen the
//  watcher hid in the player is left out of the report too. Runs off the main thread.
//
import AVFoundation
import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LabReportCollect {
    static let stillWidth = 960
    static let mapWidth = 960
    static let jpegQuality = 0.72

    static func collect(folder: URL, title: String, takes: [(name: String, title: String)],
                        locale: Locale = .current, timeZone: TimeZone = .current) async -> LabReport {
        let file = LabSessionStore(root: folder.deletingLastPathComponent()).file(in: folder.lastPathComponent)
        let dates = DateFormatter()
        dates.locale = locale; dates.timeZone = timeZone; dates.dateStyle = .long; dates.timeStyle = .none
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var report = LabReport(title: title, date: file.map { dates.string(from: $0.createdAt) + ", " + LabTime.words($0.createdAt, calendar: calendar) } ?? "")
        guard let file else { return report }
        let allNotes = ScreenroomNotesFile.load(in: folder)
        let marks = LabNotesFile.marks(in: folder)
        for take in takes {
            report.takes.append(await collect(take: take.name, title: take.title, folder: folder, file: file,
                                              notes: LabNoteRules.notes(allNotes, take: take.name), marks: marks, calendar: calendar))
        }
        return report
    }

    private struct Device {
        var id: String
        var name: String
        var tester: String
        var folderName: String
        var screen: URL?
        var aspect = 16.0 / 9
    }

    private static func collect(take name: String, title: String, folder: URL, file: LabSessionFile,
                                notes: [ScreenroomNote], marks: [UUID: LabNoteMark], calendar: Calendar) async -> LabReportTake {
        let take = LabTakeFiles.takeURL(name: name, in: folder)
        let events = LabEventStore.load(for: take)
        let folderNames = LabTakeFiles.folderNames(for: file.devices.map(\.name))
        let contents = LabTakeLoader.load(takeName: name, in: folder, deviceFolders: folderNames)
        let view = file.view(take: name)
        let deviceNames = Dictionary(uniqueKeysWithValues: file.devices.map { ($0.id, $0.name) })

        var lengthMs = max(events.map { max($0.t, $0.payload.endMs ?? 0) }.max() ?? 0, notes.last?.atMs ?? 0)
        var devices: [Device] = []
        for (i, session) in file.devices.enumerated() {
            let tracks = contents.devices.first { $0.folderName == folderNames[i] }
            // A device added to the session after this take has nothing in it.
            guard tracks != nil || events.contains(where: { $0.device == session.id }) else { continue }
            var d = Device(id: session.id, name: session.name, tester: file.testerLabel(at: i), folderName: folderNames[i])
            for url in [tracks?.screenFile, tracks?.cameraFile, tracks?.micFile].compactMap({ $0 }) {
                if let length = try? await AVURLAsset(url: url).load(.duration), length.isNumeric {
                    lengthMs = max(lengthMs, Int(length.seconds * 1000))
                }
            }
            if let screen = tracks?.screenFile, !view.hideScreen.contains(folderNames[i]),
               let track = try? await AVURLAsset(url: screen).loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize), size.height > 0 {
                d.screen = screen
                d.aspect = Double(size.width / size.height)
            }
            devices.append(d)
        }

        var out = LabReportTake(title: title, durationMs: lengthMs)
        if let start = events.first(where: { $0.kind == .recordingStart })?.payload.wall {
            out.time = LabTime.words(Date(timeIntervalSince1970: Double(start) / 1000), calendar: calendar)
        }
        out.counts = LabReportCounts.of(events)
        out.counts.notes = notes.filter { !$0.text.isEmpty }.count

        for device in devices {
            var m = LabReportMachine(tester: device.tester, name: device.name)
            m.counts = LabReportCounts.of(events, device: device.id)
            m.moments = LabReportRules.momentGroups(events: events, device: device.id, deviceNames: deviceNames)
            let data = LabHeatmapData.load(take: take, device: device.folderName, screenFile: device.screen, aspect: device.aspect, totalMs: lengthMs)
            m.counts.clicks = data.pointer?.clicks.count ?? 0
            out.counts.clicks += m.counts.clicks
            // Drawn over the screen as it was at the first click (the start of a take is often an empty desktop).
            var background: CGImage?
            if let screen = device.screen, data.pointer != nil {
                background = await still(screen, atMs: data.pointer?.clicks.first?.t ?? lengthMs / 2)
            }
            m.clickMap = map(data, .clicks, background: background)
            m.pointerMap = map(data, .pointer, background: background)
            out.machines.append(m)
        }

        var noteDevice: [String: String] = [:]
        for e in events where e.kind == .note { if let id = e.payload.noteID, let d = e.device { noteDevice[id] = d } }
        for note in notes {
            let tagged = noteDevice[note.id.uuidString]
            var item = LabReportNote(ms: note.atMs, text: note.text, tester: devices.first { $0.id == tagged }?.tester)
            item.mark = marks[note.id]
            for device in devices where tagged == nil || device.id == tagged {
                guard let screen = device.screen, let image = await still(screen, atMs: note.atMs),
                      let jpeg = jpeg(image, maxWidth: stillWidth) else { continue }
                item.stills.append(LabReportStill(label: device.tester, image: jpeg))
            }
            out.notes.append(item)
        }

        if let data = try? Data(contentsOf: take.deletingPathExtension().appendingPathExtension("transcript.json")) {
            var names: [String: String] = [:]
            for d in devices { names[d.id] = d.tester; names[d.folderName] = d.tester; names[d.name] = d.tester }
            out.transcript = LabReportRules.transcript(data, names: names)
        }
        return out
    }

    /// The frame at `ms`, held inside the file: before its first picture or after its last, the nearest one.
    private static func still(_ url: URL, atMs ms: Int) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange) else { return nil }
        let from = Int((range.start.seconds * 1000).rounded()), to = Int((range.end.seconds * 1000).rounded())
        let held = min(max(ms, from), max(from, to - 100))
        if let image = await LabHeatmapRender.still(of: url, atMs: held) { return image }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        return try? await generator.image(at: CMTime(value: Int64(held), timescale: 1000)).image
    }

    /// nil when there is nothing to show (no clicks, or the pointer was not seen).
    private static func map(_ data: LabHeatmapData, _ mode: LabHeatmapMode, background: CGImage?) -> LabReportImage? {
        let points = data.points(mode)
        let grid = LabHeatmapRules.grid(points: points, aspect: data.aspect, sigma: LabHeatmapRules.sigma(mode))
        guard !grid.isEmpty else { return nil }
        let clicks = mode == .clicks ? points.map { CGPoint(x: $0.x, y: $0.y) } : []
        let image = LabHeatmapRender.compose(still: background, grid: grid, clicks: clicks, aspect: data.aspect, caption: nil)
        return image.flatMap { jpeg($0, maxWidth: mapWidth) }
    }

    static func jpeg(_ image: CGImage, maxWidth: Int) -> LabReportImage? {
        let width = min(image.width, maxWidth)
        let height = max(1, Int((Double(image.height) * Double(width) / Double(image.width)).rounded()))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let small = ctx.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return LabReportImage(data: data as Data, width: width, height: height)
    }
}

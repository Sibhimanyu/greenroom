//
//  LabWebCopies.swift
//
//  Makes what a browser plays out of a finished session folder (docs/specs/lab-web.md LW4): `web/Take N - <Device>.mp4`,
//  `web/cameras/...`, `thumbnail.jpg` and `lab-web.json`. It reads the take as the app's player does (`LabTakeLoader`),
//  and leaves out a layer the watcher hid. It only ever writes `web/`, `thumbnail.jpg` and `lab-web.json`; the
//  recording is never changed.
//
//  A copy is made again only when its sources changed (`web/.lab-web-state.json`). Each file is written under a
//  temporary name and then renamed, and `lab-web.json` is taken away while copies are being made and written last,
//  so a cancel or a crash leaves nothing that looks finished. One session is worked on at a time.
//
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// What could not be made. The rest of the session was, and `lab-web.json` lists it.
struct LabWebCopyError: LocalizedError, Equatable {
    var failures: [String]
    var errorDescription: String? { "Some web copies could not be made. " + failures.joined(separator: " ") }
}

private actor LabWebCopyQueue {
    static let shared = LabWebCopyQueue()
    private var busy = false

    func enter() async throws {
        while busy { try await Task.sleep(nanoseconds: 50_000_000) }
        try Task.checkCancellation()
        busy = true
    }

    func leave() { busy = false }
}

struct LabWebCopies: LabWebCopying {
    /// The files in `session` that an upload must not send, as paths relative to it, sorted: the originals of layers
    /// the watcher hid (`LabSessionFile.hiddenFilePatterns`, what the zip export leaves out), the copies made from
    /// them before they were hidden, and the dot files in `web/` (what was made from what, and anything half made).
    static func pathsNotToUpload(session: URL) -> [String] {
        let file = LabSessionStore(root: session.deletingLastPathComponent()).file(in: session.lastPathComponent)
        let patterns = file?.hiddenFilePatterns ?? []
        let all = FileManager.default.enumerator(atPath: session.path)?.allObjects as? [String] ?? []
        // The patterns are `zip`'s, under a folder of any name; its `*` crosses "/", as `fnmatch`'s does without flags.
        func hidden(_ path: String) -> Bool { patterns.contains { fnmatch($0, "session/\(path)", 0) == 0 } }
        let state = (try? Data(contentsOf: session.appendingPathComponent("\(LabWebCopyRules.folder)/\(LabWebCopyRules.stateName)")))
            .flatMap { try? JSONDecoder().decode(LabWebCopyState.self, from: $0) }
        let madeFromHidden = Set((state?.outputs ?? [:]).filter { $0.value.sources.contains { hidden($0.path) } }.keys)
        return all.filter { path in
            if madeFromHidden.contains(path) { return true }
            if path.hasPrefix("\(LabWebCopyRules.folder)/"), (path as NSString).lastPathComponent.hasPrefix(".") { return true }
            return hidden(path)
        }.sorted()
    }

    func prepare(session: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await LabWebCopyQueue.shared.enter()
        do {
            try await LabWebCopyRun(session: session, progress: progress).run()
            await LabWebCopyQueue.shared.leave()
        } catch {
            await LabWebCopyQueue.shared.leave()
            throw error
        }
    }
}

/// What a file was when it was used.
private struct LabWebCopyStamp: Codable, Equatable {
    var path: String
    var bytes: Int
    var modified: Double
}

private struct LabWebCopyState: Codable, Equatable {
    struct Output: Codable, Equatable {
        var sources: [LabWebCopyStamp]
        var recipe: String
        var bytes: Int
    }
    /// Reading a whole file to learn that it holds nothing is remembered.
    struct Look: Codable, Equatable {
        var stamp: LabWebCopyStamp
        var empty: Bool
    }
    var outputs: [String: Output] = [:]
    var looks: [String: Look] = [:]
}

private final class LabWebCopyRun {
    private struct Job {
        var path: String
        var video: LabWebCopyEncoder.Video
        var sound: URL?
        var seconds: Double
        var sources: [LabWebCopyStamp]
        var recipe: String
        /// Which device of which take, so that a failure leaves it out.
        var take: Int
        var device: Int
        var who: String
    }

    private let session: URL
    private let progress: @Sendable (Double) -> Void
    private let fm = FileManager.default
    private var state = LabWebCopyState()
    private var failures: [String] = []

    init(session: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.session = session
        self.progress = progress
    }

    private func url(_ path: String) -> URL { session.appendingPathComponent(path) }

    private func relative(_ file: URL) -> String {
        let base = session.standardizedFileURL.path + "/", full = file.standardizedFileURL.path
        return full.hasPrefix(base) ? String(full.dropFirst(base.count)) : file.lastPathComponent
    }

    private func existing(_ file: URL) -> String? { fm.fileExists(atPath: file.path) ? relative(file) : nil }

    private func stamp(_ file: URL) -> LabWebCopyStamp {
        let attributes = (try? fm.attributesOfItem(atPath: file.path)) ?? [:]
        return LabWebCopyStamp(path: relative(file), bytes: (attributes[.size] as? NSNumber)?.intValue ?? 0,
                           modified: (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }

    func run() async throws {
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: session.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw LabWebCopyError(failures: ["The session folder is not there."])
        }
        progress(0)
        let statePath = url("\(LabWebCopyRules.folder)/\(LabWebCopyRules.stateName)")
        if let data = try? Data(contentsOf: statePath), let saved = try? JSONDecoder().decode(LabWebCopyState.self, from: data) { state = saved }
        removeTemporaries()

        var (takes, jobs) = try await plan()

        let todo = jobs.filter { !isUpToDate($0) }
        let planned = Set(jobs.map(\.path))
        let stale = webFiles().filter { !planned.contains($0) }
        // While the copies change, nothing says the session is ready.
        if !todo.isEmpty || !stale.isEmpty { try? fm.removeItem(at: url(LabWebCopyRules.fileName)) }
        // A copy of a layer that is now hidden, or gone, must not go up with the folder.
        for path in stale { try? fm.removeItem(at: url(path)); state.outputs[path] = nil }

        if !jobs.isEmpty {
            try fm.createDirectory(at: url(LabWebCopyRules.folder), withIntermediateDirectories: true)
            if jobs.contains(where: { $0.video.kind == .camera }) {
                try fm.createDirectory(at: url(LabWebCopyRules.cameraFolder), withIntermediateDirectories: true)
            }
        }
        func weight(_ job: Job) -> Double { job.seconds * (job.video.kind == .screen ? 1 : 0.5) }
        let total = max(0.001, todo.reduce(0) { $0 + weight($1) })
        var done = 0.0
        var failed = Set<[Int]>()
        for job in todo {
            try Task.checkCancellation()
            let temporary = url(job.path).deletingLastPathComponent()
                .appendingPathComponent("\(LabWebCopyRules.temporaryPrefix)\(UUID().uuidString).mp4")
            do {
                let share = weight(job), before = done, report = progress
                try await LabWebCopyEncoder.encode(job.video, sound: job.sound, seconds: job.seconds, to: temporary) {
                    report((before + share * $0) / total)
                }
                try move(temporary, to: url(job.path))
                state.outputs[job.path] = .init(sources: job.sources, recipe: job.recipe, bytes: stamp(url(job.path)).bytes)
                saveState()
            } catch {
                try? fm.removeItem(at: temporary)
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                failures.append("\(job.who): \(error.localizedDescription).")
                failed.insert([job.take, job.device])
                try? fm.removeItem(at: url(job.path))
                state.outputs[job.path] = nil
            }
            done += weight(job)
        }
        try Task.checkCancellation()

        // A device that failed is left out, whole.
        for key in failed.sorted(by: { $0.lexicographicallyPrecedes($1) }).reversed() { takes[key[0]].devices.remove(at: key[1]) }
        try await makeThumbnail(takes)
        saveState()
        let manifest = LabWebCopyRules.manifest(takes: takes, notes: existing(url(ScreenroomNotesFile.fileName)))
        let data = try LabWebCopyRules.encode(manifest)
        if (try? Data(contentsOf: url(LabWebCopyRules.fileName))) != data {
            try data.write(to: url(LabWebCopyRules.fileName), options: .atomic)
        }
        progress(1)
        if !failures.isEmpty { throw LabWebCopyError(failures: failures) }
    }

    // MARK: Reading the session

    /// What `lab-web.json` will say, and the copies it needs.
    private func plan() async throws -> ([LabWebManifest.Take], [Job]) {
        let store = LabSessionStore(root: session.deletingLastPathComponent())
        let file = store.file(in: session.lastPathComponent)
        let names = try fm.contentsOfDirectory(atPath: session.path)
        let takeNames = LabTakeRules.takeNames(inFolderNames: names)
        var folderNames = LabTakeFiles.folderNames(for: file?.devices.map(\.name) ?? [])
        // Without `lab-session.json`, or for a device it does not list, the take's own folders and files name it.
        for takeName in takeNames {
            let take = LabTakeFiles.takeURL(name: takeName, in: session)
            var found = ((try? fm.contentsOfDirectory(atPath: LabTakeFiles.layersFolder(for: take).path)) ?? [])
                .filter(LabTakeRules.isDeviceFolder)
            for voice in (try? fm.contentsOfDirectory(atPath: LabTakeFiles.voicesFolder(for: take).path)) ?? [] {
                for suffix in [" mic.m4a", " sound.m4a"] where voice.hasSuffix(suffix) && file == nil {
                    found.append(String(voice.dropLast(suffix.count)))
                }
            }
            for name in found.sorted() where !folderNames.contains(name) { folderNames.append(name) }
        }
        let safe = LabWebCopyRules.safeNames(folderNames)
        let titles = SessionMetadata.load(in: session).names ?? [:]

        var takes: [LabWebManifest.Take] = []
        var jobs: [Job] = []
        for takeName in takeNames {
            try Task.checkCancellation()
            let take = LabTakeFiles.takeURL(name: takeName, in: session)
            let contents = LabTakeLoader.load(takeName: takeName, in: session, deviceFolders: folderNames)
            let view = file?.view(take: takeName) ?? LabTakeView()
            let events = LabEventStore.load(for: take)

            // The take's length: when Stop was pressed, or later if a file runs longer (the player's rule).
            var seconds = Double(events.last { $0.kind == .recordingStop }?.t ?? 0) / 1000
            let media = contents.devices.flatMap { [$0.screenFile, $0.cameraFile, $0.micFile, $0.soundFile] }.compactMap { $0 }
                + [contents.controlRoomVoice].compactMap { $0 }
            for url in media { seconds = max(seconds, await LabWebCopyEncoder.length(of: url) ?? 0) }

            func audio(_ file: URL?, who: String) async -> LabWebManifest.Audio? {
                guard let file else { return nil }
                guard let offset = await LabWebCopyEncoder.startOffset(of: file) else {
                    failures.append("\(who): \(file.lastPathComponent) cannot be read.")
                    return nil
                }
                return .init(path: relative(file), offset: offset)
            }

            var entry = LabWebManifest.Take(no: LabTakeRules.number(of: takeName) ?? 0, name: titles[takeName] ?? takeName, seconds: seconds,
                                            log: existing(LabTakeFiles.url(.eventsJSON, for: take)),
                                            transcript: existing(LabTakeFiles.transcriptURL(for: take)),
                                            controlRoom: await audio(contents.controlRoomVoice, who: "\(takeName), the control room"),
                                            devices: [])
            for (index, folderName) in folderNames.enumerated() {
                let tracks = contents.devices.first { $0.folderName == folderName }
                let who = "\(takeName), \(folderName)"
                var device = LabWebManifest.Device(name: folderName)
                device.mic = await audio(tracks?.micFile, who: who)
                var sound = tracks?.soundFile
                if let file = sound {
                    do { if try await isEmpty(file, LabWebCopyEncoder.isSilent) { sound = nil } }
                    catch is CancellationError { throw CancellationError() }
                    catch { failures.append("\(who): \(error.localizedDescription)."); sound = nil }
                }
                device.sound = await audio(sound, who: who)
                if device.sound == nil { sound = nil }   // one that cannot be read does not take the screen with it

                var data: [String: String] = [:]
                data["pointer"] = existing(LabTakeFiles.pointerURL(device: folderName, for: take))
                data["events"] = existing(LabTakeFiles.eventsURL(device: folderName, for: take))
                data["web"] = existing(LabTakeFiles.webURL(device: folderName, for: take))
                data["gaze"] = existing(LabTakeFiles.gazeURL(device: folderName, for: take))
                data["screens"] = existing(LabTakeFiles.screensURL(device: folderName, for: take))
                data["activity"] = existing(LabTakeFiles.activityURL(device: folderName, for: take))
                data["newbie"] = existing(LabTakeFiles.newbieURL(device: folderName, for: take))
                device.data = data
                device.tasks = LabSectionRun.load(from: LabTakeFiles.sectionsURL(device: folderName, for: take))?.spans(takeEnd: seconds)

                let layers = LabTakeFiles.layersFolder(device: folderName, for: take)
                let document = LayerStore.readFinal(in: layers)
                func job(_ source: URL, _ kind: LabWebCopyRules.Kind, path: String, sound: URL?, soundOffset: Double) {
                    let start = (kind == .screen ? document?.tracks.screen?.startOffset : document?.tracks.camera?.startOffset) ?? 0
                    jobs.append(Job(path: path, video: .init(url: source, kind: kind, startOffset: start), sound: sound, seconds: seconds,
                                    sources: [stamp(source)] + [sound].compactMap { $0.map(stamp) },
                                    recipe: "v\(LabWebCopyRules.recipe) \(LabWebCopyRules.rounded(seconds))s from \(start) sound \(soundOffset)",
                                    take: takes.count, device: entry.devices.count, who: who))
                }
                if let screen = tracks?.screenFile, !view.hideScreen.contains(folderName), seconds > 0 {
                    device.screen = LabWebCopyRules.screenPath(take: takeName, safeName: safe[index])
                    job(screen, .screen, path: device.screen!, sound: sound, soundOffset: device.sound?.offset ?? 0)
                    // It is inside the screen's copy now; listed as well, a page would play it twice.
                    device.sound = nil
                }
                if let camera = tracks?.cameraFile, !view.hideCamera, seconds > 0 {
                    var blank = false
                    do { blank = try await isEmpty(camera, LabWebCopyEncoder.isBlank) }
                    catch is CancellationError { throw CancellationError() }
                    catch {}   // the copy itself says what is wrong with it
                    if !blank {
                        device.camera = LabWebCopyRules.cameraPath(take: takeName, safeName: safe[index])
                        job(camera, .camera, path: device.camera!, sound: nil, soundOffset: 0)
                    }
                }
                if !device.isEmpty { entry.devices.append(device) }
            }
            takes.append(entry)
        }
        return (takes, jobs)
    }

    private func isEmpty(_ file: URL, _ look: (URL) async throws -> Bool) async throws -> Bool {
        let now = stamp(file)
        if let known = state.looks[now.path], known.stamp == now { return known.empty }
        let empty = try await look(file)
        state.looks[now.path] = .init(stamp: now, empty: empty)
        return empty
    }

    // MARK: Files

    private func isUpToDate(_ job: Job) -> Bool {
        guard let made = state.outputs[job.path], made.sources == job.sources, made.recipe == job.recipe,
              fm.fileExists(atPath: url(job.path).path) else { return false }
        return stamp(url(job.path)).bytes == made.bytes
    }

    /// The copies in `web/` now.
    private func webFiles() -> [String] {
        [LabWebCopyRules.folder, LabWebCopyRules.cameraFolder].flatMap { folder in
            ((try? fm.contentsOfDirectory(atPath: url(folder).path)) ?? [])
                .filter { $0.hasSuffix(".mp4") && !$0.hasPrefix(".") }.map { "\(folder)/\($0)" }
        }
    }

    /// Left by a run that was killed. AVAssetWriter adds its own scratch file beside the one it writes.
    private func removeTemporaries() {
        for folder in [LabWebCopyRules.folder, LabWebCopyRules.cameraFolder] {
            for name in (try? fm.contentsOfDirectory(atPath: url(folder).path)) ?? [] where name.hasPrefix(LabWebCopyRules.temporaryPrefix) {
                try? fm.removeItem(at: url("\(folder)/\(name)"))
            }
        }
    }

    private func move(_ from: URL, to: URL) throws {
        guard rename(from.path, to.path) == 0 else { throw LabWebCopyEncoder.Failure("the finished copy could not be put in place") }
    }

    private func saveState() {
        guard !state.outputs.isEmpty || !state.looks.isEmpty, let data = try? JSONEncoder().encode(state) else { return }
        try? fm.createDirectory(at: url(LabWebCopyRules.folder), withIntermediateDirectories: true)
        try? data.write(to: url("\(LabWebCopyRules.folder)/\(LabWebCopyRules.stateName)"), options: .atomic)
    }

    // MARK: Thumbnail

    /// A frame of the first screen, a second after its first picture. Made again when that copy was.
    private func makeThumbnail(_ takes: [LabWebManifest.Take]) async throws {
        let out = url(LabWebCopyRules.thumbnailName)
        let first = takes.sorted { $0.no < $1.no }.lazy.flatMap { take in take.devices.compactMap { d in d.screen.map { (take, $0) } } }.first
        guard let (_, screen) = first, let made = state.outputs[screen] else {
            // Only one this made is taken away (a screen hidden since).
            if state.outputs[LabWebCopyRules.thumbnailName] != nil { try? fm.removeItem(at: out); state.outputs[LabWebCopyRules.thumbnailName] = nil }
            return
        }
        let recipe = "\(screen) \(made.recipe)"
        if let old = state.outputs[LabWebCopyRules.thumbnailName], old.sources == made.sources, old.recipe == recipe,
           fm.fileExists(atPath: out.path) { return }

        let asset = AVURLAsset(url: url(screen))
        let length = (try? await asset.load(.duration).seconds) ?? 0
        var begins = 0.0
        if let source = made.sources.first {
            let layer = AVURLAsset(url: url(source.path))
            if let track = try? await layer.loadTracks(withMediaType: .video).first { begins = await LabVideoStart.firstPicture(of: track, in: layer).seconds }
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let at = CMTime(seconds: max(0, min(begins + 1, length - 0.1)), preferredTimescale: 600)
        do {
            let image = try await generator.image(at: at).image
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw LabWebCopyEncoder.Failure("it could not be written")
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw LabWebCopyEncoder.Failure("it could not be written") }
            try (data as Data).write(to: out, options: .atomic)
            state.outputs[LabWebCopyRules.thumbnailName] = .init(sources: made.sources, recipe: recipe, bytes: data.length)
        } catch {
            if error is CancellationError { throw error }
            failures.append("The thumbnail: \(error.localizedDescription).")
        }
    }
}

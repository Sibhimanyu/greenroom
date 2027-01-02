//
//  LabCrashRecovery.swift
//
//  The launch-time pass that finishes a Lab take the app never got to end (docs/specs/lab.md R26), the Lab
//  counterpart of `CrashRecovery` (App/Recording/CrashRecovery.swift). That one looks for takes by their MP4, walks
//  the recordings folder it hardcodes (`~/Documents/Greenroom`) and knows one layers folder per take; a Lab take has
//  no MP4, keeps its layers in a folder per device and has an event log, so Lab cannot call it. This reuses its parts
//  instead: `TakeMarkerStore`, `CrashRecoveryRules.isOwnedByLiveProcess`, `LayerRecovery.document`,
//  `VoiceRecovery.entries`, `CrashRecovery.readableSeconds`; the decisions are `LabRecoveryRules`.
//
//  It never removes or rewrites a video, a layer file or a voice file: they were written in fragments and play as
//  they are. It writes the finals (`T.lab.json`, each device's `layers.json`, `voices.json`) and removes the marker.
//
import AVFoundation
import Foundation

enum LabCrashRecovery {
    /// Walks every session folder under `root` (default: Lab's own). Returns the takes it recovered.
    @discardableResult
    static func run(root: URL = LabIdentity.recordingsDirectory(), log: @escaping (String) -> Void = { _ in }) async -> [URL] {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles]) else { return [] }
        var recovered: [URL] = []
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            guard fm.fileExists(atPath: folder.appendingPathComponent(LabSessionRules.sessionFileName).path) else { continue }
            recovered += await recover(folder: folder, log: log)
        }
        return recovered
    }

    static func recover(folder: URL, log: (String) -> Void) async -> [URL] {
        let fm = FileManager.default
        let marker = TakeMarkerStore.read(in: folder)
        let owned = marker.map {
            CrashRecoveryRules.isOwnedByLiveProcess(markerPID: $0.pid, selfPID: getpid(), startedAt: $0.startedAt,
                                                    isRunning: { kill($0, 0) == 0 }, processStart: CrashRecovery.processStart)
        } ?? false
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var recovered: [URL] = []
        for takeName in LabTakeRules.takeNames(inFolderNames: names) {
            let take = LabTakeFiles.takeURL(name: takeName, in: folder)
            var facts = LabRecoveryFacts()
            facts.hasMarker = marker?.file == LabConsoleRules.markerFileName(takeName: takeName)
            facts.markerOwnerRuns = facts.hasMarker && owned
            facts.eventsLines = fm.fileExists(atPath: LabTakeFiles.url(.eventsLines, for: take).path)
            facts.eventsFinal = fm.fileExists(atPath: LabTakeFiles.url(.eventsJSON, for: take).path)
            let layersFolder = LabTakeFiles.layersFolder(for: take)
            let deviceFolders = ((try? fm.contentsOfDirectory(atPath: layersFolder.path)) ?? [])
                .filter(LabTakeRules.isDeviceFolder).sorted()
            facts.deviceLayersToRebuild = deviceFolders.filter {
                let dir = layersFolder.appendingPathComponent($0)
                return fm.fileExists(atPath: dir.appendingPathComponent(LayerStore.liveName).path)
                    && !fm.fileExists(atPath: dir.appendingPathComponent(LayerStore.documentName).path)
            }
            let voicesFolder = LabTakeFiles.voicesFolder(for: take)
            let voiceNames = ((try? fm.contentsOfDirectory(atPath: voicesFolder.path)) ?? []).filter { $0.hasSuffix(".m4a") }.sorted()
            facts.voiceFiles = !voiceNames.isEmpty
            facts.voicesList = fm.fileExists(atPath: VoiceStore.listURL(in: voicesFolder).path)
            facts.pointerToFinish = LabTakeRules.pointerDevicesToFinish(takeName: takeName, inFolderNames: names)
            facts.webToFinish = LabTakeRules.devicesToFinish("web", takeName: takeName, inFolderNames: names)
            facts.activityToFinish = LabTakeRules.devicesToFinish("activity", takeName: takeName, inFolderNames: names)
            let steps = LabRecoveryRules.steps(facts)
            guard !steps.isEmpty else { continue }

            var longest: Double?
            for step in steps {
                switch step {
                case .finishEvents: LabEventStore.finish([], for: take)
                case .rebuildLayers(let device):
                    let seconds = await rebuildLayers(of: take, folder: layersFolder.appendingPathComponent(device), device: device, log: log)
                    if let seconds { longest = max(longest ?? 0, seconds) }
                case .rebuildVoices: await rebuildVoices(in: voicesFolder, names: voiceNames)
                case .finishPointer(let device): LabPointerStore.finish(nil, device: device, for: take)
                case .finishWeb(let device): LabWebStore.finish(device: device, for: take, activity: false)
                case .finishActivity(let device): LabWebStore.finish(device: device, for: take, activity: true)
                }
            }
            var metadata = SessionMetadata.load(in: folder)
            var marks = metadata.recovered ?? [:]
            marks["\(takeName).mp4"] = Date()
            metadata.recovered = marks
            metadata.save(in: folder)
            log(CrashRecoveryRules.logSentence(take: takeName, seconds: longest))
            recovered.append(take)
        }
        if marker != nil, !owned { TakeMarkerStore.remove(in: folder) }
        return recovered
    }

    /// `CrashRecovery.rebuildLayers` for one device's folder (that function is private). Returns the longest readable seconds.
    private static func rebuildLayers(of take: URL, folder: URL, device: String, log: (String) -> Void) async -> Double? {
        let lines = LayerStore.readLines(folder.appendingPathComponent(LayerStore.liveName))
        var files: [LayerFileFact] = []
        for name in [LayerStore.screenName, LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName]
        where FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            files.append(LayerFileFact(name: name, seconds: await CrashRecovery.readableSeconds(folder.appendingPathComponent(name))))
        }
        var canvas: LayerSize?, rate: Int?
        if LayerRecovery.split(lines).canvas == nil {
            let probe = files.first { $0.name != LayerStore.maskName && $0.seconds != nil }
            if let probe, let track = try? await AVURLAsset(url: folder.appendingPathComponent(probe.name)).loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize), let fps = try? await track.load(.nominalFrameRate) {
                canvas = LayerSize(size)
                rate = fps > 0 ? Int(fps.rounded()) : nil
            }
        }
        guard let doc = LayerRecovery.document(take: "\(take.deletingPathExtension().lastPathComponent) \u{00B7} \(device)", lines: lines,
                                               files: files, fallbackCanvas: canvas, fallbackFrameRate: rate) else {
            log("The layers' layout of \(device) could not be rebuilt; its live file is kept.")
            return nil
        }
        if !LayerStore.writeFinal(doc, in: folder) { log("The layers' layout file of \(device) could not be saved; the live file is kept.") }
        return files.compactMap(\.seconds).max()
    }

    private static func rebuildVoices(in folder: URL, names: [String]) async {
        var files: [VoiceFileFact] = []
        for name in names { files.append(VoiceFileFact(file: name, seconds: await CrashRecovery.readableSeconds(folder.appendingPathComponent(name)))) }
        let entries = VoiceRecovery.entries(files: files, existing: [])
        if !entries.isEmpty { VoiceStore.save(entries, in: folder) }
    }
}

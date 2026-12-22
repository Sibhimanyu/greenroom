//
//  CrashRecovery.swift
//  Greenroom
//
//  The launch-time pass that finishes a take the app never got to end (docs/specs/crash-safe-recording.md
//  R5 to R11). The decisions are in `CrashRecoveryRules`, `LayerRecovery` and `VoiceRecovery`; this file only
//  looks at the disk, asks AVFoundation whether each file reads, and writes the finals. It never removes or
//  rewrites a video, a layer file or a voice file: those were written in fragments and play as they are.
//

import AVFoundation
import Foundation

enum CrashRecovery {
    /// Walks every session folder under `root`. Returns the takes it recovered.
    @discardableResult
    static func run(root: URL = SessionFolders.recordingsDirectory, log: @escaping (String) -> Void) async -> [URL] {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles]) else { return [] }
        var recovered: [URL] = []
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            recovered += await recover(folder: folder, log: log)
        }
        return recovered
    }

    static func recover(folder: URL, log: (String) -> Void) async -> [URL] {
        let fm = FileManager.default
        let marker = TakeMarkerStore.read(in: folder)
        let owned = marker.map {
            CrashRecoveryRules.isOwnedByLiveProcess(markerPID: $0.pid, selfPID: getpid(), startedAt: $0.startedAt,
                                                    isRunning: { kill($0, 0) == 0 }, processStart: processStart)
        } ?? false
        let names = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        let takes = names.filter {
            $0.lowercased().hasSuffix(".mp4") && !$0.hasPrefix(SessionClipExporter.clipPrefix) && !$0.hasPrefix("Replay ")
        }
        var recovered: [URL] = []
        var lastSeconds: Double?
        for name in takes {
            let take = folder.appendingPathComponent(name)
            var facts = RecoveryFacts()
            facts.hasMarker = marker?.file == name
            facts.markerOwnerRuns = facts.hasMarker && owned
            facts.chatLines = fm.fileExists(atPath: TakeFiles.url(.chatLines, for: take).path)
            facts.chatFinal = fm.fileExists(atPath: TakeFiles.url(.chatJSON, for: take).path)
            let layersFolder = LayerStore.folder(for: take)
            facts.layersLive = fm.fileExists(atPath: layersFolder.appendingPathComponent(LayerStore.liveName).path)
            facts.layersFinal = fm.fileExists(atPath: layersFolder.appendingPathComponent(LayerStore.documentName).path)
            let voicesFolder = VoiceStore.folder(for: take)
            let voiceNames = ((try? fm.contentsOfDirectory(atPath: voicesFolder.path)) ?? []).filter { $0.hasSuffix(".m4a") }.sorted()
            facts.voiceFiles = !voiceNames.isEmpty
            facts.voicesList = fm.fileExists(atPath: VoiceStore.listURL(in: voicesFolder).path)
            facts.layoutLines = fm.fileExists(atPath: TakeFiles.url(.layoutLines, for: take).path)
            facts.layoutFinal = fm.fileExists(atPath: TakeFiles.url(.layoutJSON, for: take).path)
            facts.reactionsLines = fm.fileExists(atPath: TakeFiles.url(.reactionsLines, for: take).path)
            facts.reactionsFinal = fm.fileExists(atPath: TakeFiles.url(.reactionsJSON, for: take).path)
            facts.questionsLines = fm.fileExists(atPath: TakeFiles.url(.questionsLines, for: take).path)
            facts.questionsFinal = fm.fileExists(atPath: TakeFiles.url(.questionsJSON, for: take).path)
            let steps = TakeRecoveryPlan.steps(facts)
            guard !steps.isEmpty else { continue }

            let seconds = await readableSeconds(take)
            lastSeconds = seconds
            for step in steps {
                switch step {
                case .finishChat: ChatLogStore.finish([], for: take)                       // R8
                case .adoptPendingClips: SessionClipStore.adoptPending(in: folder, as: take) // R8
                case .rebuildLayers: await rebuildLayers(of: take, seconds: seconds, folder: layersFolder, log: log) // R6
                case .rebuildVoices: await rebuildVoices(in: voicesFolder, names: voiceNames)      // R7
                case .finishLayout: ProgramLayoutStore.finish(nil, for: take)              // R8: the overlays' timeline
                case .finishReactions: ReactionLogStore.finish([], for: take)              // R8: the reactions log
                case .finishQuestions: QuestionLogStore.finish([], for: take)              // the question log
                }
            }

            // R9: marked in the session's metadata and in the log.
            var metadata = SessionMetadata.load(in: folder)
            var marks = metadata.recovered ?? [:]
            marks[name] = Date()
            metadata.recovered = marks
            metadata.save(in: folder)
            log(CrashRecoveryRules.logSentence(take: name, seconds: seconds))
            recovered.append(take)
        }
        // The ledger of the crashed session: what the service was never told is sent now (live-truth A).
        await LedgerRecovery.run(folder: folder, takeEndMs: lastSeconds.map { Int(($0 * 1000).rounded()) }, log: log)
        // The marker goes once its take is handled, or when it names a take that never wrote a file.
        if marker != nil, !owned { TakeMarkerStore.remove(in: folder) }
        return recovered
    }

    /// When a running process started, from the kernel; nil when it cannot be asked.
    static func processStart(_ pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let at = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(at.tv_sec) + Double(at.tv_usec) / 1_000_000)
    }

    // MARK: Looking at files

    /// The seconds AVFoundation can play from a file, nil when it cannot be read.
    static func readableSeconds(_ url: URL) async -> Double? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.isNumeric else { return nil }
        let seconds = duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    private static func rebuildLayers(of take: URL, seconds: Double?, folder: URL, log: (String) -> Void) async {
        let lines = LayerStore.readLines(folder.appendingPathComponent(LayerStore.liveName))
        var files: [LayerFileFact] = []
        for name in [LayerStore.screenName, LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName,
                     LayerStore.camera2AlphaName, LayerStore.camera2Name, LayerStore.mask2Name]
        where FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            files.append(LayerFileFact(name: name, seconds: await readableSeconds(folder.appendingPathComponent(name))))
        }
        // R148.7: a meeting take's people and share, whatever the live file says about them.
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            .filter { LayerRecovery.personID(file: $0) != nil || $0 == MeetingLayerEvents.shareFile }
        for name in others {
            let url = folder.appendingPathComponent(name)
            var size: LayerSize?
            if let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
               let natural = try? await track.load(.naturalSize) { size = LayerSize(natural) }
            files.append(LayerFileFact(name: name, seconds: await readableSeconds(url), size: size))
        }
        // A take from before the live file had a header: the screen file knows the canvas.
        var canvas: LayerSize?, rate: Int?
        if LayerRecovery.split(lines).canvas == nil {
            let probe = files.first { $0.name != LayerStore.maskName && $0.name != LayerStore.mask2Name && $0.seconds != nil
                && LayerRecovery.personID(file: $0.name) == nil && $0.name != MeetingLayerEvents.shareFile }
            if let probe, let track = try? await AVURLAsset(url: folder.appendingPathComponent(probe.name)).loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize), let fps = try? await track.load(.nominalFrameRate) {
                canvas = LayerSize(size)
                rate = fps > 0 ? Int(fps.rounded()) : nil
            }
        }
        guard let doc = LayerRecovery.document(take: take.lastPathComponent, lines: lines, files: files,
                                               fallbackCanvas: canvas, fallbackFrameRate: rate,
                                               takeSeconds: seconds) else {
            log("The layers' layout of \(take.lastPathComponent) could not be rebuilt; its live file is kept.")
            return
        }
        // `writeFinal` removes `layers.jsonl` only once `layers.json` is written.
        if !LayerStore.writeFinal(doc, in: folder) { log("The layers' layout file could not be saved; the live file is kept.") }
    }

    private static func rebuildVoices(in folder: URL, names: [String]) async {
        var files: [VoiceFileFact] = []
        for name in names { files.append(VoiceFileFact(file: name, seconds: await readableSeconds(folder.appendingPathComponent(name)))) }
        let entries = VoiceRecovery.entries(files: files, existing: [], live: VoiceStore.loadLive(in: folder))
        if !entries.isEmpty, VoiceStore.save(entries, in: folder) { VoiceStore.removeLive(in: folder) }
    }
}

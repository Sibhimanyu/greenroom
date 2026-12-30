//
//  ExportRules.swift
//  Greenroom
//
//  The pure decisions behind a safe export (Foundation and CoreGraphics only, Tests/ExportSafetyTests.swift): which files an
//  edit reads (EX3), why an edit cannot be rendered as saved (EX5), and the sentences for both.
//
//  Spec: editor-redesign "Export safety" EX3, EX5
//
import Foundation

/// Why nothing is rendered. Each is one plain sentence the person reads.
enum ExportProblem: LocalizedError, Equatable {
    case outputIsInput
    case takeUnreadable(String)
    case missingJoin(String)
    case missingMusic(String)
    case missingVoice(String)
    /// An edit needs the take's editing files (layers) and one is gone. `file` is nil when none are left to name.
    case missingLayer(file: String?, need: String)
    case nothingLeft

    var errorDescription: String? {
        switch self {
        case .outputIsInput: return "Choose another name. That file is part of this video."
        case .takeUnreadable(let name): return "The recording \(name) cannot be read."
        case .missingJoin(let name): return "The joined take \(name) is missing."
        case .missingMusic(let name): return "The music file \(name) is missing."
        case .missingVoice(let name): return "The voice file \(name) is missing."
        case .missingLayer(let file?, let need): return "The editing file \(file) is missing. \(need) needs it."
        case .missingLayer(nil, let need): return "This take's editing files are gone. \(need) needs them."
        case .nothingLeft: return "Everything is cut away. There is nothing to export."
        }
    }
}

enum ExportRules {
    // MARK: EX3: never write over a file the edit reads

    /// True when writing `output` would write over one of `inputs`: the same path, the same file under another name (a symlink,
    /// a hard link, another letter case), or a file inside one of `inputs` that is a folder.
    static func isInput(_ output: URL, of inputs: [URL], fileManager fm: FileManager = .default) -> Bool {
        let path = output.resolvingSymlinksInPath().standardizedFileURL.path
        let identity = fileIdentity(output)
        for input in inputs {
            let other = input.resolvingSymlinksInPath().standardizedFileURL.path
            if path == other { return true }
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: other, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                // Anything that is already in a layers or voices folder, by whatever name it is reached.
                guard let identity, let walker = fm.enumerator(at: URL(fileURLWithPath: other), includingPropertiesForKeys: nil) else {
                    continue
                }
                for case let file as URL in walker where fileIdentity(file)?.isEqual(identity) == true { return true }
            } else if let identity, fileIdentity(input)?.isEqual(identity) == true {
                return true
            }
        }
        return false
    }

    private static func fileIdentity(_ url: URL) -> NSObject? {
        var fresh = url.resolvingSymlinksInPath()
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }

    /// Every file and folder an edit of `take` reads: the take, the joined takes, the music, and each take's voices, layers and chat pictures.
    static func inputs(take: URL, edit: TakeEditDocument) -> [URL] {
        let takes = [take] + edit.joins.map { URL(fileURLWithPath: $0.path) }
        var list = takes
        for url in takes { list += [TakeFiles.voicesFolder(for: url), TakeFiles.layersFolder(for: url), TakeFiles.chatFolder(for: url)] }
        if let music = edit.music { list.append(URL(fileURLWithPath: music.path)) }
        return list
    }

    // MARK: EX5: what an edit cannot do without

    /// What in the arrangement can only be drawn from the take's layers, as the words the sentences use; empty: nothing does.
    static func layerNeeds(_ arrangement: TakeArrangement) -> [String] {
        var needs: [String] = []
        func add(_ word: String) { if !needs.contains(word) { needs.append(word) } }
        for edit in arrangement.edits.edits where edit.enabled {
            switch edit.kind {
            case .blurRegion: add("The blur")
            case .screenZoom: add("The screen zoom")
            case .cameraPlacement: add(edit.target == .screen ? "The screen move" : "The camera move")
            case .followPerson: add("Follow person")
            case .hideCamera: add("Hiding the camera")
            case .boxPlacement: add("The box move")
            case .hideBox: add("Hiding a box")
            case .showInBox: add("Showing someone else")
            case .leaveOut: add("Leaving people out")
            }
        }
        if arrangement.look != nil { add("The camera background") }
        // A blur hides something: it is the one to name first.
        return needs.sorted { $0 == "The blur" && $1 != "The blur" }
    }

    /// The voice files a render would use that are not there. A voice that is muted, or that starts muted and was never turned
    /// on, is not needed, and neither is any voice when separate voices are switched off.
    static func missingVoices(listed: [VoiceEntry], saved: VoiceMixSettings?, exists: (VoiceEntry) -> Bool) -> [String] {
        guard saved?.useSeparate ?? true else { return [] }
        return listed.filter { entry in
            guard !exists(entry), !VoiceLaneOrder.isDoubled(entry, among: listed) else { return false }
            if let lane = saved?.lanes[entry.file] { return !lane.mute }
            return !VoiceLaneOrder.startsMuted(entry)
        }.map(\.file)
    }
}

//
//  LabTakeLoader.swift
//
//  Reads a recorded take back from the session folder for the player (docs/specs/lab.md R30): which devices have a
//  screen and a camera layer (each device's `layers.json`, through Greenroom's own `TakeLayerManifest`), which voice
//  files there are (`VoiceStore`, `LabTakeFiles` names), the event log and the take's notes.
//
import Foundation

enum LabTakeLoader {
    /// The playable tracks of `takeName` in `session`. `deviceFolders`: the device names in file names, in session order.
    static func load(takeName: String, in session: URL, deviceFolders: [String], fileManager fm: FileManager = .default) -> LabTakeContents {
        let take = LabTakeFiles.takeURL(name: takeName, in: session)
        let voices = LabTakeFiles.voicesFolder(for: take)
        var devices: [LabTakeContents.DeviceTracks] = []
        for folderName in deviceFolders {
            let dir = LabTakeFiles.layersFolder(device: folderName, for: take)
            let sound = voices.appendingPathComponent(LabTakeFiles.soundVoiceFile(device: folderName))
            guard fm.fileExists(atPath: dir.path) || fm.fileExists(atPath: voices.appendingPathComponent(LabTakeFiles.micVoiceFile(device: folderName)).path)
                    || fm.fileExists(atPath: sound.path)
            else { continue }
            let manifest = TakeLayerManifest(document: LayerStore.readFinal(in: dir),
                                             fileExists: { fm.fileExists(atPath: dir.appendingPathComponent($0).path) })
            func playable(_ kind: TakeLayerKind, fallback: String) -> URL? {
                if let entry = manifest.entry(kind) {
                    // A short file plays as far as it goes: its recording was cut off, not lost.
                    return entry.status == .ok || entry.status == .short ? dir.appendingPathComponent(entry.file) : nil
                }
                // No layers.json (a take that never closed and was not recovered): the file itself, if it reads.
                let url = dir.appendingPathComponent(fallback)
                return fm.fileExists(atPath: url.path) ? url : nil
            }
            var camera = playable(.camera1, fallback: LayerStore.cameraAlphaName)
            if camera == nil, manifest.entry(.camera1) == nil, fm.fileExists(atPath: dir.appendingPathComponent(LayerStore.cameraName).path) {
                camera = dir.appendingPathComponent(LayerStore.cameraName)
            }
            let mic = voices.appendingPathComponent(LabTakeFiles.micVoiceFile(device: folderName))
            devices.append(LabTakeContents.DeviceTracks(folderName: folderName, screenFile: playable(.screen, fallback: LayerStore.screenName),
                                                        cameraFile: camera, micFile: fm.fileExists(atPath: mic.path) ? mic : nil,
                                                        soundFile: fm.fileExists(atPath: sound.path) ? sound : nil))
        }
        let control = voices.appendingPathComponent(LabTakeFiles.controlRoomVoiceFile)
        return LabTakeContents(name: takeName, devices: devices, controlRoomVoice: fm.fileExists(atPath: control.path) ? control : nil)
    }
}

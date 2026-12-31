//
//  RoomSessionsClips.swift
//  Greenroom Rooms
//
//  When clips are cut (a recording saved, Recordings or a recording opened) and what a clip's menu does.
//

import AppKit
import Combine

extension RoomSessionsReader {

    /// Called once. The reader exists only with the rooms interface, so the other one makes no clips.
    func followClips(pages: AnyPublisher<RoomsPage, Never>, in bag: inout Set<AnyCancellable>) {
        guard RoomsSurface.isOn else { return }
        clips.busy = { [weak coordinator] in coordinator.map { $0.isRecording || $0.isSavingRecording } ?? true }
        clips.log = { [weak coordinator] in coordinator?.log($0) }
        clips.changed = { [weak self] in
            self?.forgetRows()
            self?.store.changed()
        }
        coordinator.$isRecording.removeDuplicates().filter { $0 }
            .sink { [weak self] _ in self?.clips.pause() }
            .store(in: &bag)
        // Stopped and saved: the list is read again, shown or not, and what was marked is made.
        coordinator.$isRecording.removeDuplicates().dropFirst()
            .merge(with: coordinator.$isSavingRecording.removeDuplicates().dropFirst())
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.clips.busy() else { return }
                self.refresh()
            }
            .store(in: &bag)
        pages.removeDuplicates().filter { $0 == .recordings }
            .sink { [weak self] _ in self?.clips.forgetFailures() }
            .store(in: &bag)
    }

    func fillClips(_ a: inout RoomActions) {
        a.showClip = { [weak self] recording, clip in
            guard let video = self?.clipVideo(recording, clip) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([video])
        }
        a.saveClipCopy = { [weak self] recording, clip in
            guard let self, let video = self.clipVideo(recording, clip) else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = video.lastPathComponent
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let target = panel.url, target != video else { return }
            Task { [weak self] in
                do {
                    try await Task.detached(priority: .userInitiated) { try RoomSessions.saveCopy(video, to: target) }.value
                } catch { self?.store.say("That copy could not be saved.") }
            }
        }
        a.deleteClip = { [weak self] recording, clip in
            if let self, RoomHeld.isHeld(recording) {
                guard let video = self.clipVideo(recording, clip) else { return }
                return self.store.ask(RoomHeld.deleteVideoQuestion(video.deletingPathExtension().lastPathComponent)) { [weak self] in
                    do { try FileManager.default.trashItem(at: video, resultingItemURL: nil) }
                    catch { self?.store.say("That video could not be moved to the Trash.") }
                    self?.refresh()
                }
            }
            guard let self, let found = self.find(recording),
                  let row = RoomClipFiles.rows(of: found.file).first(where: { $0.id == clip }) else { return }
            self.store.ask(RoomAskFirst.deleteClip(at: row.at, made: row.file != nil)) { [weak self] in
                do {
                    try RoomClipFiles.delete(clip, of: found.file) {
                        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
                    }
                } catch { self?.store.say("That clip could not be moved to the Trash.") }
                self?.forgetRows()
                self?.store.changed()
            }
        }
    }

    private func clipVideo(_ recording: String, _ clip: String) -> URL? {
        if RoomHeld.isHeld(recording) { return list.held(recording)?.videos.first { $0.path == clip } }
        guard let found = find(recording), let mark = RoomClipFiles.clip(clip, of: found.file),
              SessionClipExporter.isExported(mark, from: found.file) else { return nil }
        return RoomClipFiles.file(mark, of: found.file)
    }
}

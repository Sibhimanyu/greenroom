//
//  ShareController+Sections.swift
//  Greenroom
//
//  Section clips (docs/specs/sections.md SC18, SC19). After a `part` share, and on every library refresh, this Mac asks the service which
//  clips are wanted for the sessions it owns (or may edit), cuts each from the take with `SectionClipper` and sends it as an Activity job
//  ("Preparing Asha's part"). A clip is stale when its section moved: the service lists it as wanted again and a new one is made.
//
import Foundation

extension ShareController {

    /// The Mac's own library session id for a folder: the share record's, else a row this Mac added.
    func sessionID(forFolder path: String) -> String? {
        if let id = record(for: path)?.sessionID { return id }
        let key = URL(fileURLWithPath: path).lastPathComponent
        return LibraryClient.shared.rows.first { $0.mine && $0.localKey == key }?.id
    }

    /// Asks for wanted clips of every session of this Mac and queues the ones it can cut. Quiet when signed out, offline or nothing is wanted.
    func pollSectionClips() async {
        guard AccountStore.shared.isSignedIn else { return }
        for r in records where AccountRules.visible(owner: r.ownerID, current: AccountStore.shared.owner?.id) {
            guard AccountStore.shared.owner != nil else { return }
            guard let sid = r.sessionID, FileManager.default.fileExists(atPath: r.folderPath),
                  !holdsDirectWrites(folder: r.folderPath) else { continue }
            guard let wanted = try? await carrier.wantedClips(sessionID: sid), !wanted.isEmpty else { continue }
            let active = Set(clipTasks.keys)
            for want in SectionClipRules.toMake(wanted, active: active, folder: r.folderPath) { startClip(want, sessionID: sid, folder: r.folderPath) }
        }
    }

    func startClip(_ want: SectionClipRules.Want, sessionID: String, folder: String) {
        let id = SectionClipRules.jobID(folder: folder, sectionID: want.sectionID)
        guard !JobCenter.shared.isActive(id) else { return }
        var item = JobItem(id: id, kind: .sectionClip, title: SectionClipRules.jobTitle(want.name), state: .queued)
        item.sessionPath = folder
        var controls = JobCenter.Controls()
        controls.cancel = { [weak self] in self?.clipTasks[id]?.1.cancel(); self?.clipTasks[id]?.0.cancel(); if self?.clipTasks[id] == nil { JobCenter.shared.remove(id) } }
        controls.retry = { [weak self] in self?.startClip(want, sessionID: sessionID, folder: folder) }
        controls.start = { [weak self] in self?.runClip(want, sessionID: sessionID, folder: folder) }
        JobCenter.shared.add(item, controls: controls)
    }

    private func runClip(_ want: SectionClipRules.Want, sessionID: String, folder: String) {
        let id = SectionClipRules.jobID(folder: folder, sectionID: want.sectionID)
        let ctl = TransferControl()
        let clipper = SectionClipper(client: client, service: carrier)
        let asker = AccountStore.shared.owner?.id
        let task = Task { [weak self] in
            defer { Task { @MainActor in self?.clipTasks[id] = nil } }
            do {
                guard let source = SectionClipper.takeVideo(in: URL(fileURLWithPath: folder), takeNo: want.takeNo) else {
                    throw ShareProblem.other("This Mac does not have the recording of this section.")
                }
                try await clipper.send(want, sessionID: sessionID, source: source, control: ctl) { done, total in
                    Task { @MainActor in JobCenter.shared.update(id, progress: total > 0 ? Double(done) / Double(total) : 0, bytesDone: done, bytesTotal: total) }
                }
                await MainActor.run { JobCenter.shared.finish(id, note: "They can watch it on the web.") }
            } catch is CancellationError {
                await MainActor.run { JobCenter.shared.remove(id) }
            } catch {
                let problem = ShareProblemRules.map(error: error)
                await MainActor.run {
                    if ShareConnectRules.interruptedByConnection(problem) {
                        // WorkDrive ran out (or is not connected): ask for it, then make the clip again by itself (CM21).
                        self?.clipsWaiting.append((want, sessionID, folder, asker))
                        self?.note(problem, askToast: "Connect WorkDrive to finish preparing \u{201C}\(want.name)\u{201D}. It carries on when you do.")
                    }
                    JobCenter.shared.fail(id, reason: problem.message, network: problem == .noNetwork)
                }
            }
        }
        clipTasks[id] = (task, ctl)
    }
}

//
//  EditorViewModel+Sections.swift
//  Greenroom
//
//  The editor's side of Sections (docs/specs/sections.md SC10). The lane shows the open take's sections: the ledger mirror in the session folder
//  (or the service's own list when this Mac can reach it) with this Mac's edits folded over it. Every change (rename, move an edge, assign,
//  add at the playhead, remove) is kept in `sections.edits.json` at once, so the lane answers straight away and nothing is lost offline, then
//  sent through the library route (`CarrierClient.sectionsCall`). These are edits to the SESSION, not to the video: they are not in undo.
//
import Combine
import Foundation

extension EditorViewModel {

    var sectionFolder: URL? { sourceURL?.deletingLastPathComponent() }

    /// The open take's number in its session: the service's number for the file (kept in `session.json` when it answered the `rec.start`),
    /// else its place when the takes are ordered by when they were recorded.
    var openTakeNo: Int {
        let takes = sessionSources.filter { $0.kind == .take }.sorted { $0.date < $1.date }
        guard let url = sourceURL else { return 1 }
        let mapping = SessionMetadata.load(in: url.deletingLastPathComponent()).takes ?? []
        return LiveTruthRules.openTakeNo(mapping: mapping, open: url.lastPathComponent, takesByDate: takes.map { $0.url.lastPathComponent })
    }

    private var takeEndMsForSections: Int { Int((duration * 1000).rounded()) }

    /// Reads the sections (disk first, so the lane is there at once), then asks the service for its list and sends what is waiting.
    func loadSections() {
        guard let folder = sectionFolder else { sections = []; return }
        sections = SectionStore.sections(folder: folder, recordingLengthMs: takeEndMsForSections)
        Task { await syncSections(folder: folder) }
        if sectionWatch == nil {
            sectionWatch = NotificationCenter.default.publisher(for: .librarySessionsChanged).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, let folder = sectionFolder else { return }
                Task { await self.syncSections(folder: folder) }
            }
        }
    }

    /// The service's list is the base when it answers; this Mac's unsent edits go over it, then they are sent.
    func syncSections(folder: URL) async {
        guard let sid = ShareController.shared.sessionID(forFolder: folder.path), AccountStore.shared.isSignedIn else { return }
        let take = gate.openSerial
        var entries = SectionStore.loadEntries(folder: folder)
        for i in entries.indices where !entries[i].sent {
            do { try await ShareController.shared.carrier.sectionsCall(sessionID: sid, edit: entries[i].edit); entries[i].sent = true }
            catch {
                let p = ShareProblemRules.map(error: error)
                if p.isRetryable || p == .signedOut || p == .noNetwork { break }
                entries[i].sent = true   // refused for good: it would never go through
            }
        }
        SectionStore.save(entries, folder: folder)
        if let remote = try? await ShareController.shared.carrier.sections(sessionID: sid), gate.isSameTake(take), sectionFolder == folder {
            let unsent = entries.filter { !$0.sent }.map(\.edit)
            let end = takeEndMsForSections
            sections = SectionRules.applying(unsent, to: remote) { _ in end }
        }
    }

    // MARK: The lane

    var placedSections: [SectionLane.Block] {
        SectionLane.placed(sections, takeNo: openTakeNo, duration: duration, selected: selectedSectionID)
    }

    var selectedSection: SectionRules.Section? { sections.first { $0.id == selectedSectionID } }

    func selectSection(id: String) {
        guard let s = sections.first(where: { $0.id == id }) else { return }
        clearObjectSelections()
        selection = Double(s.startMs) / 1000...max(Double(s.endMs) / 1000, Double(s.startMs) / 1000 + 0.1)
        selectedSectionID = id
    }

    // MARK: Edits

    private func commitSectionEdit(_ edit: SectionRules.Edit) {
        guard let folder = sectionFolder else { return }
        var entries = SectionStore.loadEntries(folder: folder)
        entries.append(SectionStore.Entry(edit: edit, sent: false))
        SectionStore.save(entries, folder: folder)
        let end = takeEndMsForSections
        sections = SectionRules.applying([edit], to: sections) { _ in end }
        Task { await syncSections(folder: folder) }
    }

    /// "New section here": at the playhead, named by `name` or "Section N".
    func addSectionAtPlayhead(name: String = "") {
        let ms = Int((playhead * 1000).rounded())
        guard SectionLane.canAdd(at: ms, in: sections, takeNo: openTakeNo, takeEndMs: takeEndMsForSections) else { return }
        let id = SectionRules.newEid()
        commitSectionEdit(SectionRules.Edit(cid: UUID().uuidString, action: .add, id: id, name: name, startMs: ms, endMs: nil,
                                            takeNo: openTakeNo, email: nil))
        selectSection(id: id)
    }

    func renameSection(id: String, to name: String) {
        commitSectionEdit(SectionRules.Edit(cid: UUID().uuidString, action: .rename, id: id, name: name, startMs: nil, endMs: nil, takeNo: nil, email: nil))
    }

    /// Sets (or, with an empty address, clears) who the section is for. It shares nothing (SC11).
    func assignSection(id: String, email: String) {
        commitSectionEdit(SectionRules.Edit(cid: UUID().uuidString, action: .assign, id: id, name: nil, startMs: nil, endMs: nil, takeNo: nil, email: email))
    }

    func removeSection(id: String) {
        commitSectionEdit(SectionRules.Edit(cid: UUID().uuidString, action: .remove, id: id, name: nil, startMs: nil, endMs: nil, takeNo: nil, email: nil))
        if selectedSectionID == id { selectedSectionID = nil }
    }

    /// A dragged edge, in timeline seconds (snapped by the lane): clamped, then one `move` edit. A shared edge moves the later section's start.
    func moveSectionEdge(id: String, isLead: Bool, to seconds: Double) {
        let ms = SectionLane.clamp(Int((seconds * 1000).rounded()), id: id, isLead: isLead, in: sections, takeEndMs: takeEndMsForSections)
        guard let change = SectionLane.change(ms, id: id, isLead: isLead, in: sections) else { return }
        commitSectionEdit(SectionRules.Edit(cid: UUID().uuidString, action: .move, id: change.id, name: nil, startMs: change.startMs,
                                            endMs: change.endMs, takeNo: nil, email: nil))
    }

    /// "Share this section…": opens the Share modal with it ticked (SC11); the person's email, if set, goes in the field's place.
    func shareSection(id: String, title: String) {
        guard let folder = sectionFolder else { return }
        ShareController.shared.sectionToTick = id
        ShareController.shared.pendingRequest = ShareRequest(folder: folder, title: title, lengthSeconds: duration)
    }
}

//
//  LedgerRecovery.swift
//  Greenroom
//
//  The launch-time pass over a crashed session's LEDGER (docs/specs/session-ledger.md L30; plan live-truth A). `CrashRecovery` finishes the
//  take's files; this finishes what the service was never told: the folder's `ledger.outbox.jsonl` (rec.stop, sections, clips) goes to the room
//  named in `ledger.room.json`, a take left open gets its `rec.stop` at the recovered length, and a section still running is closed at the take's
//  end in `sections.edits.json`. The session may already be over at the service (the host-lost grace ended it): 404 and 410 drop what is left.
//  The decisions are `LiveTruthRules` (tested); this is the disk and the network.
//
import Foundation

enum LedgerRecovery {

    /// `takeEndMs`: the recovered take's length, when the pass recovered one in this folder.
    static func run(folder: URL, takeEndMs: Int?, origin: String = QuestionsRules.serviceOrigin, log: (String) -> Void) async {
        let fm = FileManager.default
        let outboxURL = folder.appendingPathComponent(LedgerRules.outboxFileName)
        let roomURL = folder.appendingPathComponent(LiveTruthRules.roomFileName)
        var items = ((try? String(contentsOf: outboxURL, encoding: .utf8)).map(LedgerRules.decodeOutbox)) ?? []
        let mirror = (try? String(contentsOf: folder.appendingPathComponent(LedgerRules.mirrorFileName), encoding: .utf8)) ?? ""
        // A folder written to in the last minute may belong to a session running now (this launch's): it is left alone.
        if let m = (try? fm.attributesOfItem(atPath: outboxURL.path))?[.modificationDate] as? Date, Date().timeIntervalSince(m) < 60 { return }
        let room = (try? Data(contentsOf: roomURL)).flatMap { try? JSONDecoder().decode(LiveTruthRules.Room.self, from: $0) }
        items = LedgerRules.belonging(items, to: room?.tag)   // never another session's events into this room

        // A take the crash left open: stopped at its recovered length, and the section that was running closed there.
        if let end = takeEndMs, let open = LiveTruthRules.openTake(mirrorText: mirror, outbox: items) {
            if let eid = LiveTruthRules.openSection(mirrorText: mirror, outbox: items, takeNo: open) {
                var entries = SectionStore.loadEntries(folder: folder)
                entries.append(SectionStore.Entry(edit: LiveTruthRules.closingEdit(eid: eid, takeNo: open, endMs: end, cid: UUID().uuidString), sent: false))
                SectionStore.save(entries, folder: folder)
            }
            if let stop = LiveTruthRules.synthStop(mirrorText: mirror, outbox: items, endMs: end, macAt: Int64(Date().timeIntervalSince1970 * 1000),
                                                   cid: UUID().uuidString) {
                items = LedgerRules.appended(items, [stop])
            }
        }
        guard !items.isEmpty else { return }
        guard let room else {
            try? Data(LedgerRules.encodeOutbox(items).utf8).write(to: outboxURL, options: .atomic)
            return
        }

        var sent = 0
        while let item = items.first {
            guard let url = CoHostRules.url(origin: origin, code: room.code, path: ["event"]), let body = LedgerRules.eventBody(item) else {
                items.removeFirst(); continue
            }
            var request = URLRequest(url: url)
            GreenroomServerVersion.add(to: &request)
            request.httpMethod = "POST"
            request.timeoutInterval = 10
            request.setValue(room.hostKey, forHTTPHeaderField: "X-Host-Key")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            var status: Int?
            var data = Data()
            if let (d, response) = try? await URLSession.shared.greenroomData(for: request) { data = d; status = (response as? HTTPURLResponse)?.statusCode }
            switch LiveTruthRules.recoveryAnswer(status: status, kind: item.kind, data: data) {
            case .keep:
                try? Data(LedgerRules.encodeOutbox(items).utf8).write(to: outboxURL, options: .atomic)
                if sent > 0 { log("Crash recovery sent \(sent) ledger event(s); the rest wait for the next launch.") }
                return
            case .dropAll:
                try? fm.removeItem(at: outboxURL); try? fm.removeItem(at: roomURL)
                log("Crash recovery: the session is already over at the service; its ledger events were dropped.")
                return
            case .settle:
                if item.kind == "rec.start", let n = LiveTruthRules.takeNo(inAnswer: data), let file = item.file {
                    var meta = SessionMetadata.load(in: folder)
                    meta.takes = LiveTruthRules.setting(meta.takes ?? [], file: file, takeNo: n)
                    meta.save(in: folder)
                }
                items.removeFirst(); sent += 1
                if item.kind == "section.start", let status, (200..<300).contains(status), let old = item.eid, let stored = LedgerRules.storedEid(inAnswer: data), stored != old {
                    items = LedgerRules.renaming(items, eid: old, to: stored)
                }
            }
        }
        try? fm.removeItem(at: outboxURL); try? fm.removeItem(at: roomURL)
        if sent > 0 { log("Crash recovery sent \(sent) ledger event(s) to the service.") }
    }
}

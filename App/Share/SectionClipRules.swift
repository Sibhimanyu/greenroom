//
//  SectionClipRules.swift
//  Greenroom
//
//  The section clips of "Only their part" (docs/specs/sections.md SC17 to SC19; Foundation only, Tests/SectionClipRulesTests). A person who
//  may see one section gets a short COPY of it: a passthrough cut the owner's Mac (or an active editor's) makes and uploads to the package's
//  `sections/` folder. It is never a byte range of the recording (a fragmented MP4). The service says which clips it WANTS (a `part` share
//  includes the section); the Mac cuts from the keyframe at or before the start, so up to about 2 s before the start can show, and tells the
//  service where the clip begins (`clipStartMs`). The service's JSON shapes are in `docs/specs/sections.md` on the server branch; the
//  names here follow the plan and read each field tolerantly.
//
import Foundation

enum SectionClipRules {

    /// A clip the service wants made.
    struct Want: Equatable, Identifiable {
        var sectionID: String
        var name: String
        var takeNo: Int
        var startMs: Int
        var endMs: Int
        /// The name to upload as (`<sid>-<n>.mp4`), chosen by the service.
        var fileName: String = ""
        var id: String { sectionID }
    }

    /// What the service answers to "a clip starts": its id, the folder to upload into (`sections/`), a file already there.
    struct Start: Equatable {
        var id: String
        var folderID: String?
        var fileID: String?
        /// The service already holds a clip row for these bounds (a retry or a second Mac).
        var existing: Bool = false
        var upDone: Int64 = 0
    }

    // MARK: Reading

    private static func object(_ d: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
    private static func int(_ any: Any?) -> Int? {
        if let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return Int(exactly: n.int64Value) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    /// `GET .../sections/clips?wanted=1` -> `{clips:[C], wanted:[{section, name, takeNo, startMs, endMs, fileName}]}`; only `wanted` is read.
    static func decodeWanted(_ data: Data) -> [Want] {
        let o = object(data) ?? [:]
        let list = (o["wanted"] as? [[String: Any]]) ?? []
        return list.compactMap { c in
            guard let sid = (c["section"] as? String) ?? (c["sectionId"] as? String) ?? (c["id"] as? String), SectionRules.isEid(sid),
                  let start = int(c["startMs"] ?? c["start_ms"]), let end = int(c["endMs"] ?? c["end_ms"]), end > start else { return nil }
            return Want(sectionID: sid, name: SectionRules.clean((c["name"] as? String) ?? ""), takeNo: max(1, int(c["takeNo"] ?? c["take_no"]) ?? 1),
                        startMs: start, endMs: end, fileName: (c["fileName"] as? String) ?? "\(sid)-1.mp4")
        }
    }

    /// `POST .../sections/clips` -> `{id, existing, state, folderId, fileId, upDone}`.
    static func decodeStart(_ data: Data) -> Start? {
        guard let o = object(data), let id = (o["id"] as? String) ?? (o["clip"] as? String), !id.isEmpty else { return nil }
        func text(_ k: String) -> String? { (o[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        return Start(id: id, folderID: text("folderId"), fileID: text("fileId"), existing: (o["existing"] as? Bool) ?? false,
                     upDone: Int64(int(o["upDone"]) ?? 0))
    }

    /// `GET .../sections` -> `{sections:[S], scope, canEdit}`; S = `{id, name, takeNo, startMs, endMs|null, source, slot?, assignee?, clip:{state,percent?,stale?}}`.
    static func decodeSections(_ data: Data) -> [SectionRules.Section]? {
        guard let o = object(data), let list = o["sections"] as? [[String: Any]] else { return nil }
        return list.compactMap { c in
            guard let id = c["id"] as? String, SectionRules.isEid(id), let start = int(c["startMs"] ?? c["start_ms"]) else { return nil }
            let end = int(c["endMs"] ?? c["end_ms"]) ?? start
            var assignee: SectionRules.Assignee?
            if let a = c["assignee"] as? [String: Any], let email = a["email"] as? String, !email.isEmpty {
                assignee = SectionRules.Assignee(email: email, name: (a["name"] as? String) ?? "")
            }
            return SectionRules.Section(id: id, name: SectionRules.clean((c["name"] as? String) ?? ""), takeNo: max(1, int(c["takeNo"] ?? c["take_no"]) ?? 1),
                                        startMs: start, endMs: max(start, end), assignee: assignee,
                                        source: SectionRules.Source(rawValue: (c["source"] as? String) ?? "") ?? .manual,
                                        slot: int(c["slot"]), manualEndMs: nil)
        }
    }

    // MARK: Writing

    private static func json(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8) }

    /// `{section, startMs, endMs, name, size, lengthMs?}`; `name` is the wanted `fileName`.
    static func createBody(_ w: Want, size: Int64, lengthMs: Int) -> Data {
        json(["section": w.sectionID, "name": w.fileName, "size": size, "startMs": w.startMs, "endMs": w.endMs, "lengthMs": lengthMs])
    }
    static func progressBody(doneBytes: Int64, fileID: String?) -> Data {
        var o: [String: Any] = ["doneBytes": doneBytes]
        if let fileID { o["fileId"] = fileID }
        return json(o)
    }
    /// `takeNo` adds the clip's one-segment time map (docs/specs/time-maps.md TM8): the file is `[clipStartMs, clipStartMs + lengthMs]` of
    /// that take's clock, starting at 0. The service builds the same map from `clipStartMs` itself; this says it in the map's own words.
    static func commitBody(fileID: String, size: Int64, clipStartMs: Int, lengthMs: Int, takeNo: Int? = nil) -> Data {
        var o: [String: Any] = ["fileId": fileID, "size": size, "clipStartMs": clipStartMs, "lengthMs": lengthMs]
        if let takeNo, let map = TimeMapRules.section(clipStartMs: clipStartMs, endMs: clipStartMs + lengthMs, takeNo: takeNo),
           let obj = TimeMapRules.jsonObject(map) { o["timeMap"] = obj }
        return json(o)
    }
    static func cancelBody(fileID: String?) -> Data { json(fileID.map { ["fileId": $0] } ?? [:]) }

    /// A section edit as the library route takes it (`POST .../sections`).
    static func editBody(_ e: SectionRules.Edit) -> Data {
        var o: [String: Any] = ["action": e.action.rawValue, "cid": e.cid]
        if let v = e.id { o["id"] = v }
        if let v = e.name { o["name"] = SectionRules.clean(v) }
        if let v = e.startMs { o["startMs"] = v }
        if let v = e.endMs { o["endMs"] = v }
        if let v = e.takeNo { o["takeNo"] = v }
        if let v = e.email { o["email"] = v }
        return json(o)
    }

    // MARK: Names and ids

    /// `<sid>-<n>.mp4`, the file in `sections/`.
    static func fileName(sectionID: String, n: Int) -> String { "\(sectionID)-\(max(1, n)).mp4" }

    static func jobID(folder: String, sectionID: String) -> String { "section-clip:\(folder):\(sectionID)" }

    /// "Asha's part": the Activity row's title.
    static func jobTitle(_ name: String) -> String {
        let n = SectionRules.clean(name)
        return n.isEmpty ? "A section" : (n.hasSuffix("s") ? "\(n)\u{2019} part" : "\(n)\u{2019}s part")
    }

    // MARK: When one is wanted (SC19)

    /// The clips to cut now: wanted, not already being made, this Mac holds the take.
    static func toMake(_ wanted: [Want], active: Set<String>, folder: String) -> [Want] {
        wanted.filter { !active.contains(jobID(folder: folder, sectionID: $0.sectionID)) }
    }

    /// Whether a person's share needs a clip made: a `part` share of at least one section.
    static func needsClips(_ scope: SharePersonScope?) -> Bool {
        guard let scope else { return false }
        return scope.video == .part && !scope.sections.isEmpty
    }

    /// Where the clip is cut from (seconds): the keyframe time the exporter found, never after the start.
    static func range(startMs: Int, endMs: Int, keyframeMs: Int?) -> (fromMs: Int, toMs: Int) {
        let from = min(max(0, keyframeMs ?? startMs), startMs)
        return (from, max(endMs, from + 1))
    }
}

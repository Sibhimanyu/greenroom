//
//  LibraryClient.swift
//  Greenroom
//
//  The session library on this Mac (docs/specs/accounts.md A4 to A7, minimum): saves an ended Stage session to the signed-in
//  account, lists the sessions shared with it and reads one session's detail. Nothing is downloaded until asked.
//
import Foundation

@MainActor
final class LibraryClient: ObservableObject {
    @Published private(set) var sharedRows: [AccountRules.Row] = []
    /// Every library row of this account: its own sessions (cloud copies included) and the ones shared with it.
    @Published private(set) var rows: [AccountRules.Row] = []
    /// Scheduled, missed and cancelled sessions that never started: not recordings, so not in `rows`; the Sessions Upcoming group lists the missed and cancelled.
    @Published private(set) var unstarted: [AccountRules.Row] = []
    @Published private(set) var loaded = false
    @Published private(set) var listProblem: String?
    /// Set when the last ended session could not be saved to the account.
    @Published private(set) var saveProblem: String?

    private let service: ServiceClient
    private let isSignedIn: () -> Bool
    /// Where the account's rows are kept between launches (`Application Support/Greenroom/library-cache.json`), so the grid works offline and
    /// signed out. Nil in the tests.
    private let cacheURL: URL?
    /// `LibraryClient.shared` (in LibraryClient+Shared.swift) is the app's; the tests pass a fake-backed service.
    init(service: ServiceClient, isSignedIn: @escaping () -> Bool, cacheURL: URL? = nil) {
        self.service = service
        self.isSignedIn = isSignedIn
        self.cacheURL = cacheURL
        if let cacheURL, let data = try? Data(contentsOf: cacheURL) {
            cached = SessionLibraryRules.restore(data)
        }
        if let url = trashedCacheURL, let data = try? Data(contentsOf: url) { trashed = SessionLibraryRules.restore(data) }
    }

    /// The account's own deleted sessions (`?trashed=1`), newest first; kept between launches like the rows.
    @Published private(set) var trashed: [AccountRules.Row] = []
    /// True once the trashed list has come from the service at least once this launch: only then may another Mac act on it.
    @Published private(set) var trashedSeen = false

    /// The rows last saved on this Mac. The grid uses them while the live list has not come (offline, signed out, just launched).
    @Published private(set) var cached: [AccountRules.Row] = []

    /// What the grid draws: the live rows once the list has come, else the cache.
    var gridRows: [AccountRules.Row] { loaded && listProblem == nil ? rows : (rows.isEmpty ? cached : rows) }

    private var trashedCacheURL: URL? { cacheURL?.deletingLastPathComponent().appendingPathComponent("library-trashed-cache.json") }

    /// Reads the deleted list. Only a good answer replaces it and counts as "seen".
    func refreshTrashed() async {
        guard isSignedIn(), case .ok(let data) = await service.call("/api/library/sessions?trashed=1"), let list = AccountRules.decodeList(data) else { return }
        trashed = list
        trashedSeen = true
        if let url = trashedCacheURL, let data = SessionLibraryRules.cache(list) { try? data.write(to: url, options: .atomic) }
    }

    /// One write of the outbox. Nothing came back (offline, signed out) is `keep`.
    func send(_ item: LibrarySyncRules.OutboxItem) async -> LibrarySyncRules.Answer {
        guard isSignedIn(), let body = LibrarySyncRules.body(for: item) else { return .keep }
        let r = LibrarySyncRules.request(for: item)
        switch await service.call(r.path, method: r.method, json: body) {
        case .ok(let data): return LibrarySyncRules.answer(status: 200, body: data, op: item.op)
        case .refused(let status, let data): return LibrarySyncRules.answer(status: status, body: data, op: item.op)
        case .signedOut, .unreachable: return .keep
        }
    }

    /// "Delete now" in Recently deleted: the service purges it for good.
    func purge(id: String) async -> Bool {
        guard isSignedIn() else { return false }
        if case .ok = await service.call("/api/library/sessions/" + id, method: "DELETE") { trashed.removeAll { $0.id == id }; return true }
        return false
    }

    /// Once per install: the service merges the account's duplicate rows. Returns how many it merged; nil when it did not answer.
    func mergeDuplicates() async -> Int? {
        guard isSignedIn(), case .ok(let data) = await service.call("/api/library/merge-duplicates", method: "POST", json: Data("{}".utf8)) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["merged"].flatMap { $0 as? [Any] }?.count ?? 0
    }

    func hideTrashedLocally(id: String) { trashed.removeAll { $0.id == id } }

    /// A delete or restore the person just asked for shows at once, before the service has answered.
    func hideLocally(id: String) { rows.removeAll { $0.id == id }; cached.removeAll { $0.id == id }; sharedRows.removeAll { $0.id == id } }

    /// Signing out empties what is live; the cache stays, so this Mac's own sessions still show their account state.
    func clear() { sharedRows = []; rows = []; unstarted = []; loaded = false; listProblem = nil; saveProblem = nil }

    func refresh() async {
        listProblem = nil
        switch await service.call("/api/library/sessions") {
        case .signedOut: clear()
        case .unreachable: listProblem = "Couldn\u{2019}t reach Greenroom."; loaded = true
        case .refused: listProblem = "Couldn\u{2019}t read the list. Try again."; loaded = true
        case .ok(let data):
            guard let all = AccountRules.decodeList(data) else { listProblem = "Couldn\u{2019}t read the list. Try again."; loaded = true; return }
            let rows = all.filter { !$0.neverStarted }
            unstarted = all.filter(\.neverStarted)
            self.rows = rows
            sharedRows = AccountRules.sharedWithMe(rows)
            loaded = true
            cached = rows
            if let cacheURL, let data = SessionLibraryRules.cache(rows) {
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cacheURL, options: .atomic)
            }
        }
    }

    /// Somebody opened this recording: the single answer makes the service look whether its videos are still there.
    /// The list is read again only when the answer differs from its row. No answer changes nothing.
    func checkGone(_ id: String) async {
        guard isSignedIn(), case .ok(let data) = await service.call("/api/library/sessions/" + id),
              let session = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["session"] as? [String: Any],
              let row = gridRows.first(where: { $0.id == id }) else { return }
        let video = AccountRules.cloudInfo(session["cloud"])?.gone ?? false
        let youtube = session["youtubeGone"] as? Bool ?? false
        if video != (row.cloud?.gone ?? false) || youtube != row.youtubeGone { await refresh() }
    }

    /// A YouTube video put where a deleted one was: the recording’s page is told, and the list read again.
    func replaceYouTube(_ id: String, url: URL) async {
        guard let body = try? JSONSerialization.data(withJSONObject: ["youtube": url.absoluteString]) else { return }
        if case .ok = await service.call("/api/library/sessions/\(id)/video", method: "POST", json: body) { await refresh() }
    }

    /// A new copy has just been published: its row is not gone, ahead of the next list.
    func noteCopied(id: String) {
        for i in rows.indices where rows[i].id == id && rows[i].cloud?.gone == true { rows[i].cloud?.gone = false }
        for i in cached.indices where cached[i].id == id && cached[i].cloud?.gone == true { cached[i].cloud?.gone = false }
    }

    func detail(_ id: String) async -> AccountRules.Detail? {
        guard case .ok(let data) = await service.call("/api/library/sessions/" + id) else { return nil }
        return AccountRules.decodeDetail(data)
    }

    /// Who a session is shared with (only the host and operators are told); nil when not allowed or unreachable.
    func people(_ id: String) async -> [AccountRules.Person]? {
        guard case .ok(let data) = await service.call("/api/library/sessions/" + id) else { return nil }
        return AccountRules.decodePeople(data)
    }

    /// A session has just begun on a signed-in Mac: its row is made now (session-ledger.md L10), so a crash still leaves it listed. Quiet on failure: End
    /// session sends the same `code` and `started` and makes the row then if this never got through. Returns whether the service took it.
    @discardableResult
    func saveStarted(code: String, hostKey: String, title: String, started: Date) async -> Bool {
        guard isSignedIn(), let body = AccountRules.startBody(code: code, title: title, started: started) else { return false }
        if case .ok = await service.call("/api/library/sessions", method: "POST", json: body, hostKey: hostKey) {
            await refresh()
            return true
        }
        return false
    }

    /// "Show on the web": a session on this Mac that has no row (made signed out, or deleted from the cloud) gets one now. One try; the person
    /// can press it again. Returns the row's id once the account lists it.
    @discardableResult
    func addLocal(_ s: AccountRules.LocalSession) async -> String? {
        guard isSignedIn(), let body = AccountRules.addLocalBody(key: s.id, title: s.title, started: s.started, ended: s.ended, mode: s.mode) else { return nil }
        if case .ok(let data) = await service.call("/api/library/sessions", method: "POST", json: body), let id = SessionLibraryRules.decodeSaved(data)?.id {
            await refresh()
            if rows.contains(where: { $0.id == id }) { saveProblem = nil; return id }
        }
        saveProblem = "That session was not added to your account."
        return nil
    }

    /// End session on a signed-in Mac: the record goes to the account. One retry; a failure leaves a sentence for Settings.
    /// `session` is the scheduled session this visit is: sent again here so a start that never got through still lands on its row.
    func saveEnded(code: String, hostKey: String, title: String, started: Date, ended: Date, crew: [AccountRules.CrewName], recording: [String: Any]? = nil, session: String? = nil, retryDelay: UInt64 = 2_000_000_000) async {
        guard isSignedIn(),
              var body = AccountRules.saveBody(code: code, title: title, started: started, ended: ended, youtubeID: nil, crew: crew, recording: recording, session: session) else { return }
        var named = session != nil
        var attempt = 0
        while attempt < 2 {
            defer { attempt += 1 }
            if attempt > 0 { try? await Task.sleep(nanoseconds: retryDelay) }
            switch await service.call("/api/library/sessions", method: "POST", json: body, hostKey: hostKey) {
            case .ok: saveProblem = nil; return
            case .refused(let status, _) where named && (status == 404 || status == 409):
                // The scheduled row was cancelled, missed or used: the visit is saved as an unscheduled one.
                guard let plain = AccountRules.saveBody(code: code, title: title, started: started, ended: ended, youtubeID: nil, crew: crew, recording: recording) else { break }
                body = plain; named = false; attempt = -1; continue
            case .refused(let status, _) where (400..<500).contains(status): break
            case .signedOut: break
            case .refused, .unreachable: continue
            }
            break
        }
        saveProblem = "The last session was not saved to your account."
    }

    // MARK: Every mode makes its row at its start (one-truth Phase A)

    enum RowResult: Equatable {
        /// The account has it (id from the service).
        case made(id: String)
        /// Not signed in, or the service did not take it: queue it.
        case notNow
    }

    /// A session with no room (Meeting, Record) has begun: its row is made now, idempotent by key. `ended` finishes it.
    func makeRow(key: String, title: String, started: Date, ended: Date? = nil, mode: SessionLibraryRules.Mode, session: String? = nil, zoomMeetingId: String? = nil, roomRecording: Bool = false) async -> RowResult {
        guard isSignedIn() else { return .notNow }
        func body(_ session: String?) -> Data? {
            ended.flatMap { SessionLibraryRules.endBody(key: key, title: title, started: started, ended: $0, mode: mode, session: session, zoomMeetingId: zoomMeetingId, roomRecording: roomRecording) }
                ?? SessionLibraryRules.startBody(key: key, title: title, started: started, mode: mode, session: session, zoomMeetingId: zoomMeetingId)
        }
        return await post(named: session, body: body, hostKey: nil)
    }

    /// One row save. A refused scheduled session (cancelled, missed, used, gone) is saved again as an unscheduled one.
    private func post(named session: String?, body: (String?) -> Data?, hostKey: String?) async -> RowResult {
        guard let json = body(session) else { return .notNow }
        var answer = await service.call("/api/library/sessions", method: "POST", json: json, hostKey: hostKey)
        if session != nil, case .refused(let status, _) = answer, status == 404 || status == 409, let plain = body(nil) {
            answer = await service.call("/api/library/sessions", method: "POST", json: plain, hostKey: hostKey)
        }
        guard case .ok(let data) = answer, let saved = SessionLibraryRules.decodeSaved(data) else { return .notNow }
        return .made(id: saved.id)
    }

    /// A Stage session's room row (made by `saveStarted`) answers with its id too.
    func makeRoomRow(code: String, hostKey: String, title: String, started: Date, session: String? = nil) async -> RowResult {
        guard isSignedIn() else { return .notNow }
        return await post(named: session, body: { AccountRules.startBody(code: code, title: title, started: started, session: $0) }, hostKey: hostKey)
    }

    /// This Mac ended nothing for this row (it was quit or crashed): the owner's Mac closes it now (live-truth.md LT25). A 404 or 409 means someone else
    /// closed it or the room is live: nothing to retry.
    func closeRow(id: String, ended: Date?) async -> Bool {
        guard isSignedIn() else { return false }
        switch await service.call("/api/library/sessions/" + id + "/close", method: "POST", json: SessionLibraryRules.closeBody(ended: ended)) {
        case .ok: return true
        case .refused(let status, _): return (400..<500).contains(status)
        default: return false
        }
    }

    /// An empty session was removed from this Mac: its row goes too (only an empty roomless one; the service refuses anything else).
    func discardRow(id: String) async -> Bool {
        guard isSignedIn() else { return false }
        switch await service.call("/api/library/sessions/" + id + "/discard", method: "POST", json: Data("{}".utf8)) {
        case .ok: return true
        case .refused(let status, _): return (400..<500).contains(status)   // refused for good: nothing to retry
        default: return false
        }
    }

    /// One ledger event of an owned session. The status tells the caller whether to keep it (`SessionLibraryRules.settles`).
    func postEvent(rowID: String, item: SessionLibraryRules.Item) async -> Int? {
        guard isSignedIn(), let body = SessionLibraryRules.eventBody(item) else { return nil }
        switch await service.call("/api/library/sessions/" + rowID + "/event", method: "POST", json: body) {
        case .ok: return 200
        case .refused(let status, _): return status
        case .signedOut, .unreachable: return nil
        }
    }
}

extension CrewUpcomingRules {
    /// The missed and cancelled sessions of the account's library rows, as rows for the Sessions group (`known` ids are left out).
    static func pastDue(_ rows: [AccountRules.Row], known: [Plan]) -> [Plan] {
        rows.compactMap { r in
            guard r.mine, let at = r.plannedAt, let state = r.state, state == "missed" || state == "cancelled", !known.contains(where: { $0.id == r.id }) else { return nil }
            var p = Plan(id: r.id, title: r.title, plannedAt: at, state: state, sessionCode: nil)
            p.mode = r.mode == .meeting ? CrewInviteRules.modeMeeting : CrewInviteRules.modeStage
            return p
        }
    }
}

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
    @Published private(set) var loaded = false
    @Published private(set) var listProblem: String?
    /// Set when the last ended session could not be saved to the account.
    @Published private(set) var saveProblem: String?

    private let service: ServiceClient
    private let isSignedIn: () -> Bool
    /// `LibraryClient.shared` (in LibraryClient+Shared.swift) is the app's; the tests pass a fake-backed service.
    init(service: ServiceClient, isSignedIn: @escaping () -> Bool) {
        self.service = service
        self.isSignedIn = isSignedIn
    }

    func clear() { sharedRows = []; rows = []; loaded = false; listProblem = nil; saveProblem = nil }

    func refresh() async {
        listProblem = nil
        switch await service.call("/api/library/sessions") {
        case .signedOut: clear()
        case .unreachable: listProblem = "Couldn\u{2019}t reach Greenroom."; loaded = true
        case .refused: listProblem = "Couldn\u{2019}t read the list. Try again."; loaded = true
        case .ok(let data):
            guard let rows = AccountRules.decodeList(data) else { listProblem = "Couldn\u{2019}t read the list. Try again."; loaded = true; return }
            self.rows = rows
            sharedRows = AccountRules.sharedWithMe(rows)
            loaded = true
        }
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

    /// "Add to your account": a session on this Mac that has no row (made signed out, or a plain recording with no room) gets one now. One try; the person
    /// can press it again. Returns whether it is in the account.
    @discardableResult
    func addLocal(_ s: AccountRules.LocalSession) async -> Bool {
        guard isSignedIn(), let body = AccountRules.addLocalBody(key: s.id, title: s.title, started: s.started, ended: s.ended) else { return false }
        switch await service.call("/api/library/sessions", method: "POST", json: body) {
        case .ok: saveProblem = nil; await refresh(); return true
        default: saveProblem = "That session was not added to your account."; return false
        }
    }

    /// End session on a signed-in Mac: the record goes to the account. One retry; a failure leaves a sentence for Settings.
    func saveEnded(code: String, hostKey: String, title: String, started: Date, ended: Date, crew: [AccountRules.CrewName], recording: [String: Any]? = nil, retryDelay: UInt64 = 2_000_000_000) async {
        guard isSignedIn(),
              let body = AccountRules.saveBody(code: code, title: title, started: started, ended: ended, youtubeID: nil, crew: crew, recording: recording) else { return }
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: retryDelay) }
            switch await service.call("/api/library/sessions", method: "POST", json: body, hostKey: hostKey) {
            case .ok: saveProblem = nil; return
            case .refused(let status, _) where (400..<500).contains(status): break
            case .signedOut: break
            case .refused, .unreachable: continue
            }
            break
        }
        saveProblem = "The last session was not saved to your account."
    }
}

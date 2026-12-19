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
    static let shared = LibraryClient()

    @Published private(set) var sharedRows: [AccountRules.Row] = []
    /// Every library row of this account: its own sessions (cloud copies included) and the ones shared with it.
    @Published private(set) var rows: [AccountRules.Row] = []
    @Published private(set) var loaded = false
    @Published private(set) var listProblem: String?
    /// Set when the last ended session could not be saved to the account.
    @Published private(set) var saveProblem: String?

    private let session: URLSession
    init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        session = URLSession(configuration: c)
    }

    func clear() { sharedRows = []; rows = []; loaded = false; listProblem = nil; saveProblem = nil }

    func refresh() async {
        guard let r = AccountStore.shared.request("/api/library/sessions") else { clear(); return }
        listProblem = nil
        guard let (data, response) = try? await session.data(for: r) else { listProblem = "Couldn\u{2019}t reach Greenroom."; loaded = true; return }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { await AccountStore.shared.refresh(); loaded = true; return }
        guard status == 200, let rows = AccountRules.decodeList(data) else { listProblem = "Couldn\u{2019}t read the list. Try again."; loaded = true; return }
        self.rows = rows
        sharedRows = AccountRules.sharedWithMe(rows)
        loaded = true
    }

    func detail(_ id: String) async -> AccountRules.Detail? {
        guard let path = Optional("/api/library/sessions/" + id), let r = AccountStore.shared.request(path),
              let (data, response) = try? await session.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return AccountRules.decodeDetail(data)
    }

    /// Who a session is shared with (only the host and operators are told); nil when not allowed or unreachable.
    func people(_ id: String) async -> [AccountRules.Person]? {
        guard let r = AccountStore.shared.request("/api/library/sessions/" + id),
              let (data, response) = try? await session.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return AccountRules.decodePeople(data)
    }

    /// End session on a signed-in Mac: the record goes to the account. One retry; a failure leaves a sentence for Settings.
    func saveEnded(code: String, hostKey: String, title: String, started: Date, ended: Date, crew: [AccountRules.CrewName], recording: [String: Any]? = nil) async {
        guard AccountStore.shared.isSignedIn,
              let body = AccountRules.saveBody(code: code, title: title, started: started, ended: ended, youtubeID: nil, crew: crew, recording: recording) else { return }
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            guard let r = AccountStore.shared.request("/api/library/sessions", method: "POST", host: hostKey, json: body),
                  let (_, response) = try? await session.data(for: r) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { saveProblem = nil; return }
            if (400..<500).contains(status) { break }
        }
        saveProblem = "The last session was not saved to your account."
    }
}

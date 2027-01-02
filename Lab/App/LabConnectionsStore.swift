//
//  LabConnectionsStore.swift
//
//  The account's connectors as Lab shows them (docs/specs/lab-web.md LW2): WorkDrive with Connect and Disconnect. The
//  list read has the others too; `ConnectionsRules.shown` says which are listed.
//
import Foundation

@MainActor
final class LabConnectionsStore: ObservableObject {
    /// nil until the service has said.
    @Published private(set) var workdrive: CarrierStatus?
    @Published private(set) var listing: ConnectionsRules.Listing?
    /// The browser is open on Zoho's page.
    @Published private(set) var connecting = false
    @Published private(set) var problem: String?
    /// The last look did not get an answer. What was known before stays.
    @Published private(set) var unreachable = false

    /// Told when WorkDrive turns out to be connected.
    var connected: () -> Void = {}

    let carrier: CarrierClient
    private let account: LabAccountStore
    private let openURL: (URL) -> Void
    /// Where the last known state is kept, so it shows without a network after a relaunch.
    private let defaults: UserDefaults
    private let sleep: (TimeInterval) async -> Void
    private var task: Task<Void, Never>?

    init(account: LabAccountStore, carrier: CarrierClient, openURL: @escaping (URL) -> Void,
         defaults: UserDefaults = .standard, sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.account = account; self.carrier = carrier; self.openURL = openURL; self.defaults = defaults; self.sleep = sleep
    }

    func refresh() async {
        guard account.signedIn else { return }
        restore()
        var failed = false
        do {
            let status = try await carrier.status()
            guard account.signedIn else { return }
            workdrive = status
            problem = nil
            keep("status", ["configured": status.configured, "connected": status.connected])
            if status.connected {
                connecting = false
                task?.cancel(); task = nil
                connected()
            }
        } catch {
            failed = true
            if account.signedIn { problem = ShareProblemRules.map(error: error).message }
        }
        let answer = await account.client.call("/api/account/connections")
        guard account.signedIn else { return }
        if case .ok(let data) = answer, let list = ConnectionsRules.decodeList(data, status: 200) {
            listing = list
            keep("list", data)
        } else {
            failed = true
        }
        unreachable = failed
    }

    // MARK: The last known state

    private var savedKey: String { "labConnectors" }

    private func saved() -> [String: Any]? {
        guard let id = account.userID, let d = defaults.dictionary(forKey: savedKey), d["user"] as? String == id else { return nil }
        return d
    }

    private func keep(_ name: String, _ value: Any) {
        guard let id = account.userID else { return }
        var d = saved() ?? ["user": id]
        d[name] = value
        defaults.set(d, forKey: savedKey)
    }

    private func restore() {
        guard let d = saved() else { return }
        if workdrive == nil, let s = d["status"] as? [String: Bool], let configured = s["configured"] {
            workdrive = CarrierStatus(configured: configured, connected: s["connected"] ?? false)
        }
        if listing == nil, let data = d["list"] as? Data { listing = ConnectionsRules.decodeList(data, status: 200) }
    }

    /// Opens Zoho's page in the browser, then looks every few seconds (and when the app comes back to the front).
    func connect() {
        guard account.signedIn, !connecting else { return }
        connecting = true
        problem = nil
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await carrier.connectURL()
                if Task.isCancelled { return }
                openURL(url)
            } catch {
                if Task.isCancelled { return }
                connecting = false
                problem = ShareProblemRules.map(error: error).message
                return
            }
            for _ in 0..<100 {
                await sleep(3)
                if Task.isCancelled { return }
                await refresh()
                if Task.isCancelled || !connecting { return }
            }
            connecting = false
        }
    }

    func cancelConnect() {
        task?.cancel(); task = nil
        connecting = false
    }

    func disconnect() async {
        do {
            try await carrier.disconnect()
        } catch {
            problem = ShareProblemRules.map(error: error).message
            return
        }
        workdrive?.connected = false
        keep("status", ["configured": true, "connected": false])
        await refresh()
    }

    /// Another account, or none: nothing of the last one's is kept.
    func forget() async {
        cancelConnect()
        workdrive = nil
        listing = nil
        problem = nil
        unreachable = false
        // Kept only under its own account's id; signed out, nothing of it stays.
        if !account.signedIn { defaults.removeObject(forKey: savedKey) }
        await carrier.forgetToken()
    }
}

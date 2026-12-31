//
//  LabConnectionsStore.swift
//
//  The account's connectors as Lab shows them (docs/specs/lab-web.md LW2): WorkDrive with Connect and Disconnect;
//  YouTube and Zoom with their state only.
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

    /// Told when WorkDrive turns out to be connected.
    var connected: () -> Void = {}

    let carrier: CarrierClient
    private let account: LabAccountStore
    private let openURL: (URL) -> Void
    private let sleep: (TimeInterval) async -> Void
    private var task: Task<Void, Never>?

    init(account: LabAccountStore, carrier: CarrierClient, openURL: @escaping (URL) -> Void,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.account = account; self.carrier = carrier; self.openURL = openURL; self.sleep = sleep
    }

    func refresh() async {
        guard account.signedIn else { return }
        do {
            let status = try await carrier.status()
            guard account.signedIn else { return }
            workdrive = status
            problem = nil
            if status.connected {
                connecting = false
                task?.cancel(); task = nil
                connected()
            }
        } catch {
            if account.signedIn { problem = ShareProblemRules.map(error: error).message }
        }
        if case .ok(let data) = await account.client.call("/api/account/connections"), account.signedIn {
            listing = ConnectionsRules.decodeList(data, status: 200)
        }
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
        await refresh()
    }

    /// Another account, or none: nothing of the last one's is kept.
    func forget() async {
        cancelConnect()
        workdrive = nil
        listing = nil
        problem = nil
        await carrier.forgetToken()
    }
}

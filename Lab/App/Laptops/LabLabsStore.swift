//
//  LabLabsStore.swift
//
//  The labs this account sees, the chosen one and my bookings there, read from the server (`LabLabsClient`). The screens
//  observe it. Nothing is kept on disk but which lab was chosen.
//
import Combine
import Foundation

@MainActor
final class LabLabsStore: ObservableObject {
    @Published private(set) var signedIn = false
    /// The list has been read at least once.
    @Published private(set) var loaded = false
    @Published private(set) var failure: String?
    @Published private(set) var orgs: [LabOrg] = []
    @Published private(set) var offers: [LabOffer] = []
    @Published private(set) var me: LabOrgs.Me?
    /// My bookings in every lab, by place: a lab with no entry could not be read.
    @Published private(set) var mineByLab: [String: [LabRequestOfMine]] = [:]
    /// Requests waiting for an answer in the chosen lab: an admin's only.
    @Published private(set) var waiting = 0
    /// This week's bookings of each lab I own or admin (LA13): a lab with no entry could not be read.
    @Published private(set) var weekByLab: [String: [LabAdminBooking]] = [:]
    @Published private(set) var selectedID: String?

    /// The chosen lab left the list, and it was not my doing: its name.
    var onGone: (String) -> Void = { _ in }
    /// Labs I have just left or deleted, until a read shows it.
    private var left = Set<String>()

    let client: LabLabsClient
    private let account: LabAccountStore
    private let defaults: UserDefaults
    static let selectedKey = "labSelectedLab"
    private var bag = Set<AnyCancellable>()
    /// Answers of an older read are thrown away.
    private var reading = 0

    init(account: LabAccountStore, available: Bool = LabService.hasLabServer(LabService.labOrigin), defaults: UserDefaults = .standard) {
        self.account = account
        self.defaults = defaults
        var client = LabLabsClient(service: account.client)
        client.available = available
        self.client = client
        signedIn = account.signedIn
        selectedID = defaults.string(forKey: Self.selectedKey)
        account.$signedIn.removeDuplicates().dropFirst().sink { [weak self] signedIn in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.signedIn = signedIn
                if signedIn { Task { await self.refresh() } } else { self.forget() }
            } }
        }.store(in: &bag)
    }

    var current: LabOrg? {
        orgs.first { $0.place == selectedID } ?? orgs.first { $0.role != .none } ?? orgs.first
    }

    /// The chosen lab's.
    var mine: [LabRequestOfMine] { current.flatMap { mineByLab[$0.place] } ?? [] }
    var weekBookings: [LabAdminBooking]? {
        guard let org = current, org.role.isAdmin, loaded else { return [] }
        return weekByLab[org.place]
    }
    var spans: [LabSpan] { LabLaptopsRules.spans(mine) }
    var allSpans: [LabSpan] { LabLaptopsRules.spans(orgs.flatMap { mineByLab[$0.place] ?? [] }) }

    func select(_ place: String) {
        guard place != current?.place else { return }
        selectedID = place
        defaults.set(place, forKey: Self.selectedKey)
        waiting = 0
        Task { await refresh() }
    }

    func refresh() async {
        signedIn = account.signedIn
        guard signedIn else { return forget() }
        reading += 1
        let read = reading
        do {
            let answer = try await client.labs()
            guard read == reading else { return }
            let gone = LabLaptopsRules.gone(current, from: answer.labs, left: left)
            // Done with once it is out of the list, or still there without my role in it.
            left = left.filter { place in answer.labs.contains { $0.place == place && $0.role != .none && $0.role != .host } }
            me = answer.me; orgs = answer.labs; offers = answer.offers
            if let gone {
                // Should it come back, it is not jumped to.
                if selectedID == gone.place { selectedID = nil; defaults.removeObject(forKey: Self.selectedKey) }
                waiting = 0
                onGone(gone.name)
            }
            var rows: [String: [LabRequestOfMine]] = [:], weeks: [String: [LabAdminBooking]] = [:], count = 0
            let chosen = current?.place, from = LabAdminRules.weekStart(LabLaptopsRules.milliseconds(Date()))
            for org in answer.labs {
                do { rows[org.place] = try await client.mine(org.place).requests }
                catch { if org.place == chosen { throw error } }
                guard org.role.isAdmin else { continue }
                if org.place == chosen { count = (try? await client.waitingCount(org.place)) ?? 0 }
                if case .success(let calendar) = await client.calendar(org.place, from: from) { weeks[org.place] = calendar.bookings }
            }
            guard read == reading else { return }
            mineByLab = rows; waiting = count; weekByLab = weeks
            loaded = true; failure = nil
        } catch {
            guard read == reading else { return }
            failure = (error as? LabLabsError)?.errorDescription ?? "That did not work. Try again."
            // What was read stays on screen; a first read that failed says why.
        }
    }

    /// Admin has just read the requests.
    func setWaiting(_ count: Int) { if waiting != count { waiting = count } }

    private func forget() {
        reading += 1
        left = []; loaded = false; failure = nil; orgs = []; offers = []; me = nil; mineByLab = [:]; waiting = 0; weekByLab = [:]
    }

    // MARK: Writes. Each reads again when done.

    func ask(_ ask: LabLabsClient.Ask) async throws -> LabAskAnswer {
        guard let org = current else { throw LabLabsError.badAnswer }
        let answer = try await client.ask(org.place, ask)
        await refresh()
        return answer
    }

    /// One booking of mine, or a whole request.
    func cancel(request: String, bookings: [String]) async throws {
        guard let org = current else { return }
        if bookings.isEmpty { try await client.cancel(org.place, request: request) }
        else { for booking in bookings { try await client.cancel(org.place, request: request, booking: booking) } }
        await refresh()
    }

    func accept(_ place: String) async throws { try await client.accept(place); await refresh() }
    func refuse(_ place: String) async throws { try await client.refuse(place); await refresh() }
    func leave(_ place: String) async throws {
        willLeave(place)
        do { try await client.leave(place) } catch { left.remove(place); throw error }
        await refresh()
    }

    /// I am leaving or deleting it: its going is not news.
    func willLeave(_ place: String) { left.insert(place) }

    // MARK: Off-screen renders only

    func preview(signedIn: Bool = true, orgs: [LabOrg], mine: [LabRequestOfMine] = [], offers: [LabOffer] = [], waiting: Int = 0,
                 week: [LabAdminBooking] = [], me: LabOrgs.Me? = nil, others: [String: [LabRequestOfMine]] = [:]) {
        self.me = me
        self.signedIn = signedIn; self.orgs = orgs; self.offers = offers; self.waiting = waiting
        mineByLab = others; weekByLab = [:]
        for org in orgs where org.role.isAdmin { weekByLab[org.place] = week }
        if let first = orgs.first?.place { mineByLab[first] = mine }
        loaded = true; selectedID = orgs.first?.place
    }
}

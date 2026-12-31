//
//  LabShareModel.swift
//
//  Who one uploaded recording is shared with (docs/specs/lab-web.md LW6): the list from the service, adding people by
//  email, what each can do, and taking it back.
//
import Foundation

@MainActor
final class LabShareModel: ObservableObject {
    let sessionID: String
    /// nil until the service has said.
    @Published private(set) var people: [SharePerson]?
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    /// What happened to each invitation email sent from here.
    @Published private(set) var deliveries: [String: InviteDelivery] = [:]

    /// The service no longer has this session.
    var gone: () -> Void = {}

    private let carrier: CarrierClient

    init(sessionID: String, carrier: CarrierClient) {
        self.sessionID = sessionID
        self.carrier = carrier
    }

    func load() async {
        await run { try await self.reload() }
    }

    private func reload() async throws {
        people = try await carrier.people(sessionID: sessionID)
    }

    /// The typed addresses. False: nothing was sent (the reason is in `problem`).
    @discardableResult
    func add(_ typed: String, role: ShareRole) async -> Bool {
        let parsed = ShareEmailRules.parse(typed)
        guard parsed.invalid.isEmpty, !parsed.valid.isEmpty else {
            problem = parsed.invalid.isEmpty ? "Type an email address." : "\u{201C}\(parsed.invalid[0])\u{201D} is not an email address."
            return false
        }
        return await run {
            for email in parsed.valid { try await self.invite(email, role: role) }
            try await self.reload()
        }
    }

    func setRole(_ person: SharePerson, _ role: ShareRole) async {
        guard person.role != role else { return }
        await run { try await self.invite(person.email, role: role); try await self.reload() }
    }

    func remove(_ person: SharePerson) async {
        await run {
            try await self.carrier.unshare(sessionID: self.sessionID, email: person.email)
            self.deliveries[person.email] = nil
            try await self.reload()
        }
    }

    /// Takes everyone's access away. The copy stays in the owner's WorkDrive.
    func stopSharing() async {
        await run {
            for person in self.people ?? [] { try await self.carrier.unshare(sessionID: self.sessionID, email: person.email) }
            self.deliveries = [:]
            try await self.reload()
        }
    }

    private func invite(_ email: String, role: ShareRole) async throws {
        if let delivery = try await carrier.share(sessionID: sessionID, email: email, role: role) { deliveries[email] = delivery }
    }

    @discardableResult
    private func run(_ work: @escaping () async throws -> Void) async -> Bool {
        guard !busy else { return false }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await work()
            return true
        } catch {
            problem = ShareProblemRules.map(error: error).message
            // Gone only when the session itself cannot be read: a refused address or person is not that.
            do { try await reload() } catch { if ShareProblemRules.map(error: error) == .accessRemoved { gone() } }
            return false
        }
    }
}

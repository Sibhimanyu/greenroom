//
//  CrewLink.swift
//  Greenroom
//
//  The Mac console's side of the crew's notes and messages beyond what `CoHostService` already pulls: it reads `crew.json` (the
//  file `CrewStore` writes after every pull, and says so with `CrewStore.didChange`), keeps what the host has read, and sends
//  the host's private messages and note reactions to the service with the host key. It does not write `crew.json` (the service's
//  store does); a message sent here shows at once from `pending` and is the same record once the pull brings it (merged by id).
//  The code and host key come from `QuestionsService.credentials`, the same room `CoHostService` runs.
//
import Combine
import Foundation

@MainActor
final class CrewLink: ObservableObject {
    static let shared = CrewLink()

    private(set) var file = CrewRules.File()
    private var folder: URL?
    @Published private(set) var pending: [CrewRules.Message] = []
    @Published private(set) var readSeq: [String: Int] = [:]
    private var bag: Set<AnyCancellable> = []
    private let origin: String
    private let session: URLSession

    init(origin: String = QuestionsRules.serviceOrigin) {
        self.origin = origin
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c)
        NotificationCenter.default.publisher(for: CrewStore.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload(); self?.objectWillChange.send() }
            .store(in: &bag)
    }

    /// The session folder `crew.json` is read from; a different one is another session (nothing carried over).
    func use(folder new: URL?) {
        guard new != folder else { return }
        folder = new
        pending = []
        readSeq = [:]
        reload()
    }

    private func reload() {
        guard let folder else { file = CrewRules.File(); return }
        file = CrewRules.decode(try? Data(contentsOf: folder.appendingPathComponent(CrewRules.fileName)))
    }

    var connected: Bool { CoHostService.shared.canPostNotes && QuestionsService.shared.credentials != nil }

    func state(people: [CoHostRules.Person], peopleKnown: Bool) -> CrewMessagesState {
        let all = CrewMessagesRules.combined(file, pending: pending)
        let who = people.map { CrewRules.Who(id: $0.id, name: $0.name, role: $0.role) }
        var s = CrewMessagesState()
        s.messages = CrewMessagesRules.hostMessages(all)
        s.rows = CrewMessagesRules.rows(messages: all, people: who, peopleKnown: peopleKnown, readSeq: readSeq)
        s.connected = connected
        return s
    }

    /// An operator renamed the session (host stream event `title`): the name the host's own editing writes (`className`, shown in the
    /// console and used for what is saved next) becomes the new one, and the log says so. `CoHostService.handle` calls this.
    func handleTitle(_ event: CoHostRules.HostEvent, coordinator: CoordinatorController?) {
        guard let change = event.title, !change.byHost, let coordinator, coordinator.className != change.title else { return }
        coordinator.className = change.title
        coordinator.log(CoHostRules.renameLog(title: change.title, by: change.by))
    }

    /// The host is looking at this conversation: everything in it is read.
    func markRead(_ id: String) {
        let newest = CrewMessagesRules.newestSeq(CrewMessagesRules.combined(file, pending: pending), with: id)
        guard newest > (readSeq[id] ?? 0) else { return }
        readSeq[id] = newest
    }

    /// Sends a private message. Nil on success, else the sentence to show.
    func send(to id: String, text: String) async -> String? {
        let words = CrewMessagesRules.cleaned(text)
        guard let creds = QuestionsService.shared.credentials, CoHostService.shared.canPostNotes,
              let body = CrewRules.messageBody(cid: UUID().uuidString, to: id, text: words) else { return "The crew link is not up yet." }
        guard let (data, status) = await call(creds, ["message"], body) else { return "Could not reach the service. Try again." }
        guard (200..<300).contains(status) else { return Self.problem(data) ?? "The message did not go through." }
        if case .message(let m)? = CrewRules.decodeRecordAnswer(data) { pending.append(m) }
        return nil
    }

    /// The host gives a reaction to a note, or takes it back. Nil on success. The record comes back through the pull.
    func react(note id: String, reaction: String, on: Bool) async -> String? {
        guard let creds = QuestionsService.shared.credentials, CoHostService.shared.canPostNotes,
              let body = CrewRules.reactBody(cid: UUID().uuidString, reaction: reaction, on: on) else { return "The crew link is not up yet." }
        guard let (data, status) = await call(creds, ["note", id, "react"], body) else { return "Could not reach the service. Try again." }
        guard (200..<300).contains(status) else { return Self.problem(data) ?? "The reaction did not go through." }
        return nil
    }

    private static func problem(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }

    private func call(_ creds: (code: String, hostKey: String, teamCode: String), _ path: [String], _ json: Data) async -> (Data, Int)? {
        guard let url = CoHostRules.url(origin: origin, code: creds.teamCode, path: path) else { return nil }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.setValue(creds.hostKey, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json
        guard let (data, response) = try? await session.greenroomData(for: request) else { return nil }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

//
//  LabLiveSession.swift
//
//  The one owner of a session's life in the Mac app (docs/specs/lab-crew.md CR39 step 2): which laptop is open, its name
//  and website, starting its laptops, trying one again, leaving and ending. The connections to the laptops are behind
//  `LabSessionConnections` (`LabLaptopSessions`); what is recorded on this Mac is `LabTake`.
//
import Combine
import Foundation

/// What a session asks of the laptops' connections.
@MainActor
protocol LabSessionConnections: AnyObject {
    var rows: [LabLaptopRow] { get }
    /// One session on these rows of the lab's laptops.
    @discardableResult func start(_ ids: [String], name: String, website: String, crew: [(email: String, role: LabLiveRole)]) async -> Bool
    func start(_ id: String) async
    func end(_ id: String) async
    func endSession() async
    func dismiss(_ id: String)
    func refresh() async
}

extension LabLaptopSessions: LabSessionConnections {}

@MainActor
final class LabLiveSession: ObservableObject {
    /// The laptop the session window shows.
    @Published var shown: String?
    /// The side panel's open segment (CR47): Crew at the start, and the choice stays while the session lasts.
    @Published var panel = LabPanelTab.crew
    /// Notes written while nothing records, by laptop: on screen only, and gone with the session.
    @Published var unsaved: [String: [LabSessionNote]] = [:]
    private let connections: LabSessionConnections
    /// What the start sheet asked for, until the recording has a name and the laptop can open a website.
    @Published private var pendingName: String?
    private var website: (url: String, ids: Set<String>)?

    init(connections: LabSessionConnections) { self.connections = connections }

    /// Start on the booked laptops. The name goes on the first recording; the website opens once a laptop can.
    func start(name: String, website typed: String, ids: [String], crew: [LabCrewInvite] = []) {
        pendingName = LabRenameRules.cleaned(name)
        let site = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let lab = ids.filter { id in connections.rows.contains { $0.id == id && !$0.paired && $0.lab != nil } }
        // The lab's laptops open the website themselves, by the server's order; a paired one is asked from here.
        let own = Set(ids).subtracting(lab)
        website = site.isEmpty || own.isEmpty ? nil : (site, own)
        if !lab.isEmpty { Task { await connections.start(lab, name: pendingName ?? "", website: site, crew: crew.map { ($0.email, $0.role) }) } }
    }

    /// The laptops of this session: the lab's that are running, and the one shown.
    var laptopIDs: [String] {
        var ids = connections.rows.filter { $0.lab != nil && $0.phase != .idle }.map(\.id)
        if let shown, !ids.contains(shown) { ids.append(shown) }
        return ids
    }

    func retry(_ id: String) {
        connections.dismiss(id)
        Task { await connections.refresh(); await connections.start(id) }
    }

    /// Leaves one laptop: a lab laptop is given back.
    func leave(_ id: String) { Task { await connections.end(id) } }

    /// End session: every lab laptop of it is given back.
    func end() {
        pendingName = nil
        website = nil
        panel = .crew
        unsaved = [:]
        Task { await connections.endSession() }
    }

    // MARK: Its name and website

    /// The name, once, for the first recording.
    func claimName() -> String? {
        defer { pendingName = nil }
        return pendingName
    }

    /// For "Live now".
    func name(recorded: String?) -> String { [pendingName, recorded].compactMap { $0 }.first { !$0.isEmpty } ?? "Session" }

    /// "Checkout test · Design lab".
    func title(recorded: String?, lab: String?) -> String {
        [pendingName ?? recorded, lab].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    func wantsWebsite(on id: String) -> Bool { website?.ids.contains(id) == true }

    /// Opens the website on `id` if it is waiting for it. `open` answers why the laptop refused, which is returned.
    func openWebsite(on id: String, canOpen: Bool, open: (String) -> String?) -> String? {
        guard var waiting = website, waiting.ids.contains(id), canOpen else { return nil }
        let refused = open(waiting.url)
        waiting.ids.remove(id)
        website = waiting.ids.isEmpty ? nil : waiting
        return refused
    }
}

import Foundation

/// Sharing, stood in for: nothing is uploaded or asked. Each thing that can go wrong is a switch.
@MainActor final class RoomSendStandIn: RoomSendBackend {
    var signedIn = true
    var account: String? = "one"
    var connection = RoomSendConnection.connected
    var anyoneOffered = false
    var records: [String: ShareRecord] = [:]
    var edited = false
    var cut = "edit 1"
    /// By file name, where a recording's edit differs.
    var cuts: [String: String] = [:]
    /// Each time people were handed over.
    var shared: [(folder: String, emails: [String])] = []
    var refusesShare = false
    var refusal: String?
    var renderFails = false
    var updateFails = false
    var offline = false
    var writing: Set<URL> = []
    var open: Set<String> = []
    var duringRender: (() -> Void)?
    var duringOn: (() -> Void)?
    /// Asked at each hand-over of people, before it is taken.
    var onShare: ((URL, [String]) -> Void)?
    /// An edit takes this many turns to write.
    var turns = 0

    func refreshConnection() {}
    /// What looking again finds: the connection afterwards, and the reason it gives.
    var found: (connection: RoomSendConnection, why: String?)?
    /// Looking takes this long.
    var lookTakes: UInt64 = 0
    var looks = 0
    func lookAgain() async -> String? {
        looks += 1
        if lookTakes > 0 { try? await Task.sleep(nanoseconds: lookTakes) }
        guard let found else { return nil }
        connection = found.connection
        return found.why
    }
    func connect() {}
    func record(for folder: String) -> ShareRecord? { records[folder] }
    func uploading(_ folder: String) -> Double? { nil }
    func problem(_ folder: String) -> String? { refusal }
    func share(folder: URL, title: String, length: Double?, emails: [String]) {
        guard !refusesShare else { return refusal = "Not now." }
        refusal = nil
        onShare?(folder, emails)
        shared.append((folder.path, emails))
        var record = records[folder.path] ?? ShareRecord(folderPath: folder.path, title: title, recipients: [], role: .viewer,
                                                         note: "", options: ShareOptions())
        record.recipients += emails.filter { !record.recipients.contains($0) }
        record.sessionID = "s:" + folder.lastPathComponent
        record.jobOpen = true
        records[folder.path] = record
    }
    func remove(_ email: String, folder: String) { records[folder]?.recipients.removeAll { $0 == email } }
    func turnOff(folder: String) { records[folder]?.recipients = [] }
    func link(sessionID: String) -> String? { "https://example.test/session/?id=" + sessionID }
    func isEdited(_ file: URL) -> Bool { edited }
    func writeEdit(of file: URL, to destination: URL) async throws {
        struct Broken: Error {}
        let now = cuts[file.lastPathComponent] ?? cut
        duringRender?()
        for _ in 0..<turns { await Task.yield() }
        try Task.checkCancellation()
        if renderFails { throw Broken() }
        try Data(now.utf8).write(to: destination)
    }
    func whenIdle(_ folder: String) async {
        guard !offline, records[folder]?.jobOpen == true else { return }
        records[folder]?.jobOpen = false
        records[folder]?.lastUpdated = Date()
    }
    func update(folder: String) async -> Bool { !updateFails }
    func playEdit(folder: String) async {}
    func anyoneOn(sessionID: String) async throws -> String {
        if offline { throw URLError(.notConnectedToInternet) }
        duringOn?()
        open.insert(sessionID)
        return "https://example.test/watch/#" + sessionID
    }
    func anyoneOff(sessionID: String) async throws {
        if offline { throw URLError(.notConnectedToInternet) }
        try Task.checkCancellation()
        open.remove(sessionID)
    }
    func watchers(folder: String) -> (emails: Set<String>, web: Int?) { (Set(records[folder]?.recipients ?? []), 0) }
    func stopSharing(folder: String) async throws {
        if offline { throw URLError(.notConnectedToInternet) }
        records[folder]?.recipients = []
    }
    func rename(folder: URL, to name: String) {}
    func isBeingWritten(_ file: URL) -> Bool { writing.contains(file) }
    var team: [RoomSend.Teammate] = []
    var teamAsks = 0
    func team(sessionID: String) async -> [RoomSend.Teammate] {
        teamAsks += 1
        return team
    }

    /// A recording shared with you: whose it is, and the edits handed back (`RoomAfterTests`).
    var back: RoomSendBack?
    var sentBack: [URL] = []
    func sendBack(folder: String) -> RoomSendBack? { back }
    func sendBack(folder: String, take: URL, video: URL, length: Double?) async -> Bool {
        sentBack.append(take)
        return true
    }

    static func record(_ folder: String, session: String) -> ShareRecord {
        var record = ShareRecord(folderPath: folder, title: "Talk", recipients: [], role: .viewer, note: "",
                                 options: ShareOptions())
        record.sessionID = session
        record.lastUpdated = Date()
        return record
    }
}

//
//  RoomSessionsShare.swift
//  Greenroom Rooms
//
//  `RoomSender`'s door in the app: the sharing that exists (`ShareController` and its engine), none of its screens.
//

import Foundation

@MainActor final class RoomShareBackend: RoomSendBackend {
    /// Made on first use: before that, nothing of sharing has been touched.
    private var sharing: ShareController { ShareController.shared }

    var signedIn: Bool { AccountStore.shared.isSignedIn }
    var account: String? { AccountStore.shared.owner?.id }

    var connection: RoomSendConnection {
        switch sharing.connection {
        case .unknown: return .unknown
        case .notSetUp: return .notSetUp
        case .notConnected: return .notConnected
        case .connecting: return .connecting
        case .connected: return .connected
        }
    }

    func adopt(session: String, folder: String) -> Bool {
        guard let old = RoomSender.adoptable(session, among: sharing.records, to: folder),
              AccountRules.visible(owner: old.ownerID, current: AccountStore.shared.owner?.id),
              sharing.moveRecord(from: old.folderPath, to: folder) else { return false }
        return sharing.record(for: folder) != nil
    }

    func sendBack(folder: String) -> RoomSendBack? {
        guard let kept = sharing.receivedRecord(forFolder: folder),
              let row = LibraryClient.shared.rows.first(where: { $0.id == kept.sessionID }), !row.mine, row.canEdit
        else { return nil }
        var why = sharing.editLine(forSession: row.id)
        if why == nil && row.edit?.state != .active { why = "Your editing access is not ready yet. Try again in a moment." }
        if why == nil && row.cloud?.ready != true { why = "Their recording is still uploading. Try again in a moment." }
        return RoomSendBack(owner: row.ownerName, why: why)
    }

    func sendBack(folder: String, take: URL, video: URL, length: Double?) async -> Bool {
        if sharing.connection == .unknown { await sharing.refreshConnection() }
        let held = SharedVideoUpdater.folder.appendingPathComponent("\(UUID().uuidString).mp4")
        do {
            try FileManager.default.createDirectory(at: SharedVideoUpdater.folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: video, to: held)
        } catch { return false }
        let number = TimeMapRules.takeNumber(of: take, takes: TimeMapExport.sessionTakes(around: take),
                                             mapping: TimeMapExport.takeMapping(around: take))
        // Kept and resumed by the upload itself until it is there.
        if sharing.sendRender(file: held, folder: folder, lengthSeconds: length,
                              auto: RenderAuto(takeFile: take.lastPathComponent, takeNo: number ?? 1)) { return true }
        try? FileManager.default.removeItem(at: held)
        return false
    }

    func refreshConnection() { Task { await sharing.refreshConnection() } }
    func lookAgain() async -> String? {
        // A reason left from earlier would be read as this look's.
        sharing.problem = nil
        await sharing.refreshConnection()
        guard signedIn else { return ShareProblem.signedOut.message }
        return sharing.connection == .unknown ? sharing.problem?.message : nil
    }
    func connect() { sharing.connectWorkDrive() }
    func gone(folder: String) -> RoomGone {
        let video = sharing.cloudGone(folder: folder)
        let youtube = sharing.libraryRow(forFolder: folder, rows: LibraryClient.shared.gridRows)?.youtubeGone == true
        return RoomGone(video: video, youtube: youtube)
    }
    func startNewCopy(folder: String, title: String, length: Double?) async -> Bool {
        // Right after a launch nothing has asked yet.
        if sharing.connection == .unknown { await sharing.refreshConnection() }
        return sharing.startNewCopy(folder: folder, title: title, length: length)
    }
    func record(for folder: String) -> ShareRecord? { sharing.record(for: folder) }
    func uploading(_ folder: String) -> Double? { sharing.uploadFraction(for: folder) }
    func problem(_ folder: String) -> String? { sharing.shareProblems[folder] }

    func share(folder: URL, title: String, length: Double?, emails: [String]) {
        let request = ShareRequest(folder: folder, title: title, lengthSeconds: length)
        sharing.share(request, people: emails.map { (email: $0, role: .viewer) }, note: sharing.record(for: folder.path)?.note ?? "",
                    options: sharing.record(for: folder.path)?.options ?? ShareOptions())
    }

    func remove(_ email: String, folder: String) {
        guard let record = sharing.record(for: folder) else { return }
        sharing.removePerson(email, from: record)
    }

    func turnOff(folder: String) {
        if sharing.job?.folderPath == folder { sharing.cancelJob() }
        else { JobCenter.shared.cancel(ShareController.jobID(folder)) }
        if let record = sharing.record(for: folder) { sharing.stopSharingKeepCloud(record) }
    }

    func link(sessionID: String) -> String? {
        ShareModalRules.pageLink(origin: QuestionsRules.serviceOrigin, sessionID: sessionID)
    }

    func isEdited(_ file: URL) -> Bool { RoomEditRender.needsMaking(take: file) }
    func hasOwnEdit(_ file: URL) -> Bool { RoomEditRender.hasEdit(take: file) }

    func writeEdit(of file: URL, to destination: URL) async throws {
        try await writeEdit(of: file, to: destination, progress: { _ in })
    }

    func writeEdit(of file: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        // Every change taken back: the link goes back to the recording. An edit that can't be read throws.
        try await RoomEditRender.writeCopy(of: file, to: destination, onProgress: progress)
    }

    func whenIdle(_ folder: String) async {
        // Right after a launch nothing has asked yet, and a send with no answer would be refused.
        if sharing.connection == .unknown { await sharing.refreshConnection() }
        while !Task.isCancelled && JobCenter.shared.isActive(ShareController.jobID(folder)) {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    func update(folder: String) async -> Bool {
        await whenIdle(folder)
        sharing.updateCloud(folderPath: folder)
        // Open from the moment it is accepted, and carried on at the next launch.
        return sharing.record(for: folder)?.jobOpen == true
    }

    func playEdit(folder: String) async {
        await whenIdle(folder)
        guard let id = sharing.record(for: folder)?.sessionID else { return }
        await sharing.usePlay(sessionID: id, source: "export")
    }

    /// Off unless set by hand (plans/rooms/ANYONE-LINK-DEPLOY.md): the service has to be deployed first.
    var anyoneOffered: Bool { UserDefaults.standard.bool(forKey: "rooms.anyoneLink") }

    func anyoneOn(sessionID: String) async throws -> String {
        let data = try await anyone(sessionID, on: true)
        struct Made: Decodable { var token: String; var page: String? }
        let made = try JSONDecoder().decode(Made.self, from: data)
        // The service's own address for it: it says which look the page wears even once the link is off.
        let page = made.page.flatMap { $0.hasPrefix("/watch/") ? $0 : nil } ?? "/watch/#" + made.token
        return QuestionsRules.serviceOrigin + page
    }

    func anyoneOff(sessionID: String) async throws { _ = try await anyone(sessionID, on: false) }

    func watchers(folder: String) -> (emails: Set<String>, web: Int?) {
        let record = sharing.record(for: folder)
        let emails = Set((record?.recipients ?? []) + (record?.sharedWith ?? []))
        guard LibraryClient.shared.loaded, LibraryClient.shared.listProblem == nil else {
            // Never in the cloud: nobody can be watching, whatever the list would say.
            return (emails, record?.sessionID == nil ? 0 : nil)
        }
        return (emails, sharing.cloudStatus(forFolder: folder, rows: LibraryClient.shared.rows).sharedWith)
    }

    func stopSharing(folder: String) async throws {
        if sharing.job?.folderPath == folder { sharing.cancelJob() }
        else { JobCenter.shared.cancel(ShareController.jobID(folder)) }
        guard let record = sharing.record(for: folder) else {
            // Shared from another Mac: the web library knows, this one cannot stop it from here.
            if (watchers(folder: folder).web ?? 0) > 0 { throw ShareProblem.other("Turn off its link on the web first.") }
            return
        }
        try await sharing.endSharing(record)
    }

    func rename(folder: URL, to name: String) {
        LibrarySync.shared.rename(folder: folder, to: name)
        sharing.retitle(folder: folder.path, to: name)
    }

    func refreshDetails(folder: URL) {
        Task { [weak self] in
            guard let self else { return }
            await self.whenIdle(folder.path)
            guard self.signedIn, self.connection == .connected, let record = self.sharing.record(for: folder.path),
                  record.lastUpdated != nil, !record.jobOpen, !record.stopped, record.lastProblem == nil else { return }
            let options = record.options
            let scan = await Task.detached(priority: .utility) { ShareScanner.scan(folder: folder, options: options) }.value
            guard RoomSender.sendsNoVideo(scan.files, uploaded: record.uploaded) else { return }
            self.sharing.updateCloud(folderPath: folder.path)
        }
    }

    func isBeingWritten(_ file: URL) -> Bool {
        guard let marker = TakeMarkerStore.read(in: file.deletingLastPathComponent()) else { return false }
        return marker.pid == ProcessInfo.processInfo.processIdentifier && marker.file == file.lastPathComponent
    }

    func team(sessionID: String) async -> [RoomSend.Teammate] {
        guard case .ok(let data) = await AccountStore.shared.service.call(CrewInviteRules.sessionPath(sessionID, "team"))
        else { return [] }
        return RoomSendTeamRules.parse(data)
    }

    func anyoneState(sessionID: String) async -> Bool? {
        guard case .ok(let data) = await AccountStore.shared.service.call("/api/anylink/owner/" + sessionID) else { return nil }
        struct State: Decodable { var on: Bool }
        return try? JSONDecoder().decode(State.self, from: data).on
    }

    private func anyone(_ sessionID: String, on: Bool) async throws -> Data {
        struct Refused: Error {}
        let answer = await AccountStore.shared.service.call("/api/anylink/owner/" + sessionID, method: "POST",
                                                            json: Data(#"{"on":\(on)}"#.utf8))
        guard case .ok(let data) = answer else { throw Refused() }
        return data
    }
}

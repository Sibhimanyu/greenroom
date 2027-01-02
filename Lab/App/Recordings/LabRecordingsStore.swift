//
//  LabRecordingsStore.swift
//
//  What the Recordings place holds of the server's side: the list, the cards' pictures (in memory only), Recently
//  deleted, and rename and delete. The sessions on this Mac are the model's; `LabRecordingsRules` makes the one list.
//
import AppKit
import Combine
import Foundation

@MainActor
final class LabRecordingsStore: ObservableObject {
    @Published private(set) var cloud = LabCloudList()
    /// Why the WorkDrive part is missing or out of date.
    @Published private(set) var problem: String?
    @Published private(set) var loaded = false
    @Published private(set) var pictures: [String: CGImage] = [:]
    /// Recently deleted, while it is shown.
    @Published private(set) var trashed: [LabCloudRecording]?
    @Published var notice: String?

    let client: LabRecordingsClient
    private let signedIn: () -> Bool
    private let available: Bool
    private var asked = Set<String>()
    private var loading = false

    init(client: LabRecordingsClient, available: Bool = true, signedIn: @escaping () -> Bool) {
        self.client = client; self.available = available; self.signedIn = signedIn
    }

    convenience init(cloud: LabCloud) {
        self.init(client: LabRecordingsClient(service: cloud.account.client, origin: cloud.origin), available: cloud.available,
                  signedIn: { [weak account = cloud.account] in account?.signedIn == true })
    }

    /// Something is still on its way: the list is asked for again soon.
    var moving: Bool { (cloud.waiting?.isEmpty == false) || cloud.sessions.contains { !$0.ready && $0.upload != nil } }

    func load() async {
        guard available, signedIn() else { forget(); return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let list = try await client.list()
            guard signedIn() else { forget(); return }
            if list != cloud { cloud = list }
            problem = nil
        } catch let error as LabRecordingsError {
            if error == .signedOut { forget() } else { problem = error.words }
        } catch {}
        loaded = true
    }

    /// Signed out, or another account: nothing of the last one stays.
    func forget() {
        cloud = LabCloudList(); pictures = [:]; asked = []; trashed = nil; problem = nil; loaded = true
    }

    func loadPicture(_ recording: LabCloudRecording) async {
        guard let address = recording.cloud?.thumb, pictures[recording.id] == nil, !asked.contains(recording.id) else { return }
        asked.insert(recording.id)
        if let data = await client.picture(address), let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            pictures[recording.id] = image
        } else {
            asked.remove(recording.id)
        }
    }

    private func act(_ work: () async throws -> Void) async -> Bool {
        do { try await work(); return true }
        catch let error as LabRecordingsError { notice = error.words; return false }
        catch { notice = "That did not work. Try again."; return false }
    }

    @discardableResult
    func rename(_ recording: LabCloudRecording, to title: String) async -> Bool {
        let done = await act {
            do { try await client.rename(recording.id, to: title, rev: recording.rev ?? 0) }
            catch LabRecordingsError.refused(409, _, _) {
                throw LabRecordingsError.refused(status: 409, message: "Somebody else renamed it just now. Look at the new name, then try again.", code: "conflict")
            }
        }
        await load()
        return done
    }

    @discardableResult
    func delete(_ recording: LabCloudRecording) async -> Bool {
        let done = await act { try await client.trash(recording.id) }
        await load()
        return done
    }

    /// One still only on its laptop: it is deleted for good (CR33).
    func discard(_ recording: LabCloudRecording) async {
        _ = await act { try await client.deleteForGood(recording.id) }
        await load()
    }

    // MARK: Recently deleted

    func openTrash() { trashed = []; Task { await loadTrash() } }
    func closeTrash() { trashed = nil }

    func loadTrash() async {
        do {
            let list = try await client.trashed()
            if trashed != nil { trashed = list }
        } catch let error as LabRecordingsError { notice = error.words } catch {}
    }

    func restore(_ recording: LabCloudRecording) async {
        _ = await act { try await client.restore(recording.id) }
        await loadTrash()
        await load()
    }

    func deleteForGood(_ recording: LabCloudRecording) async {
        _ = await act { try await client.deleteForGood(recording.id) }
        await loadTrash()
    }
}

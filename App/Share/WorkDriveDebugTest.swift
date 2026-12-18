//
//  WorkDriveDebugTest.swift
//  Greenroom
//
//  DEBUG only (never shipped): a live check of every WorkDrive call sharing relies on, for the owner to run once the Zoho
//  admin has allowed Greenroom. Uses a made-up file, never a recording. Each line says what worked and, for a call that
//  failed, Zoho's own answer, which is what the UNVERIFIED notes in LiveWorkDriveClient need.
//
#if DEBUG
import Foundation

enum WorkDriveDebugTest {
    static func run(client: WorkDriveClient, signedIn: Bool) async -> [String] {
        var out: [String] = []
        func step<T>(_ name: String, _ body: () async throws -> T) async -> T? {
            do {
                let v = try await body()
                out.append("OK   \(name)")
                return v
            } catch {
                out.append("FAIL \(name): \(ShareProblemRules.map(error: error).message) [\(error)]")
                return nil
            }
        }
        guard signedIn else { return ["Sign in first."] }
        guard let user = await step("users/me", { try await client.currentUser() }) else { return out }
        out.append("     \(user.name) <\(user.email)> zuid \(user.zuid)")
        guard let mine = await step("My Folders id", { try await client.myFoldersID() }) else { return out }
        let name = "Greenroom test \(Int(Date().timeIntervalSince1970))"
        guard let folder = await step("create folder", { try await client.createFolder(name: name, parentID: mine) }) else { return out }
        let payload = Data("Greenroom test file, made up.\n".utf8)
        if let file = await step("upload small file", { try await client.upload(data: payload, name: "hello.txt", parentID: folder.id, overwrite: false) }) {
            _ = await step("upload again with overwrite", { try await client.upload(data: payload + payload, name: "hello.txt", parentID: folder.id, overwrite: true) })
            _ = await step("list folder (expect hello.txt)", { () -> String in
                let names = try await client.listChildren(folderID: folder.id).map(\.name)
                guard names.contains("hello.txt") else { throw ShareProblem.other("not listed: \(names)") }
                return names.joined(separator: ",")
            })
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("greenroom-debug-\(UUID().uuidString)")
            _ = await step("download (with Range if the server allows)", { () -> Int64 in
                let first = try await client.download(id: file.id, to: temp, resumeFrom: 0, control: TransferControl(), progress: { _ in })
                let resumed = try await client.download(id: file.id, to: temp, resumeFrom: min(5, first), control: TransferControl(), progress: { _ in })
                out.append("     whole \(first) bytes; resumed run ended at \(resumed) bytes")
                return resumed
            })
            try? FileManager.default.removeItem(at: temp)
        }
        _ = await step("shared with me list", { () -> Int in try await client.sharedWithMe().count })
        _ = await step("permissions of the test folder", { () -> Int in try await client.permissions(itemID: folder.id).count })
        _ = await step("trash the test folder", { try await client.trash(id: folder.id) })
        out.append("Share and remove-permission calls are not run here: they need a second person. Try Share on a real session with your own second email.")
        return out
    }
}
#endif

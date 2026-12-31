import XCTest

/// Random walks over recordings on disk, on throwaway folders: takes that appear and go, damaged files, Delete while
/// the list reads or a send is going, sending that fails, stops and is tried again, and the app quit in the middle.
/// By hand, more of them: `RECORDING_WALKS=2000 bash scripts/rooms-test.sh RoomRecordingWalkTests`.
@MainActor final class RoomRecordingWalkTests: XCTestCase {
    func testRandomWalksKeepEveryRecording() async throws {
        let environment = ProcessInfo.processInfo.environment
        let walks = environment["RECORDING_WALKS"].flatMap(Int.init) ?? 150
        let first = environment["ROOM_SEED"].flatMap(UInt64.init) ?? 1
        for seed in first..<(first + UInt64(walks)) {
            let world = try RecordingWorld(seed: seed)
            defer { world.remove() }
            for _ in 0..<50 {
                if let why = await world.step() {
                    return XCTFail("seed \(seed): \(why)\nsteps: \(world.story.joined(separator: " | "))")
                }
            }
            if let why = await world.end() {
                return XCTFail("seed \(seed), at the end: \(why)\nsteps: \(world.story.joined(separator: " | "))")
            }
        }
    }
}

@MainActor private final class RecordingWorld: RoomDeleteDoor {
    let home: URL
    let root: URL
    var service = RoomSendStandIn()
    var list: RoomRecordingList!
    var sender: RoomSender!
    var deleter: RoomRecordingDeleter!
    var story: [String] = []
    private var state: UInt64
    private var takes = 0
    private var question: (() -> Void)?
    private var stopAndDelete: (() -> Void)?
    private var askedFolder: URL?
    /// The question is not the first one: a yes to it stops the shares again, or turns the link off.
    private var again = false
    private var held: Set<String> = []
    private var copying: Set<String> = []
    /// Who was added and has not been taken off, by folder.
    private var promised: [String: Set<String>] = [:]
    private var presses: [String: Int] = [:]
    private var broke: String?
    private let edited: Bool

    init(seed: UInt64) throws {
        state = seed
        home = FileManager.default.temporaryDirectory.appendingPathComponent("recording-walk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Recordings"), withIntermediateDirectories: true)
        root = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).first)
        try Data("keep".utf8).write(to: home.appendingPathComponent("outside.mp4"))
        try Data("keep".utf8).write(to: root.appendingPathComponent("loose.mp4"))
        edited = seed % 2 == 0
        service.edited = edited
        service.anyoneOffered = true
        launch()
        newTake(recording: false)
        list.refresh()
    }

    func remove() { try? FileManager.default.removeItem(at: home) }

    private func roll(_ sides: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(sides))
    }

    /// A fresh run of the app over the same disk and the same sharing records.
    private func launch() {
        list = RoomRecordingList(roots: { [root] in [root] }, isRecording: { $0.pathExtension == "mp4" })
        let service = self.service
        sender = RoomSender { service }
        sender.settle = 0
        service.onShare = { [unowned self] folder, emails in handedOver(folder, emails) }
        deleter = RoomRecordingDeleter(list: list, sender: sender, door: self)
        deleter.page = .init(ask: { [unowned self] asked, yes in (question, again) = (yes, asked.title != "Delete this recording?") },
                             andStop: { [unowned self] in stopAndDelete = $0 },
                             row: { [unowned self] in
                                 askedFolder = $0.folder
                                 return ($0.folderName, "Today, 9:00", false)
                             })
        question = nil
        stopAndDelete = nil
    }

    // MARK: Rules at the moment something is done

    private func handedOver(_ folder: URL, _ emails: [String]) {
        for email in emails {
            let key = folder.path + " " + email
            presses[key, default: 0] -= 1
            if presses[key]! < 0 { broke = "sent to \(email) more often than it was asked" }
        }
        guard edited, !emails.isEmpty || service.anyoneOffered else { return }
        for take in videos(folder) {
            let made = try? String(contentsOf: RoomSender.editedFile(of: take), encoding: .utf8)
            let latest = service.cuts[take.lastPathComponent] ?? service.cut
            if made != latest || RoomSender.isBehind(take) { broke = "handed over while the video was \(made ?? "not there"), not \(latest); \(take.lastPathComponent) in \(videos(folder).map(\.lastPathComponent)) emails \(emails)" }
        }
    }

    func use(of folder: URL) -> RoomFolderUse {
        RoomFolderUse(held: held.contains(folder.lastPathComponent), copying: copying.contains(folder.lastPathComponent))
    }
    let clipFiles: @Sendable (URL) -> [URL] = { _ in [] }
    func hasCloudCopy(_ folder: String) -> Bool { service.records[folder]?.lastUpdated != nil }

    private func mayGo(_ folder: URL) {
        if held.contains(folder.lastPathComponent) { broke = "deleted a recording being made" }
        if copying.contains(folder.lastPathComponent) { broke = "deleted a recording being sent" }
        if RoomDeleteRules.beingRecorded(folder) { broke = "deleted a folder with a take open" }
        if folder.deletingLastPathComponent().resolvingSymlinksInPath().path != root.resolvingSymlinksInPath().path { broke = "trashed \(folder.path)" }
    }

    func trash(folder: URL) {
        mayGo(folder)
        drop(folder)
        try? FileManager.default.removeItem(at: folder)
    }

    func trash(files: [URL]) {
        guard let take = files.first else { return }
        let folder = take.deletingLastPathComponent()
        mayGo(folder)
        let stem = take.deletingPathExtension().lastPathComponent
        for file in files where !(file.path.hasPrefix(folder.path + "/") && file.lastPathComponent.contains(stem)) {
            broke = "\(file.lastPathComponent) is not \(stem)\u{2019}s"
        }
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    // MARK: The disk

    private func folders() -> [URL] { RoomSessionsScan.folders(in: [root]).sorted { $0.path < $1.path } }

    private func videos(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension == "mp4" }.sorted { $0.path < $1.path }
    }

    private func newTake(recording: Bool) {
        takes += 1
        let old = folders()
        // Mostly a folder of its own, as rooms record; now and then a second take in one, as older folders have.
        let folder = !old.isEmpty && roll(5) == 0 ? old[roll(old.count)] : root.appendingPathComponent("Take \(takes)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "t\(takes).mp4"
        if recording {
            TakeMarkerStore.write(TakeMarker(file: name, startedAt: Date(), pid: getpid()), in: folder)
            held.insert(folder.lastPathComponent)
        }
        try? Data("take \(takes)".utf8).write(to: folder.appendingPathComponent(name))
    }

    private func drop(_ folder: URL) {
        promised = promised.filter { URL(fileURLWithPath: $0.key).deletingLastPathComponent().path != folder.path }
    }

    private func damage(_ folder: URL, _ take: URL) {
        let files = [folder.appendingPathComponent("session.json"), RoomSender.waitingMark(of: take),
                     RoomSender.anyoneMark(of: take), folder.appendingPathComponent("\(take.deletingPathExtension().lastPathComponent).chat.json")]
        let file = files[roll(files.count)]
        // A damaged list of who waits cannot be read back.
        if file == files[1] { promised[take.path] = nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{ not".utf8).write(to: file)
    }

    private func subject(_ take: RoomRecordingFile) -> RoomSender.Subject {
        .init(file: take.file, name: take.folderName, length: 10,
              others: list.recordings.filter { $0.folder.path == take.folder.path && $0.id != take.id }.count, received: false)
    }

    private func any() -> RoomRecordingFile? {
        let all = list.recordings.sorted { $0.id < $1.id }
        return all.isEmpty ? nil : all[roll(all.count)]
    }

    // MARK: A step

    func step() async -> String? {
        let kind = roll(30)
        let email = ["maya@example.com", "arun@example.com"][roll(2)]
        var said = ""
        switch kind {
        case 0: newTake(recording: false); said = "a take appears"
        case 1: newTake(recording: true); said = "a take begins"
        case 2:
            for folder in folders() { TakeMarkerStore.remove(in: folder) }
            held = []
            said = "takes end"
        case 3:
            // Half written: a folder with no video yet.
            try? FileManager.default.createDirectory(at: root.appendingPathComponent("Half \(takes)"), withIntermediateDirectories: true)
            said = "a folder half written"
        case 4:
            if let take = any() { damage(take.folder, take.file); said = "a file in \(take.folderName) is damaged" }
        case 5:
            if let take = any() {
                drop(take.folder)
                try? FileManager.default.removeItem(at: roll(2) == 0 ? take.file : take.folder)
                said = "\(take.file.lastPathComponent) is removed in Finder"
            }
        case 6, 7: list.refresh(); said = "the list reads"
        case 8, 9:
            for _ in 0..<2000 where list.isReading { try? await Task.sleep(nanoseconds: 200_000) }
            said = "the read ends"
        case 10:
            if let take = any() {
                sender.rename(take.file, to: "Renamed", alone: subject(take).others == 0)
                list.rename(take.id, to: "Renamed")
                said = "rename \(take.file.lastPathComponent)"
            }
        case 11, 12, 13:
            if let take = any() {
                sender.open(subject(take))
                let ready = sender.card?.stage == .ready
                // A press the card refuses, saying why: the file is gone, or another recording has landed beside it.
                let there = FileManager.default.fileExists(atPath: take.file.path) && videos(take.folder).count == 1
                // One press, or the same twice before anything has moved.
                for _ in 0..<(roll(4) == 0 ? 2 : 1) {
                    if ready {
                        let key = take.folder.path + " " + email
                        presses[key] = 1
                        if there { promised[take.file.path, default: []].insert(email) }
                    }
                    sender.add(email)
                }
                said = "send \(take.file.lastPathComponent) to \(email)"
            }
        case 14:
            if let file = sender.subject?.file {
                sender.remove(email)
                // From the folder's share, when that is where they are.
                for video in videos(file.deletingLastPathComponent()) { promised[video.path]?.remove(email) }
                said = "take \(email) off"
            }
        case 15:
            if let file = sender.subject?.file {
                sender.turnOff()
                for video in videos(file.deletingLastPathComponent()) { promised[video.path] = nil }
                said = "turn the link off"
            }
        case 16:
            if let take = any() {
                sender.open(subject(take))
                sender.setAnyone(roll(3) > 0)
                said = "anyone for \(take.file.lastPathComponent)"
            }
        case 17:
            if let take = any(), edited {
                service.cuts[take.file.lastPathComponent] = "edit \(roll(1000))"
                sender.owe(subject(take))
                if roll(2) == 0 { sender.edited(subject(take)) }
                said = "an edit of \(take.file.lastPathComponent) is saved"
            }
        case 18: service.offline.toggle(); said = "offline \(service.offline)"
        case 19: service.renderFails.toggle(); said = "the drive is full \(service.renderFails)"
        case 20: service.updateFails.toggle(); said = "updates fail \(service.updateFails)"
        case 21:
            service.turns = roll(20)
            said = "edits take \(service.turns) turns"
        case 22:
            // What runs still belongs to a run that is gone: it can do nothing more.
            let old = service
            let next = RoomSendStandIn()
            (next.records, next.edited, next.cuts, next.anyoneOffered, next.open) = (old.records, old.edited, old.cuts, true, old.open)
            old.renderFails = true
            old.offline = true
            old.onShare = nil
            old.refusesShare = true
            service = next
            launch()
            list.refresh()
            copying = []
            said = "quit and open again"
        case 23:
            if let take = any() {
                sender.resume(subject(take))
                said = "resume \(take.file.lastPathComponent)"
            }
        case 24, 25:
            if let take = any() { deleter.ask(take.id); said = "delete \(take.file.lastPathComponent)?" }
        case 26, 27:
            if let yes = question {
                question = nil
                stopAndDelete = nil
                if again { askedFolder.map(drop) }
                yes()
                said = "yes"
            }
        case 28:
            // Asked for: its folder's people are taken off, whether or not the delete can then go on.
            if let go = stopAndDelete { question = nil; stopAndDelete = nil; askedFolder.map(drop); go(); said = "stop sharing and delete" }
        default:
            if let take = any() {
                if copying.remove(take.folderName) == nil { copying.insert(take.folderName) }
                said = "copying \(take.folderName) \(copying.contains(take.folderName))"
            }
        }
        if !said.isEmpty { story.append(said) }
        for _ in 0..<roll(6) { await Task.yield() }
        return broke ?? rules()
    }

    private func rules() -> String? {
        for file in [home.appendingPathComponent("outside.mp4"), root.appendingPathComponent("loose.mp4")]
        where (try? Data(contentsOf: file)) != Data("keep".utf8) { return "\(file.lastPathComponent) was touched" }
        if let card = sender.card, let file = sender.subject?.file {
            let record = service.records[file.deletingLastPathComponent().path]
            for person in card.people where person.state == "Can watch" {
                if record?.sharedWith.contains(person.email) != true { return "\(person.email) is shown as sent and was not" }
            }
        }
        return nil
    }

    /// Everything that goes on by itself ends, the list is read, and nothing is lost.
    func end() async -> String? {
        for _ in 0..<5000 where !sender.preparing.isEmpty { try? await Task.sleep(nanoseconds: 200_000) }
        if !sender.preparing.isEmpty { return "an edit is still being made" }
        await sender.settled()
        for _ in 0..<2000 where list.isReading { try? await Task.sleep(nanoseconds: 200_000) }
        list.refresh()
        for _ in 0..<2000 where list.isReading { try? await Task.sleep(nanoseconds: 200_000) }
        let onDisk = folders().flatMap(videos).map(\.lastPathComponent).sorted()
        let listed = list.recordings.map(\.file.lastPathComponent).sorted()
        if onDisk != listed { return "on disk \(onDisk), listed \(listed)" }
        for (path, emails) in promised {
            let take = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let kept = (try? JSONDecoder().decode([String: [String]].self,
                                                  from: Data(contentsOf: RoomSender.waitingMark(of: take))))?["one"] ?? []
            let there = service.records[take.deletingLastPathComponent().path]?.recipients ?? []
            for email in emails where !kept.contains(email) && !there.contains(email) {
                return "\(email) was added to \(take.lastPathComponent) and is neither there nor waiting"
            }
        }
        return broke ?? rules()
    }
}

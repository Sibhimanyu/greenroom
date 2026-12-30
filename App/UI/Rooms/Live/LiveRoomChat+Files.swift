//
//  LiveRoomChat+Files.swift
//  Greenroom Rooms
//
//  The open room's pictures, videos and files: choosing, dropping and pasting them, sending what waits over the box,
//  and the presses on one that came.
//

import AppKit
import AVFoundation

extension LiveRoomChat {
    func setUpFiles() {
        RoomChatFiles.cleanAtLaunch()
        ways.changed = { [weak self] in self?.changed() }
        ways.hostName = { [weak self] in self?.coordinator.zoomChatClient.myName ?? "Host" }
        ways.name = { [weak self] row in self.flatMap { $0.known.people[$0.picks.one(row)]?.name } }
        ways.saveFolder = { [weak self] in
            self?.coordinator.zoomChatBridge.saveDirectory
                ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        ways.toldEveryone = { [weak self] line, name, words, at in
            self?.coordinator.keepOneLinkChat(id: line, from: name, text: words, at: at, fromMe: name == "You")
        }
        ways.toldOlder = { [weak self] in self?.coordinator.tellOlderOneLinkPages(to: $0, from: $1, name: $2, kind: $3) }
        // A picked person\u{2019}s conversation stands for their row in the call.
        callFiles.present = { [weak self] in self.map { chat in Set(chat.people.map { chat.picks.callRow($0.id) ?? $0.id }) } ?? [] }
        callFiles.othersWant = { [weak self] in
            guard let self else { return false }
            return self.people.contains { !$0.id.hasPrefix("zoom:") && self.ways.canSend(to: $0.id) }
        }
        callFiles.fetchNow = { [weak self] in self?.ways.fetch($0) }
        callFiles.said = { [weak self] in self?.echoes.expect($0, for: "\(RoomChatWays.prefix)\($1)") }
        callFiles.answered = { [weak self] in self?.answered(name: $0.name, text: $0.text) }
        ways.add(callFiles)
        ways.add(GuestFileDesk.shared)
    }

    /// While a room is open it takes the call's files itself.
    func followFiles(_ present: [RoomPerson]) {
        if coordinator.roomIsOpen { callFiles.hook() }
    }

    func endFiles() {
        viewer.close()
        ways.end()
        callFiles.unhook()
        draft.files = []
    }

    /// Where a file written now would go, by the same rule as words: the first way there that can take it, and
    /// their hidden page quietly beside the call. `to` nil is everyone.
    var filePlan: (to: String?, quiet: String?, inZoom: Bool) {
        let plan = picks.plan(open: book.open, known: known.people, present: people)
        func row(_ way: RoomChatWay) -> String? {
            switch way {
            case .page(let row), .direct(let row): return row
            case .presenter(let person): return person
            case .call(let userID): return "zoom:\(userID)"
            case .everyone, .refused: return nil
            }
        }
        if case .everyone = plan.way { return (nil, nil, false) }
        let rows = [plan.way, plan.other].compactMap { $0.flatMap(row) }
        let to = rows.first { ways.canSend(to: $0) } ?? rows.first ?? book.open
        let inZoom = plan.marks && to?.hasPrefix("zoom:") == true
        return (to, inZoom ? plan.quiet : nil, inZoom)
    }

    var fileTarget: String? { filePlan.to }

    /// What is chosen stays with the conversation it was chosen in.
    func keepPending(for next: String?) {
        guard next != book.open else { return }
        pending[book.open ?? ""] = draft.files
        draft.files = pending[next ?? ""] ?? []
    }

    func wireFiles(_ actions: inout RoomActions) {
        actions.chatSendFile = { [weak self] in self?.choose([$0]) }
        actions.chatPickFile = { [weak self] in self?.pickFiles() }
        actions.chatPaste = { [weak self] in self?.paste(NSPasteboard.general) ?? false }
        actions.chatDropPending = { [weak self] id in self?.draft.files.removeAll { $0.id == id } }
        actions.chatSaveFile = { [weak self] in self?.save($0) }
        actions.chatSkipFile = { [weak self] in self?.skip($0) }
        actions.chatShowFile = { [weak self] id in
            guard case .saved(let url)? = self?.lines.first(where: { $0.id == id })?.file?.state else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        actions.chatCancelFile = { [weak self] in self?.ways.cancel($0) }
        actions.chatRetryFile = { [weak self] in self?.ways.retry($0) }
        actions.chatOpenFile = { [weak self] in self?.open($0) }
        actions.chatPlayer = { [weak self] id in
            guard let self, let held = self.ways.held(id) else { return nil }
            return RoomChatPlayer.make(self.ways.files.asset(for: held.content, type: held.media.type))
        }
    }

    private func save(_ id: String) {
        guard id.hasPrefix(RoomChatWays.prefix) else { source.save(id); return changed() }
        ways.save(id)
    }

    private func skip(_ id: String) {
        guard id.hasPrefix(RoomChatWays.prefix) else { source.skip(id); return changed() }
        ways.cancel(id)
    }

    private func open(_ id: String) {
        guard let file = lines.first(where: { $0.id == id })?.file, let media = file.media else { return }
        if file.state == .offered { return ways.fetch(id) }
        guard let held = ways.held(id) else { return }
        viewer.show(media, held.content, files: ways.files)
    }

    /// Put over the box, each checked first: too large is said before anything is sent.
    func choose(_ urls: [URL]) {
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            guard values?.isDirectory != true, let size = values?.fileSize,
                  let handle = try? FileHandle(forReadingFrom: url) else { continue }
            let head = (try? handle.read(upToCount: 64)) ?? Data()
            try? handle.close()
            add(RoomChatPending(name: url.lastPathComponent, kind: RoomChatMediaRules.sniff(head)?.kind ?? .file,
                                bytes: size, url: url), head: head)
        }
    }

    private func add(_ one: RoomChatPending, head: Data) {
        guard draft.files.count < RoomChatMediaRules.atOnce else { return failed(RoomChatMediaRules.tooManyWords) }
        if let why = ways.refusal(name: one.name, head: head, bytes: one.bytes, to: fileTarget) { return failed(why) }
        book.problem = nil
        draft.files.append(one)
        changed()
        still(one)
    }

    private func still(_ one: RoomChatPending) {
        guard one.kind != .file, let content = one.data.map(RoomChatContent.data) ?? one.url.map(RoomChatContent.file)
        else { return }
        let media = RoomChatMedia(id: one.id, name: one.name, kind: one.kind,
                                  type: one.kind == .video ? "video/mp4" : "image/png", bytes: one.bytes)
        Task { [weak self] in
            guard let self else { return }
            let image = await self.ways.files.poster(for: content, media: media).image
            if let index = self.draft.files.firstIndex(where: { $0.id == one.id }) { self.draft.files[index].poster = image }
        }
    }

    /// Command-V: files copied in Finder, or a picture. Words are left to the text field.
    func paste(_ board: NSPasteboard) -> Bool {
        guard ways.canSend(to: fileTarget) else { return false }
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            choose(urls)
            return true
        }
        guard board.string(forType: .string) == nil else { return false }
        var data = board.data(forType: .png)
        if data == nil, let tiff = board.data(forType: .tiff) {
            data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        }
        guard let data else { return false }
        add(RoomChatPending(name: "Picture.png", kind: .picture, bytes: data.count, data: data), head: data.prefix(64))
        return true
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Choose"
        panel.begin { [weak self] answer in
            MainActor.assumeIsolated {
                if answer == .OK { self?.choose(panel.urls) }
            }
        }
    }

    /// What waits over the box goes now. One that can\u{2019}t stays, with why.
    func sendPending() {
        let (target, quiet, inZoom) = filePlan
        // While others see the window nothing private is sent from it.
        guard !(window.isOut && book.open != nil) else { return }
        var kept: [RoomChatPending] = []
        var why: String?
        // Sent as a reply with no words: the first of them keeps what it answers.
        var quote = book.replyingTo.flatMap(fileQuote)
        for one in draft.files {
            let no = one.url.map { ways.send($0, to: target, quote: quote, quiet: quiet, inZoom: inZoom) }
                ?? ways.send(one.data ?? Data(), name: one.name, to: target, quote: quote, quiet: quiet, inZoom: inZoom)
            if let no {
                kept.append(one)
                why = no
            } else {
                quote = nil
                book.replyingTo = nil
            }
        }
        draft.files = kept
        if let why { book.problem = why }
        changed()
    }
}

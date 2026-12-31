//
//  RoomSessionsSendCard.swift
//  Greenroom Rooms
//
//  What the Send card says, decided from plain facts. `RoomSender` gathers them.
//

import Foundation

struct RoomSendFacts {
    var name: String
    var received = false
    /// Set for one you were given "can edit" on.
    var back: RoomSendBack? = nil
    var sentBack = false
    var beingWritten = false
    var signedIn = true
    var connection = RoomSendConnection.connected
    /// Other recordings in the same folder.
    var others = 0
    /// The folder's link shows another recording's edit, and only that.
    var anothersCopy = false
    /// The edit could not be made in this run.
    var gaveUp = false
    /// Asked only where the card has something to say about an edit.
    var edited: () -> Bool = { false }
    /// The link is behind the edit, and there is an edited video from before.
    var behind: () -> Bool = { false }
    var hasEditedVideo: () -> Bool = { false }
    /// Why nothing of this recording may be sent (an edit of it can't be read).
    var refusal: () -> String? = { nil }
    /// The cloud copy is finished and its video is the recording as it is edited now.
    var cloudHolds: () -> Bool = { false }
    /// Deleted in WorkDrive or on YouTube, as the service knows it.
    var gone = RoomGone()
    var record: ShareRecord?
    var copying: Double?
    var link: (String) -> String? = { _ in nil }
    var anyoneOffered = false
    /// Open to anyone, with its address when this Mac has it; nil when it is not.
    var anyoneLink: String?
    var anyoneWorking = false
    /// Waiting for the edit, by this account.
    var waiting: [String] = []
    var preparing = false
    var written: Int?
    var turningOn = false
    /// A Send is waiting to hear whether sharing can be reached.
    var looking = false
    var wrong: String?
    var problem: String?
    var linkCopied = false
    /// How far a copy being saved is, in words.
    var saving: String?
    var team: [RoomSend.Teammate] = []
    /// What has to be made differs from the recording by its reactions alone: the card never calls that an edit.
    var onlyReactions: () -> Bool = { false }

    var card: RoomSend {
        var card = RoomSend(name: name)
        let people = record?.recipients ?? []
        // Left on by an earlier switch: still shown, so it can be turned off.
        if anyoneOffered || anyoneLink != nil { card.anyone = .init(on: anyoneLink != nil, working: anyoneWorking) }
        if received {
            guard let back else {
                card.stage = .blocked("Someone sent you this. Only they can send it on.")
                return saved(card)
            }
            return saved(sendingBack(back, into: card))
        }
        if beingWritten {
            card.stage = .blocked("It is still being recorded or saved. Send it once that is done.")
            return card
        }
        if let why = refusal() {
            // Who has it already can still be seen and removed.
            card.stage = .blocked(why)
        } else if !signedIn { card.stage = .signedOut; return saved(card) }
        else { switch connection {
        case .notSetUp: card.stage = .notSetUp
        case .notConnected: card.stage = .connect(waiting: false)
        case .connecting: card.stage = .connect(waiting: true)
        // Not asked yet: a send finds out and says.
        case .unknown, .connected: card.stage = .ready
        } }
        // Nothing is written into a copy that was deleted: the card says so, and offers a new one.
        let deleted = gone.video && copying == nil && !preparing
        if card.stage == .ready && deleted {
            card.stage = .blocked(RoomGoneRules.cloudWords)
            card.offersUploadAgain = true
        }
        card.youtubeGone = card.stage == .ready && gone.youtube
        if card.stage == .ready && others > 0 {
            card.stage = .blocked(anothersCopy ? RoomSender.otherRecordingWords : people.isEmpty
                ? "This one shares its folder with other recordings, so a link would show them all. Save it as a file instead."
                : "Its link shows every recording saved in the same folder."
                    + (edited() || behind()
                        ? " Your edit is not sent to it: they can still play and download the recordings as they were made. "
                            + "Turn the link off to stop that." : ""))
        }
        if card.stage == .ready && others == 0 && (edited() || hasEditedVideo()) {
            if let record, record.lastUpdated != nil || record.uploaded.contains(where: RoomSender.isVideo)
                || (record.jobOpen && behind()), !cloudHolds() {
                card.offersEdit = !preparing && !turningOn && copying == nil
                    && (!record.jobOpen || record.stopped || record.lastProblem != nil)
                card.note = Self.owed(record, offered: card.offersEdit)
            } else {
                card.note = "They get your edit only. The original stays on this Mac, not in your cloud."
                if record?.lastUpdated != nil { card.note? += " Anyone who already downloaded an earlier copy keeps it." }
            }
        }
        // People waiting for an edit that failed: it is made again only when asked.
        if card.stage == .ready && gaveUp && !preparing && !waiting.isEmpty { card.offersEdit = true }
        if let record {
            card.people = people.map { email in
                RoomSend.Person(email: email, state: deleted ? RoomGoneRules.keepsAccess
                                    : Self.state(of: email, record: record, copying: copying != nil),
                                canRemove: record.sessionID != nil)
            }
            if !deleted && (!people.isEmpty || record.lastUpdated != nil) { card.link = record.sessionID.flatMap(link) }
        }
        // An edit that failed has its own button, "Send your edit".
        card.offersRetry = card.stage == .ready && record?.jobOpen == true && record?.stopped == false
            && record?.lastProblem != nil && copying == nil && !preparing && !turningOn && !card.offersEdit
        if let copying {
            card.progress = "Uploading to your cloud, \(Int(copying * 100))%. You can leave this page."
        } else if !deleted && record?.jobOpen == true && record?.stopped == false && record?.lastProblem == nil {
            card.progress = "Waiting to upload to your cloud. You can leave this page."
        }
        if !deleted, let anyoneLink, !anyoneLink.isEmpty { card.link = anyoneLink }
        card.people += waiting.filter { !people.contains($0) }.map {
            RoomSend.Person(email: $0, state: preparing ? "When your edit is ready" : "Not added yet", canRemove: true)
        }
        if preparing {
            // At 100 the file is written and only the sending is left to start.
            let far = written.map { $0 < 100 ? ", \($0)%" : "" } ?? ""
            card.progress = "Getting your edit ready\(far). You can leave this page."
                + (people.isEmpty && anyoneLink == nil ? "" : " Until then the link plays the earlier version.")
        }
        if turningOn && card.progress == nil { card.progress = "Turning the link on. You can leave this page." }
        if looking && card.progress == nil { card.progress = "Checking your connection\u{2026}" }
        card.problem = wrong ?? (deleted ? nil : Self.plain(problem ?? record?.lastProblem))
        card = saved(card)
        // A copy held for the reason the card is blocked with has been said.
        if case .blocked(let why) = card.stage, card.problem == why { card.problem = nil }
        card.linkCopied = linkCopied
        if card.stage == .ready { card.team = team }
        return onlyReactions() ? Self.withoutEdit(card) : card
    }

    /// Somebody else\u{2019}s recording that you can edit: your edit goes back to it.
    private func sendingBack(_ back: RoomSendBack, into card: RoomSend) -> RoomSend {
        var card = card
        let owner = back.owner.isEmpty ? "Someone" : back.owner
        if beingWritten {
            card.stage = .blocked("It is still being recorded or saved. Send it once that is done.")
        } else if let why = refusal() ?? back.why {
            card.stage = .blocked(why)
        } else if !edited() {
            card.stage = .blocked("\(owner) shared this with you, and you can edit it. After you edit it, you can send "
                                  + "your edit back from here.")
        } else if connection == .notConnected || connection == .connecting {
            card.stage = .connect(waiting: connection == .connecting)
            card.connectLine = "Connect your cloud first. Your edit goes back through it."
        } else if sentBack {
            card.stage = .blocked("Your edit is on its way to \(owner == "Someone" ? "their" : owner + "\u{2019}s") "
                                  + "recording. You can leave this page.")
        } else {
            card.stage = .blocked("\(owner) shared this with you. You can send your edit back to their recording.")
            card.offersEdit = !preparing
        }
        if preparing {
            let far = written.map { $0 < 100 ? ", \($0)%" : "" } ?? ""
            card.progress = "Getting your edit ready\(far). You can leave this page."
        }
        card.problem = wrong ?? problem
        return card
    }

    private static func withoutEdit(_ card: RoomSend) -> RoomSend {
        var card = card
        card.onlyReactions = true
        card.note = card.note.map(RoomSendReactionsOnly.said)
        card.progress = card.progress.map(RoomSendReactionsOnly.said)
        card.problem = card.problem.map(RoomSendReactionsOnly.said)
        if case .blocked(let why) = card.stage { card.stage = .blocked(RoomSendReactionsOnly.said(why)) }
        card.people = card.people.map { var p = $0; p.state = RoomSendReactionsOnly.said(p.state); return p }
        return card
    }

    private func saved(_ card: RoomSend) -> RoomSend {
        guard let saving else { return card }
        var card = card
        card.savingCopy = true
        card.progress = [saving + ".", card.progress].compactMap { $0 }.joined(separator: " ")
        return card
    }

    /// The cloud does not hold the edit: what people see now, and the way forward.
    private static func owed(_ record: ShareRecord, offered: Bool) -> String {
        var words = record.stopped ? "You stopped the copy, so your edit is not in your cloud."
            : "Your edit is not in your cloud yet."
        if record.lastUpdated == nil {
            words += " Nobody can watch it until it is."
        } else if record.uploaded.contains(where: RoomSender.isVideo) {
            words += " Anyone with the link still sees the earlier version, which may show what you removed."
        } else {
            words += " There is no video at the link until it is."
        }
        if offered { words += " Press Send your edit to send it." }
        return words
    }

    private static func plain(_ words: String?) -> String? {
        words.map { [ShareProblem.notConnected.message, ShareProblem.reconnect.message].contains($0)
            ? "Connect WorkDrive, then send again." : $0 }
    }

    private static func state(of email: String, record: ShareRecord, copying: Bool) -> String {
        let key = email.lowercased()
        let added = record.sharedWith.contains { $0.lowercased() == key }
        if let delivery = record.deliveries?[key], delivery.mail == .failed || delivery.mail == .notSetUp {
            return "The email did not go. Copy the link to them."
        }
        if added { return "Can watch" }
        return copying || record.jobOpen ? "When the upload finishes" : "Not added yet"
    }
}

/// The card's sentences about an edit, said for a video that only has its reactions drawn on.
enum RoomSendReactionsOnly {
    /// Whole phrases first: the last ones catch what is left.
    private static let swaps = [
        ("They get your edit only. The original stays on this Mac, not in your cloud.",
         "They get the video with its reactions. The file without them stays on this Mac."),
        (", which may show what you removed", ""),
        ("Your edit is not sent to it", "The video with reactions is not sent to it"),
        ("Press Send your edit to send it.", "Press Send the video to send it."),
        ("Getting your edit ready", "Getting your video ready"),
        ("your edit is ready", "your video is ready"),
        ("Your edit ", "Your video "), ("your edit ", "your video "),
        ("The edit could not", "The video could not"), ("edit only", "video only"),
        ("an edited video", "the video with reactions"), ("edited video", "video"),
    ]

    static func said(_ words: String) -> String {
        swaps.reduce(words) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

extension RoomSender {
    private func trouble(_ file: URL) -> String? {
        let words = [unkept.contains(file) && !waitingEmails(file).isEmpty ? Self.unkeptWords : nil, failed[file]]
            .compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    var card: RoomSend? {
        guard let subject else { return nil }
        let backend = backend()
        let file = subject.file
        var facts = RoomSendFacts(
            name: subject.name, received: subject.received, beingWritten: backend.isBeingWritten(file),
            signedIn: backend.signedIn, connection: backend.connection, others: owns(subject) ? 0 : subject.others,
            anothersCopy: anothersCopy(subject), gaveUp: unmade[file] != nil,
            edited: { backend.isEdited(file) }, behind: { Self.isBehind(file) },
            hasEditedVideo: { FileManager.default.fileExists(atPath: Self.editedFile(of: file).path) },
            refusal: {
                let folder = URL(fileURLWithPath: subject.folder)
                if RoomShareEditedOnly.ownerIsGone(folder), !RoomShareEditedOnly.mayRelease(folder),
                   !self.owns(subject) { return RoomShareEditedOnly.goneLine }
                return RoomEditRender.refusal(for: file) ?? RoomShareEditedOnly.hold(in: file.deletingLastPathComponent()).map {
                    RoomShareEditedOnly.said($0, sent: backend.record(for: subject.folder)?.lastUpdated != nil)
                }
            },
            cloudHolds: { Self.cloudHolds(file, backend.record(for: subject.folder)) },
            gone: backend.gone(folder: subject.folder), record: backend.record(for: subject.folder), copying: backend.uploading(subject.folder),
            link: backend.link, anyoneOffered: backend.anyoneOffered, anyoneLink: anyoneOpen(file)?.link,
            anyoneWorking: opening[file] != nil || closing[file] != nil, waiting: waitingEmails(file),
            preparing: making[file] != nil, written: written[file], turningOn: opening[file] != nil,
            looking: looking.contains(file), wrong: wrong,
            problem: trouble(file) ?? backend.problem(subject.folder), linkCopied: linkCopied,
            saving: copying(file), team: teamNow,
            onlyReactions: { backend.isEdited(file) && !backend.hasOwnEdit(file) })
        facts.back = subject.received ? backend.sendBack(folder: subject.folder) : nil
        facts.sentBack = sentBack.contains(file)
        return facts.card
    }
}

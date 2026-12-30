//
//  SessionMetadata.swift
//  Greenroom
//
//  What a class folder knows about itself beyond its files: the name the
//  teacher gave it, and where its recordings went. One `session.json` per
//  folder, next to the recordings, so the record travels with the files and
//  a folder copied elsewhere still knows its YouTube links.
//
//  The folder is never renamed on disk: the recorder and the clip pipeline refer to
//  it by path during a session, and a display title is what the teacher
//  actually wants to change.
//
import Foundation

struct SessionMetadata: Codable {
    struct Upload: Codable, Identifiable, Hashable {
        /// The recording's file name within the folder.
        var file: String
        var videoID: String
        var url: String
        var privacy: String
        var title: String
        var uploadedAt: Date
        /// The channel it went to (`YouTubeConnectedChannel.id`); nil on records from before several channels,
        /// which use the default channel.
        var channelID: String?
        var id: String { videoID }
    }

    /// A Cues card the teacher acted on. Written on Open or Send ONLY -
    /// never for a card that was merely shown, never a mention, a query or a
    /// word of the transcript. This is the class's own record of what it
    /// looked at, kept because "what was that book from Tuesday" is a real
    /// question.
    struct Link: Codable, Identifiable, Hashable {
        var kind: String
        var title: String
        var url: String
        /// "opened" | "sent"
        var action: String
        var at: Date
        var id: String { "\(url)#\(at.timeIntervalSince1970)" }
    }

    var title: String?
    /// The names someone gave this session's takes and clips, by file name
    /// (docs/specs/editor-redesign.md R12). No file is renamed on disk; a take
    /// or clip with no entry shows its default name. Optional so a folder
    /// written before this existed still reads.
    var names: [String: String]?
    /// For a session saved from the editor: the session folder and take it was edited from
    /// (docs/specs/editor-redesign.md R88), so that session's list shows this edit right after its take.
    /// Optional: older edits and every recorded session have none.
    var editedFrom: EditSource?
    /// The course this session belongs to, when something reliable says so.
    /// Nothing writes it yet; the suggested title reads it when present.
    var course: String?
    /// Takes that were recovered after the app stopped unexpectedly, by file name, with when
    /// (docs/specs/crash-safe-recording.md R9). Optional so older folders still read.
    var recovered: [String: Date]?
    /// A Greenroom Rooms recording, so its account row is saved as one (the rooms web app lists those). Nil
    /// everywhere else.
    var roomRecording: Bool?
    /// The number the service gave each take (its `rec.start` answer), by file name (live-truth D). The editor numbers takes by it.
    /// Optional so older folders still read.
    var takes: [LiveTruthRules.TakeRef]?
    var uploads: [Upload] = []
    var links: [Link] = []

    /// Which half of the app made this folder, recorded at the time rather
    /// than guessed afterwards.
    ///
    /// The guess was `presentation.mov` is here, so it is a Screen. That is
    /// right until the video goes, and the video goes for an ordinary reason:
    /// these files are ~290MB and a teacher clearing space keeps the notes
    /// and the report and deletes the tape. At that point the session stopped
    /// being what it was, which is not something a deleted file should be
    /// able to decide.
    ///
    /// Optional, and absence is not an error. Every folder made before this
    /// existed has no kind and is classified by the old rule, so nothing
    /// needed migrating and nothing on disk moved.
    ///
    /// Only Screenroom writes it. A class folder is created empty so the recorder has
    /// somewhere to put a clip, and `stop()` deletes it again if the session
    /// left nothing behind - writing a manifest into it at that moment would
    /// make every unrecorded morning leave a folder. A Green is therefore
    /// told by the absence of a mark, which is exactly what the old rule
    /// already said.
    var kind: String?
    /// "meeting" | "record" | "stage": the Home tab the take was made in (studio-recording R125). Older folders lack it.
    var mode: String?
    /// The account's row for this folder (one-truth Phase A): set when the row is made, so the grid joins by it, not by guessing.
    var library: LibraryLink?
    /// The person chose to keep this session only on this Mac (the adoption sheet): never asked again.
    var localOnly: Bool?
    /// A cloud deletion left this folder on the Mac.
    var deletedFromCloud: Bool?
    /// The former cloud link, kept only to recognize a later restore.
    var deletedCloudLink: LibraryLink?

    enum Kind: String {
        case screen
        /// Nothing writes this yet - see the note on `kind`. It exists so the
        /// reading side is symmetric and a future writer needs no new case.
        case green
        /// Home -> Record: the Webcam page's picture recorded with no
        /// meeting. Written when the recording starts, since unlike a class
        /// this folder exists only because something is being recorded.
        case recording
        /// Home -> Stage: the same pipeline as a recording, filed as a Presentation in Sessions.
        /// Stage folders made before this existed say kind "recording" and mode "stage" (SessionKind.of reads both).
        case stage
    }

    static let fileName = "session.json"

    static func url(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }

    static func load(in folder: URL) -> SessionMetadata {
        guard let data = try? Data(contentsOf: url(in: folder)),
              let decoded = try? JSONDecoder().decode(SessionMetadata.self, from: data) else {
            return SessionMetadata()
        }
        return decoded
    }

    @discardableResult
    func save(in folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: Self.url(in: folder), options: .atomic)) != nil
    }

    /// The upload record for one recording file, if it has been uploaded.
    func upload(for recording: URL) -> Upload? {
        uploads.last { $0.file == recording.lastPathComponent }
    }

    // MARK: Mutations

    /// Remembers an upload against the recording's folder. Loose legacy files
    /// at the root have no folder of their own and are not recorded.
    static func recordUpload(of recording: URL, videoID: String, url: String, privacy: String, title: String, channelID: String? = nil) {
        let folder = recording.deletingLastPathComponent()
        guard !SessionFolders.isRoot(folder) else { return }
        var metadata = load(in: folder)
        metadata.uploads.removeAll { $0.file == recording.lastPathComponent }
        metadata.uploads.append(Upload(file: recording.lastPathComponent, videoID: videoID, url: url,
                                       privacy: privacy, title: title, uploadedAt: Date(), channelID: channelID))
        metadata.save(in: folder)
    }

    static func updateUploadTitle(videoID: String, to title: String, in folder: URL) {
        var metadata = load(in: folder)
        guard let index = metadata.uploads.firstIndex(where: { $0.videoID == videoID }) else { return }
        metadata.uploads[index].title = title
        metadata.save(in: folder)
    }

    /// After the video is deleted on YouTube: the recording goes back to
    /// never having been uploaded, so Upload is offered again.
    static func forgetUpload(videoID: String, in folder: URL) {
        var metadata = load(in: folder)
        guard metadata.uploads.contains(where: { $0.videoID == videoID }) else { return }
        metadata.uploads.removeAll { $0.videoID == videoID }
        metadata.save(in: folder)
    }

    /// Remembers a link the teacher opened or sent during the class. The
    /// folder is created if the session has not written anything else yet.
    static func recordLink(in folder: URL, kind: String, title: String, url: String, action: String) {
        guard !SessionFolders.isRoot(folder) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var metadata = load(in: folder)
        // The same link opened and then sent is one entry with the later action.
        metadata.links.removeAll { $0.url == url }
        metadata.links.append(Link(kind: kind, title: title, url: url, action: action, at: Date()))
        metadata.save(in: folder)
    }

    /// The name someone gave this take or clip, if any.
    func name(for file: URL) -> String? { names?[file.lastPathComponent] }

    /// Names a take or clip (an empty name goes back to its default) in the
    /// folder it sits in. Loose legacy files at the root have no session.json and keep their defaults.
    static func setName(_ typed: String, for file: URL) {
        let folder = file.deletingLastPathComponent()
        guard !SessionFolders.isRoot(folder) else { return }
        var metadata = load(in: folder)
        metadata.names = TakeNames.setting(typed, for: file.lastPathComponent, in: metadata.names)
        metadata.save(in: folder)
    }

    /// The take or clip went to the Trash: forget its name.
    static func forgetName(for file: URL) {
        let folder = file.deletingLastPathComponent()
        var metadata = load(in: folder)
        guard metadata.names?[file.lastPathComponent] != nil else { return }
        metadata.names = TakeNames.removing(file.lastPathComponent, from: metadata.names)
        metadata.save(in: folder)
    }

    static func rename(folder: URL, to title: String) {
        var metadata = load(in: folder)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        metadata.title = trimmed.isEmpty ? nil : trimmed
        metadata.save(in: folder)
    }
}

//
//  RoomChatMedia.swift
//  Greenroom Rooms
//
//  Pictures and videos in the chat (plans/rooms/briefs/day-28-chat-media.md): what one is, what its first bytes say
//  it is, the limits, the words for it, and the shape of a way it travels. Everyone's may sit in the room's
//  temporary folder; a private one lives in memory only. Foundation only.
//

import Foundation

enum RoomChatMediaKind: String, Codable { case picture, video, file }

struct RoomChatMedia: Equatable {
    var id: String
    var name: String
    var kind: RoomChatMediaKind
    /// The MIME type, by the first bytes.
    var type: String
    var bytes: Int
    var width: Int? = nil
    var height: Int? = nil
    var seconds: Double? = nil
}

/// Where a file's bytes are. `file` is for Everyone's only; a private one is always `data`, and no way writes it to
/// a disk, a store or a log.
enum RoomChatContent: Equatable {
    case file(URL)
    case data(Data)

    var bytes: Data? {
        switch self {
        case .data(let data): return data
        case .file(let url): return try? Data(contentsOf: url, options: .mappedIfSafe)
        }
    }
}

/// What a file answers, when it was sent as a reply.
struct RoomChatQuote: Equatable {
    var name: String
    var text: String
    /// The answered line as the call takes it, when you are answering from this Mac.
    var call: ChatReplyRules.Answered? = nil
}

/// One file to send along one way.
struct RoomChatOutgoing {
    /// The message's id, the same for every reader.
    var line: String
    var media: RoomChatMedia
    var content: RoomChatContent
    /// The conversation: nil is everyone, else a `RoomPerson.id` ("zoom:…", "direct:…", "crew:…", "present:<seat>").
    /// Not nil means private.
    var to: String?
    var text: String
    /// Who sent it, when the Mac passes it on: the way leaves them out. nil is you.
    var from: String? = nil
    var fromName: String = "Host"
    var quote: RoomChatQuote? = nil
    var at = Date()
    /// The copy for a hidden page of one that went by the call.
    var inZoom = false
}

/// One that is coming in along a way.
struct RoomChatIncoming {
    var line: String
    var media: RoomChatMedia
    /// The sender's `RoomPerson.id` and name, as the Mac knows the seat, never as the message says.
    var from: String
    var fromName: String
    /// nil: to everyone. Else the conversation on the Mac it belongs to: the sender's id for one to you alone,
    /// "present:<seat>" for a presenter's team chat.
    var to: String?
    var text: String
    var quote: RoomChatQuote? = nil
    var at = Date()
}

enum RoomChatArrival {
    case coming(RoomChatIncoming)
    /// The call message a file of this line is.
    case inCall(line: String, id: String)
    /// It is there to be fetched: `fetch(line:)` asks for it.
    case offered(RoomChatIncoming)
    /// What it turned out to be, once its bytes are here.
    case became(line: String, media: RoomChatMedia)
    case progress(line: String, percent: Int)
    /// All of it. A way hands over `.data` (or what `RoomChatFiles.Incoming.finish` gave).
    case came(line: String, content: RoomChatContent)
    /// It will not come (stopped, refused, they left).
    case lost(line: String, why: String)
}

/// One way files travel: the call, guests' pages, presenters' pages, the service. Added to `RoomChatWays`.
@MainActor protocol RoomChatCarrier: AnyObject {
    /// Just now, along this way, to that conversation (nil: everyone who is on this way). False for an id that is
    /// not this way's, an older page, somebody who left.
    func canSend(to person: String?) -> Bool
    /// Files that are neither picture nor video.
    var takesOtherFiles: Bool { get }
    /// The most this way takes of that kind, in bytes.
    func limit(for kind: RoomChatMediaKind) -> Int
    /// `progress` 0...100; `done` once, nil when it went, else why.
    func send(_ out: RoomChatOutgoing, progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void)
    func stop(line: String)
    /// One this way offered.
    func fetch(line: String)
    /// Set by `RoomChatWays.add`.
    var arrived: ((RoomChatArrival) -> Void)? { get set }
}

extension RoomChatCarrier {
    var takesOtherFiles: Bool { false }
    func fetch(line: String) {}
    func limit(for kind: RoomChatMediaKind) -> Int { RoomChatMediaRules.limit(for: kind) }
}

enum RoomChatMediaRules {
    static let pictureLimit = 20 * 1_048_576
    static let videoLimit = 50 * 1_048_576
    static let atOnce = 10
    static let perMinute = 20
    /// Private files held in memory in one room.
    static let memoryLimit = 200 * 1_048_576
    /// One frame on a data channel.
    static let piece = 16 * 1024
    /// The longer side of a picture or video in the line, in points.
    static let lineSide: CGFloat = 240

    static let goneWords = "No longer here"
    static let notSentWords = "Not sent"
    static let tooManyWords = "Up to 10 at once."

    static func limit(for kind: RoomChatMediaKind) -> Int { kind == .video ? videoLimit : pictureLimit }

    /// What the first bytes say, 16 are enough (64 for a WebM). Anything else, SVG and HTML included, is nil and is
    /// never drawn.
    static func sniff(_ head: Data) -> (kind: RoomChatMediaKind, type: String)? {
        let b = [UInt8](head.prefix(64))
        func has(_ bytes: [UInt8], at: Int = 0) -> Bool {
            b.count >= at + bytes.count && Array(b[at ..< at + bytes.count]) == bytes
        }
        func has(_ text: String, at: Int = 0) -> Bool { has(Array(text.utf8), at: at) }
        if has([0xFF, 0xD8, 0xFF]) { return (.picture, "image/jpeg") }
        if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return (.picture, "image/png") }
        if has("GIF87a") || has("GIF89a") { return (.picture, "image/gif") }
        if has("RIFF") && has("WEBP", at: 8) { return (.picture, "image/webp") }
        if has("ftyp", at: 4), b.count >= 12 {
            switch String(decoding: b[8 ..< 12], as: UTF8.self) {
            case "heic", "heix", "heim", "heis", "hevc", "mif1", "msf1": return (.picture, "image/heic")
            case "qt  ": return (.video, "video/quicktime")
            case "isom", "iso2", "iso4", "iso5", "iso6", "mp41", "mp42", "avc1", "M4V ", "MSNV", "dash":
                return (.video, "video/mp4")
            default: return nil
            }
        }
        // EBML: WebM says so in its header; Matroska of any other kind is left as a file.
        if has([0x1A, 0x45, 0xDF, 0xA3]), head.prefix(64).range(of: Data("webm".utf8)) != nil {
            return (.video, "video/webm")
        }
        return nil
    }

    /// Why it cannot be sent, said before anything is. nil: it can.
    static func refusal(_ m: RoomChatMedia, limit: Int) -> String? {
        if m.bytes <= 0 { return "\(m.name) is empty." }
        guard limit > 0, m.bytes > limit else { return nil }
        let what = m.kind == .picture ? "Pictures" : m.kind == .video ? "Videos" : "Files"
        // Rounded up, so a file just over never reads as the limit itself.
        let size = (m.bytes + 1_048_575) / 1_048_576
        return "\(m.name) is \(size) MB. \(what) can be up to \(limit / 1_048_576) MB."
    }

    /// "Maya sent a picture".
    static func said(_ name: String, _ kind: RoomChatMediaKind) -> String {
        "\(name) sent \(kind == .picture ? "a picture" : kind == .video ? "a video" : "a file")"
    }

    /// The last part of a path, without control characters or leading dots, short enough for any disk.
    static func cleanName(_ raw: String, type: String = "") -> String {
        let last = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" }).last.map(String.init) ?? ""
        let plain = String(String.UnicodeScalarView(last.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        })).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        var name = plain.isEmpty ? "file" : plain
        if name.count > 80 {
            let ext = (name as NSString).pathExtension
            let keep = ext.isEmpty || ext.count > 8 ? "" : ".\(ext)"
            name = String(name.prefix(80 - keep.count)) + keep
        }
        // What it is decides the ending, not what it was called.
        let endings = ["image/jpeg": ["jpg", "jpeg"], "image/png": ["png"], "image/gif": ["gif"],
                       "image/webp": ["webp"], "image/heic": ["heic", "heif"], "video/mp4": ["mp4", "m4v", "mov"],
                       "video/quicktime": ["mov"], "video/webm": ["webm"]]
        if let ok = endings[type], !ok.contains((name as NSString).pathExtension.lowercased()) { name += ".\(ok[0])" }
        return name
    }

    /// "0:42".
    static func length(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The size a picture or video is drawn at: its own shape, at most `lineSide` high and `width` wide.
    static func drawn(_ media: RoomChatMedia, width: CGFloat) -> CGSize {
        let w = CGFloat(max(media.width ?? 4, 1)), h = CGFloat(max(media.height ?? 3, 1))
        let most = min(max(width, 1), 320)
        var size = CGSize(width: most, height: most * h / w)
        if size.height > lineSide { size = CGSize(width: lineSide * w / h, height: lineSide) }
        // A very long strip is still something to press.
        return CGSize(width: max(size.width.rounded(), 60), height: max(size.height.rounded(), 44))
    }
}

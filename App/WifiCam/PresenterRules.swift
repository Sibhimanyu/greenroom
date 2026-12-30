//
//  PresenterRules.swift
//  Greenroom
//
//  Stage mode's presenter page (docs/specs/stage-mode.md S3, S4, S6): the pure parts of the presenter routes on the
//  Wi-Fi camera's HTTPS listener. Which path is which route, whether the token is right, whether an upload may
//  start, what a presenter socket's messages mean. Foundation only; the tests compile this file as it is.
//

import Foundation

enum PresenterRoute: Equatable {
    case page, script, style
    case upload
    case slide(index: Int, width: Int)
    case socket
    /// POST /present/link?u=<link>: the Mac looks at the site's headers and says whether it can be framed.
    case link

    /// The one method each route answers.
    var method: String { self == .upload || self == .link ? "POST" : "GET" }
}

enum PresenterRules {
    /// S3.1: the biggest PDF taken. It goes to disk as it arrives, never into memory whole.
    static let maxUploadBytes = 200 * 1024 * 1024
    static let defaultSlideWidth = 1920
    static let slideWidthRange = 200...4096
    /// An upload that sends nothing for this long is dropped.
    static let uploadStallSeconds: Double = 20

    // S8: a connection that is not a socket is cut when it has been idle this long (no bytes received, no reply being
    // worked on). While a reply is pending it has its own, longer limit.
    static let idleSeconds: Double = 10
    /// Any request being answered (a page, a slide picture, a deck file).
    static let requestSeconds: Double = 30
    /// Looking at a pasted link.
    static let linkCheckSeconds: Double = 25
    /// One mirrored response, start to end.
    static let mirrorSeconds: Double = 180
    /// Unpacking and checking an uploaded deck or PDF, after its bytes arrived.
    static let uploadLoadSeconds: Double = 300
    /// A mirrored response bigger than this is cut (streamed, never held whole).
    static let mirrorMaxBytes = 300 * 1024 * 1024
    /// Uploads are refused when the disk has less than this free.
    static let minFreeDiskBytes: Int64 = 2 * 1024 * 1024 * 1024

    /// Whether a non-socket connection is cut now. `workElapsed` is nil when no reply is pending (then idleness decides).
    static func shouldCut(idle: Double, uploading: Bool, workElapsed: Double?, workLimit: Double) -> Bool {
        if let workElapsed { return workElapsed > workLimit }
        return idle > (uploading ? uploadStallSeconds + 5 : idleSeconds)
    }

    /// An upload may start only when none is being handled and the disk has room. Nil = go ahead.
    static func uploadRefusal(busy: Bool, freeBytes: Int64?) -> (status: Int, text: String)? {
        if busy { return (409, "Another upload is still being handled. Try again in a moment.") }
        if let freeBytes, freeBytes < minFreeDiskBytes { return (507, "This Mac has less than 2 GB of disk space free, so it cannot take the file.") }
        return nil
    }

    /// The presenter route a path names, or nil when it is not one of them (query is read separately).
    static func route(path: String, query: [String: String] = [:]) -> PresenterRoute? {
        switch path {
        case "/present", "/present/": return .page
        case "/present.js": return .script
        case "/present.css": return .style
        case "/present/upload": return .upload
        case "/present/ws": return .socket
        case "/present/link": return .link
        default: break
        }
        let prefix = "/present/slide/", suffix = ".png"
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return nil }
        let digits = path.dropFirst(prefix.count).dropLast(suffix.count)
        guard !digits.isEmpty, digits.count <= 5, digits.allSatisfy({ $0 >= "0" && $0 <= "9" }), let n = Int(digits) else { return nil }
        let w = query["w"].flatMap { Int($0) } ?? defaultSlideWidth
        return .slide(index: n, width: min(max(w, slideWidthRange.lowerBound), slideWidthRange.upperBound))
    }

    /// S6: every presenter route and the socket need the presenter token (`k`), compared in constant time.
    static func authorized(query: [String: String], token: String) -> Bool {
        WifiCamWire.tokensMatch(query["k"], token)
    }

    /// The address the presenter opens: https://<ip>:<httpsPort>/present?k=<token>
    static func pageURL(ip: String, httpsPort: UInt16, token: String) -> URL? {
        URL(string: "https://\(ip):\(httpsPort)/present?k=\(token)")
    }

    enum UploadVerdict: Equatable {
        case ok(length: Int)
        /// (status, words for the person)
        case refuse(status: Int, text: String)
    }

    /// Whether an upload with this Content-Length header may start.
    static func uploadVerdict(contentLength: String?) -> UploadVerdict {
        guard let contentLength else { return .refuse(status: 411, text: "The file's size was not given.") }
        guard let n = Int(contentLength.trimmingCharacters(in: .whitespaces)), n > 0 else {
            return .refuse(status: 400, text: "The file is empty.")
        }
        guard n <= maxUploadBytes else {
            return .refuse(status: 413, text: "That file is over \(maxUploadBytes / 1024 / 1024) MB. Export a smaller PDF.")
        }
        return .ok(length: n)
    }

    /// A PDF starts with %PDF- (a few bytes of junk before it are allowed, as readers do).
    static func looksLikePDF(_ firstBytes: Data) -> Bool {
        let magic = Data("%PDF-".utf8)
        return firstBytes.prefix(1024).range(of: magic) != nil
    }

    /// What the presenter page says over its socket.
    enum Message: Equatable {
        case goTo(Int)
        /// S13.4: Stop pressed; S13.5: `hello` = they started again.
        case stop
        case hello
        case phone(WifiCamWire.PhoneMessage)   // config, ping, note, bye (the link stream uses the camera's encoder messages)
    }

    static func parse(_ text: String) -> Message {
        if let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let type = obj["type"] as? String {
            switch type {
            case "goto":
                let n = (obj["slide"] as? Int) ?? Int((obj["slide"] as? Double) ?? -1)
                return n >= 0 && n < 100_000 ? .goTo(n) : .phone(.unknown)
            case "stop": return .stop
            case "hello": return .hello
            default: break
            }
        }
        return .phone(WifiCamWire.parsePhoneMessage(text))
    }

    /// The Mac to the page: a card over the slides (the projector's top layer), or nil to clear it.
    static func overlayMessage(title: String?, body: String?) -> String {
        cardMessage(kind: "card", card: (title != nil || body != nil) ? ["title": title ?? "", "body": body ?? ""] : nil)
    }

    /// S9: one kind of card on the top layer. `kind` is "card" (title and body), "question" (text, name) or "join"
    /// (address, code, qr = a data URL of the QR code's PNG); a nil card clears that kind. Kinds are independent, so a
    /// question and the join card can both be up.
    static func cardMessage(kind: String, card: [String: String]?) -> String {
        var o: [String: Any] = ["type": "overlay"]
        if kind != "card" { o["kind"] = kind }   // no kind = the generic card
        o["card"] = card.map { $0 as Any } ?? NSNull()
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }

    static func questionCard(_ q: StageCards.Question) -> [String: String] {
        // `noName`: a room team's own question, which the page draws with no name line.
        ["text": q.text, "name": q.name].merging(q.noAskerLine ? ["noName": "1"] : [:]) { a, _ in a }
    }

    static func joinCard(_ j: StageCards.Join) -> [String: String] {
        var c = ["address": j.address, "code": j.code]
        if let png = j.qrPNG { c["qr"] = "data:image/png;base64," + png.base64EncodedString() }
        return c
    }

    /// The Mac to the page: how many slides the deck has.
    static func deckMessage(count: Int) -> String { #"{"type":"deck","count":\#(max(0, count))}"# }
}

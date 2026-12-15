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
    /// GET /present/deck/<token>/<file>: a file of the uploaded HTML deck (the token is in the path so relative links keep it).
    case deck(token: String, path: String)
    case slide(index: Int, width: Int)
    case socket
    /// POST /present/link?u=<link>: the Mac looks at the site's headers and says whether it can be framed.
    case link
    /// GET /present/site/<token>/<path>: the mirror of the pasted site (one origin per session).
    case site(token: String, path: String)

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
        for (prefix, make) in [("/present/deck/", { PresenterRoute.deck(token: $0, path: $1) }), ("/present/site/", { PresenterRoute.site(token: $0, path: $1) })] {
            guard path.hasPrefix(prefix) else { continue }
            let rest = path.dropFirst(prefix.count)
            let token = rest.prefix { $0 != "/" }
            guard !token.isEmpty else { return nil }
            return make(String(token), String(rest.dropFirst(token.count + 1)))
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
        case phone(WifiCamWire.PhoneMessage)   // config, ping, note, bye (the link stream uses the camera's encoder messages)
    }

    static func parse(_ text: String) -> Message {
        if let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], obj["type"] as? String == "goto" {
            let n = (obj["slide"] as? Int) ?? Int((obj["slide"] as? Double) ?? -1)
            return n >= 0 && n < 100_000 ? .goTo(n) : .phone(.unknown)
        }
        return .phone(WifiCamWire.parsePhoneMessage(text))
    }

    /// The Mac to the page: a card over the slides (the projector's top layer), or nil to clear it.
    static func overlayMessage(title: String?, body: String?) -> String {
        var o: [String: Any] = ["type": "overlay"]
        if title != nil || body != nil { o["card"] = ["title": title ?? "", "body": body ?? ""] } else { o["card"] = NSNull() }
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }

    /// The Mac to the page: how many slides the deck has.
    static func deckMessage(count: Int) -> String { #"{"type":"deck","count":\#(max(0, count))}"# }
}

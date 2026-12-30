//
//  WifiCamHTTP.swift
//  Greenroom
//
//  Phone over wifi (R39): a small HTTP/1.1 request reader and response writer. Only GET with no body is served
//  (the phone page and its files, and the WebSocket upgrade), so this reads the request head and nothing else.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

struct WifiHTTPRequest: Equatable {
    var method: String
    /// The path without the query, percent-decoded.
    var path: String
    var query: [String: String]
    /// The query as sent (order and repeats kept), for the mirror.
    var rawQuery: String = ""
    /// Lower-cased names.
    var headers: [String: String]

    var isWebSocketUpgrade: Bool {
        (headers["upgrade"] ?? "").lowercased() == "websocket"
            && (headers["connection"] ?? "").lowercased().contains("upgrade")
            && headers["sec-websocket-key"] != nil
    }

    enum Parse: Equatable {
        case needMore
        case request(WifiHTTPRequest, consumed: Int)
        case invalid
    }

    static let maxHeadBytes = 16 * 1024

    static func parse(_ data: Data) -> Parse {
        let bytes = [UInt8](data)
        let end = [UInt8]("\r\n\r\n".utf8)
        var headEnd: Int?
        if bytes.count >= 4 {
            for i in 0...(bytes.count - 4) where bytes[i] == end[0] && bytes[i + 1] == end[1] && bytes[i + 2] == end[2] && bytes[i + 3] == end[3] {
                headEnd = i; break
            }
        }
        guard let headEnd else { return bytes.count > maxHeadBytes ? .invalid : .needMore }
        guard headEnd <= maxHeadBytes, let head = String(bytes: bytes[0..<headEnd], encoding: .utf8) else { return .invalid }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: true)
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), !first[0].isEmpty else { return .invalid }
        let target = String(first[1])
        guard target.hasPrefix("/") else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return .invalid }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        var rawPath = target, rawQuery = ""
        if let q = target.firstIndex(of: "?") {
            rawPath = String(target[..<q]); rawQuery = String(target[target.index(after: q)...])
        }
        var query: [String: String] = [:]
        for pair in rawQuery.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
            let v = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            if query[k] == nil { query[k] = v }
        }
        let path = rawPath.removingPercentEncoding ?? rawPath
        return .request(WifiHTTPRequest(method: String(first[0]).uppercased(), path: path, query: query, rawQuery: rawQuery, headers: headers),
                        consumed: headEnd + 4)
    }
}

enum WifiHTTPResponse {
    static func reason(_ status: Int) -> String {
        switch status {
        case 101: return "Switching Protocols"
        case 200: return "OK"
        case 206: return "Partial Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 303: return "See Other"
        case 307: return "Temporary Redirect"
        case 308: return "Permanent Redirect"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 401: return "Unauthorized"
        case 405: return "Method Not Allowed"
        case 411: return "Length Required"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 502: return "Bad Gateway"
        case 507: return "Insufficient Storage"
        default: return "Error"
        }
    }

    static func make(status: Int, contentType: String = "text/plain; charset=utf-8", body: Data = Data(), extraHeaders: [(String, String)] = []) -> Data {
        var head = "HTTP/1.1 \(status) \(reason(status))\r\n"
        head += "Content-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n"
        for (k, v) in extraHeaders { head += "\(clean(k)): \(clean(v))\r\n" }
        head += "Cache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// A header name or value with line breaks removed, so nothing a site sent can add a header.
    private static func clean(_ s: String) -> String { s.filter { $0 != "\r" && $0 != "\n" } }

    /// The start of a streamed answer (the body follows as it arrives, and the connection closes at its end). `length`
    /// only when it is known to be the number of body bytes that will follow.
    static func streamHead(status: Int, contentType: String, length: Int?, extraHeaders: [(String, String)] = []) -> Data {
        var head = "HTTP/1.1 \(status) \(reason(status))\r\nContent-Type: \(clean(contentType))\r\n"
        if let length { head += "Content-Length: \(length)\r\n" }
        for (k, v) in extraHeaders { head += "\(clean(k)): \(clean(v))\r\n" }
        head += "Cache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n\r\n"
        return Data(head.utf8)
    }

    static func page(status: Int, text: String) -> Data {
        make(status: status, contentType: "text/html; charset=utf-8",
             body: Data("<!doctype html><meta name=viewport content=\"width=device-width\"><body style=\"font:18px -apple-system,sans-serif;padding:2em\">\(text)</body>".utf8))
    }

    /// Content-Type for the files the phone page uses.
    static func contentType(forFile name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "woff2": return "font/woff2"
        case "jpg": return "image/jpeg"
        default: return "application/octet-stream"
        }
    }
}

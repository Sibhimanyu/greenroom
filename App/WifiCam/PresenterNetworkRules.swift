//
//  PresenterNetworkRules.swift
//  Greenroom
//
//  Stage mode (stage-mode S8): the pure decisions of the Mac fetching pages for the presenter. Which hosts the Mac may
//  look at (no IP literals, nothing local or private), which redirects it may follow, and the small rules of the
//  separate origin that serves decks and mirrored sites (the key cookie, where `__enter` sends the frame). Foundation
//  only; the tests compile this file as it is.
//

import Foundation

enum PresenterNetworkRules {
    /// A host name the Mac refuses to fetch from: empty, `localhost`, `*.local`, `*.localhost`, and any IP literal
    /// (dotted or odd forms such as 0x7f.1 or 2130706433, and IPv6). Names that look fine still need their resolved
    /// addresses checked with `isBlockedAddress`.
    static func isBlockedHost(_ host: String) -> Bool {
        var h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        while h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty else { return true }
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") { return true }
        if h.contains(":") { return true }                                   // an IPv6 literal
        var v4 = in_addr()
        if inet_aton(h, &v4) != 0 { return true }                            // any IPv4 spelling
        if h.allSatisfy({ $0.isNumber || $0 == "." || $0 == "x" || $0 == "X" }) { return true }
        return false
    }

    /// A resolved address (text) the Mac must not talk to: loopback, private (10/8, 172.16/12, 192.168/16), shared
    /// 100.64/10, link-local, multicast and reserved, IPv6 ULA and link-local, and an IPv4 hidden in an IPv6 address.
    /// Text that is not an address is blocked.
    static func isBlockedAddress(_ text: String) -> Bool {
        var a4 = in_addr()
        if inet_pton(AF_INET, text, &a4) == 1 {
            let b = withUnsafeBytes(of: &a4) { Array($0) }
            return isBlocked(v4: b)
        }
        var a6 = in6_addr()
        if inet_pton(AF_INET6, text, &a6) == 1 {
            let b = withUnsafeBytes(of: &a6) { Array($0) }
            if b.allSatisfy({ $0 == 0 }) { return true }                                              // ::
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }                         // ::1
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff { return isBlocked(v4: Array(b[12..<16])) }   // ::ffff:a.b.c.d
            if b[0..<12].allSatisfy({ $0 == 0 }) { return true }                                      // ::a.b.c.d (deprecated)
            if b[0] == 0x00, b[1] == 0x64, b[2] == 0xff, b[3] == 0x9b, b[4..<12].allSatisfy({ $0 == 0 }) { return isBlocked(v4: Array(b[12..<16])) }  // 64:ff9b::/96
            if b[0] & 0xfe == 0xfc { return true }                                                    // fc00::/7
            if b[0] == 0xfe && b[1] & 0xc0 == 0x80 { return true }                                    // fe80::/10
            if b[0] == 0xff { return true }                                                           // multicast
            return false
        }
        return true
    }

    private static func isBlocked(v4 b: [UInt8]) -> Bool {
        guard b.count == 4 else { return true }
        switch (b[0], b[1], b[2]) {
        case (0, _, _), (10, _, _), (127, _, _): return true
        case (100, 64...127, _): return true
        case (169, 254, _): return true
        case (172, 16...31, _): return true
        case (192, 168, _): return true
        case (192, 0, 0): return true
        case (198, 18...19, _): return true
        case (224...255, _, _): return true
        default: return false
        }
    }

    /// Only plain web addresses.
    static func isWebURL(_ url: URL) -> Bool {
        let s = url.scheme?.lowercased()
        return (s == "http" || s == "https") && url.host != nil
    }

    /// The same site for a redirect: same host name, or the same name with or without a leading `www.`.
    static func hostsMatch(_ a: String?, _ b: String?) -> Bool {
        guard let a = bare(a), let b = bare(b) else { return false }
        return a == b
    }

    private static func bare(_ host: String?) -> String? {
        guard var h = host?.lowercased(), !h.isEmpty else { return nil }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    /// A redirect may be followed only to a web address on the same host.
    static func mayFollowRedirect(from: URL, to: URL) -> Bool {
        isWebURL(to) && hostsMatch(from.host, to.host)
    }
}

/// The second HTTPS listener: decks and mirrored sites live on their own origin, so they are cross-origin to the
/// presenter page and cannot reach it, its token, its socket or its upload.
enum DeckOriginRules {
    static let preferredPort = AppIdentity.deckPort
    static let cookieName = "gr_deck"
    static let enterPath = "/__enter"
    static let pingPath = "/__ping"

    /// Where `__enter` sends the frame: a path (with its query and fragment) on this origin. Nil for anything else
    /// (another site, a protocol-relative address, a header injection).
    static func enterTarget(_ to: String?) -> String? {
        guard let to, !to.isEmpty else { return "/" }
        guard to.hasPrefix("/"), !to.hasPrefix("//"), !to.contains("\\"), !to.contains("://"),
              !to.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }
        return to
    }

    /// The frame's address on the deck origin: `__enter` with the key and the place to land.
    static func enterPathAndQuery(key: String, to: String) -> String {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~/")
        return enterPath + "?k=" + key + "&to=" + (to.addingPercentEncoding(withAllowedCharacters: allowed) ?? "/")
    }

    /// HttpOnly so the deck's own scripts cannot read it; SameSite=None and Secure because the page frames it.
    static func setCookieValue(key: String) -> String {
        "\(cookieName)=\(key); Path=/; HttpOnly; Secure; SameSite=None"
    }

    /// The key a request's Cookie header carries, if any.
    static func cookieKey(header: String?) -> String? {
        guard let header else { return nil }
        for part in header.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces) == cookieName { return kv[1].trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    static func authorized(cookieHeader: String?, key: String) -> Bool {
        !key.isEmpty && WifiCamWire.tokensMatch(cookieKey(header: cookieHeader), key)
    }

    /// A mirrored site's `Location` as an address on this origin, or nil when it leaves the site (then it is not followed).
    static func rewriteLocation(_ location: String, origin: URL) -> String? {
        if location.hasPrefix("/") && !location.hasPrefix("//") { return location }
        var text = location
        if text.hasPrefix("//") { text = (origin.scheme ?? "https") + ":" + text }
        guard let c = URLComponents(string: text) else { return nil }
        if c.scheme == nil && c.host == nil { return text }                  // relative: stays relative
        guard let u = c.url, PresenterNetworkRules.isWebURL(u), PresenterNetworkRules.hostsMatch(u.host, origin.host) else { return nil }
        var out = URLComponents()
        out.percentEncodedPath = c.percentEncodedPath.isEmpty ? "/" : c.percentEncodedPath
        out.percentEncodedQuery = c.percentEncodedQuery
        out.percentEncodedFragment = c.percentEncodedFragment
        return out.string
    }
}

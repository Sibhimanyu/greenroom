//
//  PresenterLinkRules.swift
//  Greenroom
//
//  Stage mode (stage-mode S3.2): a pasted link plays live in the presenter page's own frame and the tab is streamed to
//  the Mac (animations, transitions and videos keep working). This is the pure part: which link opens as what (Google
//  Slides edit/view links become the embed player, Zoho Show publish/embed links are kept as they are) and the words
//  when a site will not be framed. `rules.js` mirrors `normalize`. Foundation only; the tests compile this file as it is.
//

import Foundation

enum PresenterLinkRules {
    struct Link: Equatable {
        /// What the frame opens.
        var url: String
        /// The link as pasted (https added when missing).
        var original: String
        var site: Site
        /// One plain sentence shown while the frame loads: what to do if the site will not be shown.
        var hint: String
    }

    enum Site: Equatable {
        case googleSlides
        /// PowerPoint Online / OneDrive / SharePoint share links: opened as given.
        case powerPoint
        /// `embed`: the link already has /show/publish/ or /show/embed/ in it.
        case zohoShow(embed: Bool)
        case other
    }

    /// Known players are framed as they are. Any other link is first looked at by the Mac (`PresenterFrameRules`).
    static func needsProbe(_ link: Link) -> Bool { link.site == .other }

    static let genericRefusal = "If this site refuses to show here, stop and upload a PDF of your slides instead."
    static let zohoRefusal = "In Zoho Show, use Share \u{2192} Publish \u{2192} Embed and paste that link."
    static let googleEmbedTail = "?start=false&loop=false&delayms=60000"

    static func normalize(_ text: String) -> Link? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(where: { $0.isWhitespace }) else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let comps = URLComponents(string: s), let scheme = comps.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = comps.host?.lowercased(), host.contains(".") else { return nil }
        let original = comps.string ?? s

        if host == "docs.google.com" {
            let parts = comps.path.split(separator: "/").map(String.init)
            // /presentation/d/<ID>/edit|view|present|preview|...   or the published /presentation/d/e/<id>/pub
            if parts.count >= 3, parts[0] == "presentation", parts[1] == "d" {
                let isPub = parts[2] == "e" && parts.count >= 4
                let id = isPub ? parts[3] : parts[2]
                if id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil, id != "e" {
                    let base = "https://docs.google.com/presentation/d/" + (isPub ? "e/" : "") + id + "/embed" + googleEmbedTail
                    var slide = ""
                    if let frag = comps.fragment, let r = frag.range(of: "slide=id.") {
                        let tail = frag[r.upperBound...].prefix { $0.isLetter || $0.isNumber || "_.-".contains($0) }
                        if !tail.isEmpty { slide = "&slide=id." + tail }
                    }
                    return Link(url: base + slide, original: original, site: .googleSlides, hint: genericRefusal)
                }
            }
        }
        if host.hasPrefix("show.zoho.") {
            let embed = comps.path.contains("/show/publish/") || comps.path.contains("/show/embed/")
            return Link(url: original, original: original, site: .zohoShow(embed: embed), hint: embed ? genericRefusal : zohoRefusal)
        }
        if host == "onedrive.live.com" || host == "1drv.ms" || host.hasSuffix(".sharepoint.com") || host.hasSuffix(".officeapps.live.com") {
            return Link(url: original, original: original, site: .powerPoint, hint: genericRefusal)
        }
        // Everything else (Canva, Pitch, a hosted HTML deck) is framed as it is.
        return Link(url: original, original: original, site: .other, hint: genericRefusal)
    }
}

/// Pasted pages that are not a known player: can the browser frame them, or does the Mac show a mirror of the site?
enum PresenterFrameRules {
    enum Mode: Equatable { case direct, mirror }

    /// From the site's X-Frame-Options and Content-Security-Policy headers (nil = absent), for a page that is not the
    /// same origin as the frame's parent. `parentOrigin` is the presenter page's own origin (https://ip:port).
    static func framingAllowed(xFrameOptions: String?, csp: String?, parentOrigin: String? = nil) -> Bool {
        if let xfo = xFrameOptions?.trimmingCharacters(in: .whitespaces).lowercased(), !xfo.isEmpty {
            // DENY and SAMEORIGIN refuse us; ALLOW-FROM is obsolete and browsers ignore it, so it is no promise.
            if xfo.contains("deny") || xfo.contains("sameorigin") || xfo.contains("allow-from") { return false }
        }
        guard let csp else { return true }
        for policy in csp.split(separator: ",") {
            for directive in policy.split(separator: ";") {
                let tokens = directive.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { String($0).lowercased() }
                guard tokens.first == "frame-ancestors" else { continue }
                let sources = tokens.dropFirst()
                if sources.contains("'none'") { return false }
                let open = sources.contains { $0 == "*" || $0 == "https:" || $0 == "http:" || (parentOrigin != nil && $0 == parentOrigin!.lowercased()) }
                if !open { return false }   // 'self' or a list of other sites
            }
        }
        return true
    }

    /// A page on plain http cannot be framed by our https page at all (mixed content), so it is mirrored.
    static func mode(url: URL, xFrameOptions: String?, csp: String?, parentOrigin: String? = nil) -> Mode {
        if url.scheme?.lowercased() != "https" { return .mirror }
        return framingAllowed(xFrameOptions: xFrameOptions, csp: csp, parentOrigin: parentOrigin) ? .direct : .mirror
    }

    /// Where the mirror's frame lands: the path (and query) the site ended on, then the pasted link's fragment. It is a
    /// place on the deck origin (served at its root), carried by `DeckOriginRules.enterPathAndQuery`.
    static func mirrorTarget(final: URL, pasted: URL) -> String {
        var path = final.path.isEmpty ? "/" : final.path
        path = path.split(separator: "/", omittingEmptySubsequences: false).map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        var out = path
        if let q = final.query { out += "?" + q }
        if let f = pasted.fragment, !f.isEmpty { out += "#" + f }
        return out
    }

    /// The upstream address for a mirror request: always the session's origin, never a host taken from the request.
    /// `path` is what followed the token (no leading slash), already percent-decoded; nil when it tries to leave the origin.
    static func upstreamURL(origin: URL, path: String, rawQuery: String) -> URL? {
        guard !path.contains("\0"), !path.contains("\\"), !path.hasPrefix("/"), !path.contains("://"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains("..") else { return nil }
        guard var c = URLComponents(url: origin, resolvingAgainstBaseURL: false) else { return nil }
        c.percentEncodedPath = "/" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)
        c.percentEncodedQuery = rawQuery.isEmpty ? nil : rawQuery
        c.fragment = nil
        guard let u = c.url, u.host?.lowercased() == origin.host?.lowercased(), u.scheme == origin.scheme, u.port == origin.port else { return nil }
        return u
    }

    /// Only an origin (scheme, host, port) is kept for the session.
    static func origin(of url: URL) -> URL? {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.host != nil else { return nil }
        c.path = ""; c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        return c.url
    }
}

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

    /// Known players the Mac only *looks at* (no cookies, nothing kept) to learn whether the presenter's browser will be
    /// asked to sign in (`PresenterSignInRules`). The frame loads either way.
    static func needsSignInLook(_ link: Link) -> Bool { PresenterSignInRules.reason(for: link.site) != nil }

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

/// Known players whose private decks need the presenter's own sign-in. The browser blocks that cookie inside a frame on
/// another site, so the frame shows the player's error and our page cannot see it. The Mac looks once, WITHOUT cookies,
/// and `verdict` says whether the page should show its helper strip. Foundation only; `rules.js` mirrors `blockCard`.
enum PresenterSignInRules {
    enum Verdict: Equatable { case open, blocked(String) }

    static let googleHosts: Set<String> = ["docs.google.com", "accounts.google.com"]
    static let googlePrivate = "google-private"
    static let zohoPrivate = "zoho-private"
    static let powerPointPrivate = "powerpoint-private"

    /// The reason code a look for this site would give; nil when the site is not looked at.
    static func reason(for site: PresenterLinkRules.Site) -> String? {
        switch site {
        case .googleSlides: return googlePrivate
        case .zohoShow: return zohoPrivate
        case .powerPoint: return powerPointPrivate
        case .other: return nil
        }
    }

    /// Redirects the look may follow: inside the player's own hosts only.
    static func mayFollow(site: PresenterLinkRules.Site, host: String) -> Bool {
        let h = host.lowercased()
        switch site {
        case .googleSlides: return googleHosts.contains(h)
        case .zohoShow: return h.hasPrefix("show.zoho.") || h.hasPrefix("accounts.zoho.")
        case .powerPoint:
            return h == "1drv.ms" || h == "onedrive.live.com" || h == "login.live.com" || h == "login.microsoftonline.com"
                || h.hasSuffix(".sharepoint.com") || h.hasSuffix(".officeapps.live.com")
        case .other: return false
        }
    }

    private static func isSignInHost(site: PresenterLinkRules.Site, host: String, path: String) -> Bool {
        let h = host.lowercased(), p = path.lowercased()
        switch site {
        case .googleSlides: return h == "accounts.google.com" || p.contains("servicelogin") || p.contains("/signin")
        case .zohoShow: return h.hasPrefix("accounts.zoho.") || p.contains("/signin")
        case .powerPoint: return h == "login.live.com" || h == "login.microsoftonline.com" || h == "account.live.com"
        case .other: return false
        }
    }

    /// What the page Google returned (to a request with no cookies) says. `body` is the start of the page.
    static func googleBodyBlocked(_ body: String) -> Bool {
        let b = body.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
        for m in ["can't access your google account", "we can't access this content", "accounts.google.com/servicelogin",
                  "sign in - google accounts", "you need access"] where b.contains(m) { return true }
        return false
    }

    /// Status, where the redirects ended, and the start of the body decide. A look that gave no clear answer (a network
    /// error, a 429, a 5xx) is `open`: the browser is left to try.
    static func verdict(site: PresenterLinkRules.Site, status: Int, finalHost: String, finalPath: String, body: String) -> Verdict {
        guard let reason = reason(for: site) else { return .open }
        if isSignInHost(site: site, host: finalHost, path: finalPath) { return .blocked(reason) }
        if status == 401 || status == 403 { return .blocked(reason) }
        // Google answers 404 to a deck it will not show without sign-in (and to one that does not exist).
        if site == .googleSlides, status == 404 { return .blocked(reason) }
        if site == .googleSlides, status == 200, googleBodyBlocked(body) { return .blocked(reason) }
        return .open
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

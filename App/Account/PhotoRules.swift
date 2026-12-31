//
//  PhotoRules.swift
//  Greenroom
//
//  The pure side of colleague photos (contract .context/plans/photos-everywhere.md P5): which address a photo comes from, how long an
//  answer is kept, which cookies may go with the request, whether a Zoho sign-in has happened, and what counts as a real picture.
//  The server only maps email to zuid; the picture is fetched by this Mac with the Zoho cookies of the person's own sign-in.
//  Foundation only, tested in Tests/PhotoRulesTests.swift.
//
import CryptoKit
import Foundation

enum PhotoRules {
    // MARK: Hosts

    /// Where photos live when the server has not said (the .com data centre).
    static let defaultPhotoHost = "contacts.zoho.com"

    /// "contacts.zoho.in" -> "zoho.in". A host that is not a contacts host falls back to the default's domain.
    static func domain(photoHost: String?) -> String {
        let host = clean(photoHost) ?? defaultPhotoHost
        return host.hasPrefix("contacts.") ? String(host.dropFirst("contacts.".count)) : host
    }

    /// The sign-in page for the same data centre.
    static func signInURL(photoHost: String?) -> URL? {
        URL(string: "https://accounts." + domain(photoHost: photoHost) + "/signin")
    }

    /// `https://<photoHost>/file?t=user&ID=<zuid>&fs=thumb&nps=404` (`nps=404`: no photo answers 404, the initials stay).
    static func photoURL(photoHost: String?, zuid: String) -> URL? {
        let id = zuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.allSatisfy({ $0.isNumber }) else { return nil }
        return URL(string: "https://" + (clean(photoHost) ?? defaultPhotoHost) + "/file?t=user&ID=" + id + "&fs=thumb&nps=404")
    }

    /// A host name and nothing else (the server's word is used inside a URL, so a path or scheme in it is refused).
    static func clean(_ host: String?) -> String? {
        guard let h = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !h.isEmpty,
              h.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }), h.contains(".") else { return nil }
        return h
    }

    // MARK: Cookies

    /// Whether a cookie of `cookieDomain` ("accounts.zoho.in", ".zoho.in") goes to `host` ("contacts.zoho.in") and nowhere else.
    static func cookieApplies(cookieDomain: String, toHost host: String) -> Bool {
        let d = cookieDomain.lowercased().drop(while: { $0 == "." })
        let h = host.lowercased()
        return !d.isEmpty && (h == d || h.hasSuffix("." + d))
    }

    /// Whether a cookie belongs to the Zoho domain of this data centre (for "is the person signed in" and for signing out).
    static func isZohoCookie(domain cookieDomain: String, zohoDomain: String) -> Bool {
        let d = cookieDomain.lowercased().drop(while: { $0 == "." })
        let z = zohoDomain.lowercased()
        return d == z || d.hasSuffix("." + z)
    }

    /// The names Zoho's account service sets once someone is signed in (not the ones it sets on the sign-in page itself).
    static let sessionCookieNames: Set<String> = ["_iamadt", "_iambdt", "iamagentticket", "_z_identity"]

    /// Zoho's signed-in cookies (Zoho IAM). Any `_iam…`/`iam…ticket` cookie counts, so a renamed one still works.
    static func isSessionCookie(name: String) -> Bool {
        let n = name.lowercased()
        return sessionCookieNames.contains(n) || (n.hasPrefix("_iam") && n.count > 5) || (n.hasPrefix("iam") && n.hasSuffix("ticket"))
    }

    // MARK: Keeping answers

    static let hitLifetime: TimeInterval = 24 * 3600
    static let missLifetime: TimeInterval = 3600

    enum Kind: String, Equatable { case hit, miss }

    static func isFresh(kind: Kind, age: TimeInterval) -> Bool {
        age >= 0 && age < (kind == .hit ? hitLifetime : missLifetime)
    }

    /// The file an address is kept in. Hashed: no address on disk. `.img` is a picture, `.miss` an empty marker.
    static func fileName(email: String, kind: Kind) -> String {
        let digest = SHA256.hash(data: Data(normalized(email).utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return hex + (kind == .hit ? ".img" : ".miss")
    }

    static func normalized(_ email: String) -> String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    // MARK: What came back

    static let minPixels = 8

    /// A real picture: a 200, an image content type, and at least 8 pixels each way (Zoho's one-pixel stand-ins are not photos).
    static func isPicture(status: Int, contentType: String?, pixelsWide: Int, pixelsHigh: Int) -> Bool {
        status == 200 && (contentType ?? "").lowercased().hasPrefix("image/") && pixelsWide >= minPixels && pixelsHigh >= minPixels
    }

    /// At most this many addresses go to the server in one call (its own limit is 50).
    static let batchLimit = 50

    static func batches(_ emails: [String]) -> [[String]] {
        var seen = Set<String>()
        let unique = emails.map(normalized).filter { !$0.isEmpty && $0.contains("@") && seen.insert($0).inserted }
        return stride(from: 0, to: unique.count, by: batchLimit).map { Array(unique[$0..<min($0 + batchLimit, unique.count)]) }
    }
}

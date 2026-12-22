//
//  ProfilePhotoStore.swift
//  Greenroom
//
//  Colleague photos (contract .context/plans/photos-everywhere.md P5). The service maps an email to a Zoho id; the picture is fetched
//  here from `https://<photoHost>/file?t=user&ID=<zuid>&fs=thumb&nps=404` with the Zoho cookies of the person's own sign-in
//  (ZohoPhotoSession), copied for that one host from WKWebsiteDataStore.default() into the request. Cookies are never logged or kept
//  by us. No sign-in, a 404 or a tiny picture: no image, and the initials stay. Pictures are kept in memory and in
//  Application Support/Greenroom/Photos (24 hours; a miss 1 hour). Rules are pure, in PhotoRules.
//
import AppKit
import SwiftUI
import WebKit

@MainActor
final class ProfilePhotoStore: ObservableObject {
    static let shared = ProfilePhotoStore()

    /// Bumped whenever a picture arrives or the sign-in changes: avatars read `image(for:)` again.
    @Published private(set) var version = 0
    /// Whether this Mac has a Zoho sign-in for photos (the cookies are there).
    @Published private(set) var hasSession = false

    private static let hostKey = "greenroom.photoHost"
    private var photoHost: String? = PhotoRules.clean(UserDefaults.standard.string(forKey: ProfilePhotoStore.hostKey))
    private var images: [String: NSImage] = [:]
    private var misses: [String: Date] = [:]
    private var zuids: [String: String] = [:]
    private var wanted: [String: String?] = [:]      // email -> zuid, when the caller already knew it
    private var inFlight = Set<String>()
    private var flushTask: Task<Void, Never>?
    private let directory: PeopleLookup
    private let folder: URL
    private let session: URLSession
    private let redirects = NoRedirects()

    init(directory: PeopleLookup? = nil, folder: URL? = nil) {
        self.directory = directory ?? DirectoryClient.shared
        self.folder = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Greenroom/Photos", isDirectory: true)
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c, delegate: redirects, delegateQueue: nil)
    }

    /// The photo, when there is one. Cheap: the avatar calls it on every draw.
    func image(for email: String) -> NSImage? { images[PhotoRules.normalized(email)] }

    /// Ask for a photo (an avatar appeared). `zuid` is what the caller already knows (a search answer carries it).
    func request(email: String, zuid: String? = nil) {
        let key = PhotoRules.normalized(email)
        guard key.contains("@"), images[key] == nil, !inFlight.contains(key) else { return }
        if let at = misses[key], PhotoRules.isFresh(kind: .miss, age: Date().timeIntervalSince(at)) { return }
        if let img = fromDisk(key) { images[key] = img; version += 1; return }
        if wasMissRecently(key) { return }
        guard hasSession else { return }                // no sign-in: nothing to ask, no nagging
        inFlight.insert(key)
        wanted.updateValue(zuid, forKey: key)
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    // MARK: Session

    /// Look at the cookies again (the window closed, Settings opened, a launch).
    func refreshSession(clearMisses: Bool = false) async {
        let cookies = await zohoCookies()
        let signed = cookies.contains { PhotoRules.isSessionCookie(name: $0.name) }
        let changed = signed != hasSession
        hasSession = signed
        // A fresh look at the sign-in (a window closed) forgets "no photo": it may have been a stale session.
        if changed || clearMisses {
            misses.removeAll()
            removeMissMarkers()
            version += 1
        }
    }

    func dataCentre() -> String? { photoHost }

    /// Remove only the Zoho cookies for this data centre's domain.
    func signOutOfZoho() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let domain = PhotoRules.domain(photoHost: photoHost)
        for cookie in await store.allCookies() where PhotoRules.isZohoCookie(domain: cookie.domain, zohoDomain: domain) {
            await store.deleteCookie(cookie)
        }
        images.removeAll(); zuids.removeAll()
        removeAllFiles()
        await refreshSession()
        version += 1
    }

    // MARK: Fetching

    private func flush() async {
        let batch = wanted
        wanted = [:]
        defer { for email in batch.keys { inFlight.remove(email) } }
        var known: [String: String] = [:]
        var ask: [String] = []
        for (email, zuid) in batch {
            if let z = zuid ?? zuids[email] { known[email] = z } else { ask.append(email) }
        }
        // A lookup that could not be asked leaves no miss behind: the next avatar to appear tries again.
        for part in PhotoRules.batches(ask) {
            guard let answer = await directory.people(emails: part) else { continue }
            if let h = answer.photoHost, h != photoHost { photoHost = h; UserDefaults.standard.set(h, forKey: Self.hostKey) }
            for email in part {
                if let p = answer.people[email] { known[email] = p.zuid } else { noPhoto(email) }
            }
        }
        let cookies = await zohoCookies()
        for (email, zuid) in known {
            zuids[email] = zuid
            await fetch(email: email, zuid: zuid, cookies: cookies)
        }
    }

    private func fetch(email: String, zuid: String, cookies: [HTTPCookie]) async {
        guard let url = PhotoRules.photoURL(photoHost: photoHost, zuid: zuid), let host = url.host else { noPhoto(email); return }
        let mine = cookies.filter { PhotoRules.cookieApplies(cookieDomain: $0.domain, toHost: host) }
        guard mine.contains(where: { PhotoRules.isSessionCookie(name: $0.name) }) else { return }   // signed out meanwhile: no answer, no miss
        var r = URLRequest(url: url)
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        for (k, v) in HTTPCookie.requestHeaderFields(with: mine) { r.setValue(v, forHTTPHeaderField: k) }
        guard let (data, response) = try? await session.data(for: r), let http = response as? HTTPURLResponse else { return }
        let image = NSImage(data: data)
        let rep = image?.representations.first
        guard let image, PhotoRules.isPicture(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"),
                                             pixelsWide: rep?.pixelsWide ?? 0, pixelsHigh: rep?.pixelsHigh ?? 0) else {
            noPhoto(email)      // 404 (no photo), a redirect to sign-in, a stand-in: the initials stay for an hour
            return
        }
        images[email] = image
        writeFile(data, name: PhotoRules.fileName(email: email, kind: .hit))
        version += 1
    }

    private func noPhoto(_ email: String) {
        misses[email] = Date()
        writeFile(Data(), name: PhotoRules.fileName(email: email, kind: .miss))
    }

    private func zohoCookies() async -> [HTTPCookie] {
        let domain = PhotoRules.domain(photoHost: photoHost)
        return await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { PhotoRules.isZohoCookie(domain: $0.domain, zohoDomain: domain) }
    }

    // MARK: Disk

    private func fromDisk(_ key: String) -> NSImage? {
        let url = folder.appendingPathComponent(PhotoRules.fileName(email: key, kind: .hit))
        guard let age = age(of: url), PhotoRules.isFresh(kind: .hit, age: age), let img = NSImage(contentsOf: url) else { return nil }
        return img
    }

    private func wasMissRecently(_ key: String) -> Bool {
        let url = folder.appendingPathComponent(PhotoRules.fileName(email: key, kind: .miss))
        guard let age = age(of: url) else { return false }
        if PhotoRules.isFresh(kind: .miss, age: age) { misses[key] = Date().addingTimeInterval(-age); return true }
        return false
    }

    private func age(of url: URL) -> TimeInterval? {
        guard let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        return Date().timeIntervalSince(d)
    }

    private func writeFile(_ data: Data, name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    private func removeMissMarkers() {
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "miss" {
            try? FileManager.default.removeItem(at: u)
        }
    }

    private func removeAllFiles() {
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
    }
}

/// A redirect (to a sign-in page) is an answer of its own: no picture. It never carries the cookies elsewhere.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

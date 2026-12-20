//
//  ZohoPhotoSession.swift
//  Greenroom
//
//  The one-time Zoho sign-in that lets this Mac show colleagues' real photos (contract .context/plans/photos-everywhere.md P5).
//  A real, visible window with a web view on the shared website data store, opened only when the person clicks "Show photos"
//  (Settings > Account). It loads Zoho's own sign-in page for the data centre and closes itself once Zoho's session cookie is there.
//  The person types their password into Zoho's page, never into Greenroom; we only look for the cookie's presence.
//
import AppKit
import SwiftUI
import WebKit

@MainActor
final class ZohoPhotoSession: NSObject, NSWindowDelegate, WKHTTPCookieStoreObserver {
    static let shared = ZohoPhotoSession()

    private var window: NSWindow?
    private let cookies = WKWebsiteDataStore.default().httpCookieStore

    /// Open the sign-in (or bring the open one forward).
    func open() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: WKWebViewConfiguration())
        web.configuration.websiteDataStore = WKWebsiteDataStore.default()
        if let url = PhotoRules.signInURL(photoHost: ProfilePhotoStore.shared.dataCentre()) { web.load(URLRequest(url: url)) }
        let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Sign in to Zoho for colleague photos"
        w.contentView = web
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        window = w
        cookies.add(self)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in
            await ProfilePhotoStore.shared.refreshSession()
            if ProfilePhotoStore.shared.hasSession { self.window?.close() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        cookies.remove(self)
        window?.contentView = nil
        window = nil
        Task { await ProfilePhotoStore.shared.refreshSession(clearMisses: true) }
    }
}

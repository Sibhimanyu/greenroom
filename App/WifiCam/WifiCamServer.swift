//
//  WifiCamServer.swift
//  Greenroom
//
//  Phone over wifi (R39): the two listeners and the one phone. Plain HTTP serves only the intro page; HTTPS (a
//  self-signed certificate, `WifiCamIdentity`) serves the camera page, its two files and the WebSocket the video
//  comes in on. Everything runs on one serial queue; the parsing and framing are the pure files beside this one
//  (`WifiHTTPRequest`, `WebSocketParser`, `WifiCamWire`). Who may connect is decided by `WifiDeviceBook` (R47): the
//  page's first message is a hello with its device id; a known device needs no code, a new one needs the one-time
//  code from the QR (which is replaced after it pairs a device). One live socket at a time: the same device on a new
//  socket replaces its old one (close 4000), another device waits while one is sending (4002), a device that is not
//  paired or was removed is refused (4003, 4004), "Disconnect" closes with 4005. Callbacks arrive on `queue`; the
//  model hops to the main thread for anything published.
//

import Combine
import CoreImage
import Foundation
import Network

final class WifiCamServer {

    struct Address: Equatable {
        var ip: String
        var httpPort: UInt16
        var httpsPort: UInt16
        var token: String
        var url: String { WifiCamWire.visitURL(ip: ip, httpPort: httpPort, httpsPort: httpsPort, token: token) }
    }

    // MARK: Callbacks (on `queue`)

    var onAddress: ((Address?, String?) -> Void)?      // the address when listening, or nil with a reason
    /// R47.2: the book changed (paired, connected, gone, removed); the model turns it into rows.
    var onBook: ((WifiDeviceBook) -> Void)?
    /// A device became the live one (its picture details), and when it stops being it: the decoder starts over.
    var onSessionStart: ((WifiCamWire.Hello) -> Void)?
    var onHello: ((WifiCamWire.Hello) -> Void)?
    /// R57.1: a new pairing replaced an older entry of the same device: its slots move to the new id.
    var onMerge: ((WifiDeviceBook.Merge) -> Void)?
    var onSessionEnd: (() -> Void)?
    var onConfig: ((WifiCamWire.Config) -> Void)?
    var onFrame: ((WifiCamWire.FrameHeader, Data) -> Void)?
    /// R122: the live device's microphone: its format, and each block (never counted as a picture).
    var onAudioConfig: ((WifiCamWire.AudioConfig?) -> Void)?
    var onAudio: ((WifiCamWire.FrameHeader, Data) -> Void)?

    let queue = DispatchQueue(label: "greenroom.wificam.server", qos: .userInitiated)

    private var httpListener: NWListener?
    private var httpsListener: NWListener?
    /// S8: the third listener (same HTTPS identity) serves uploaded decks and mirrored sites on their own origin.
    private var deckListener: NWListener?
    /// The shared network watch (`NetworkPathWatch`): told when the Mac's network changed, so the address is looked at again.
    private var netWatch: AnyCancellable?
    private var token = WifiCamWire.makeToken()
    private var ip: String?
    private var httpPort: UInt16 = 0, httpsPort: UInt16 = 0, deckPort: UInt16 = 0
    private var running = false
    private var generation = 0
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var bySerial: [Int: Connection] = [:]
    private var serial = 0
    private var book: WifiDeviceBook
    private var inUse = false
    private var keeps = false
    private var stats = WifiFeedRules.Stats()
    /// R51.1: fingerprint of the page files in this build (computed once, from the bundle).
    private lazy var pageVersion: String = WifiFeedRules.pageVersion(of: PhonePageRules.versioned(rooms: rooms).map { Self.bundleData($0) })
    /// Greenroom Rooms: its own pages for the phone, and a phone is there only while it is (`PhoneLeaving`).
    private let rooms = RoomsSurface.isOn
    /// R51.2: when the live socket last sent a picture or a hello, and when the Mac last asked it to restart.
    private var feedMark: Double = 0
    // Stage mode's presenter (S3, S4, S6): one socket, apart from the phone's book; its own token and decoder.
    /// S8: new whenever Stage mode is entered and on "New link" (`rotatePresenter`).
    private var presenterToken = WifiCamWire.makeToken()
    /// S8: the key of the deck origin's cookie. Separate from the presenter token; it only lets a browser GET deck files.
    private var deckKey = WifiCamWire.makeToken()
    /// S8: one upload is handled at a time.
    private var uploadBusy = false
    private lazy var fetcher = MirrorFetcher(queue: queue)
    private var presenter: Connection?
    private let presenterDecoder = WifiCamDecoder()
    private var deckWatch: AnyCancellable?
    private var lastPDF: URL?
    private var deckRoot: URL?, deckEntry: String?
    private var mirrorOrigin: URL?
    /// loadPDF / goTo run here, in order; slide pictures are drawn on the global queue so a slow page never holds a turn.
    private let presenterWork = DispatchQueue(label: "greenroom.wificam.presenter", qos: .userInitiated)
    private var lastRestart: Double?

    init(devices: [WifiPairedDevice] = []) {
        book = WifiDeviceBook(devices: devices)
        book.onlyWhileHere = rooms
        presenterDecoder.onPicture = { buffer in PresentationFeed.shared.offerFrame(CIImage(cvPixelBuffer: buffer)) }
        presenterDecoder.onNeedKeyframe = { [weak self] in self?.queue.async { self?.presenter?.sendText(WifiCamWire.keyframeMessage) } }
    }

    private var macName: String { Host.current().localizedName ?? "Mac" }
    private var clock: Double { ProcessInfo.processInfo.systemUptime }
    private var live: Connection? { book.live.flatMap { bySerial[$0.conn] } }

    // MARK: Lifecycle

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true; generation += 1
            try? FileManager.default.removeItem(at: Self.presenterFolder)
            let gen = generation
            startMonitor()
            guard let lanIP = Self.currentLANAddress() else {
                // Stays "running": the network monitor starts it properly when a wifi address appears.
                announce(nil, "No wifi address found. Connect this Mac to wifi.")
                return
            }
            ip = lanIP
            beginListening(lanIP: lanIP, gen: gen)
        }
    }

    /// Makes the identity for `lanIP` (a new certificate when the kept one was made for another address) and opens the three
    /// listeners. On `queue`. Used by `start` and when the Mac's address changed to one the certificate does not name.
    private func beginListening(lanIP: String, gen: Int) {
        let identity: sec_identity_t
        do { identity = try WifiCamIdentity.load(lanIP: lanIP) } catch {
            Self.log("certificate failed: \(error)")
            shutDown()   // the full cleanup, so a failed reopen leaves nothing half-stopped
            announce(nil, "Couldn\u{2019}t make the secure certificate: \(error)")
            return
        }
        let http = NWParameters.tcp
        // Listeners reopened right after the old ones were cancelled (an address change) may still find the old sockets
        // closing: let them take the same ports.
        http.allowLocalEndpointReuse = true
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        let https = NWParameters(tls: tls, tcp: tcp)
        let deck = NWParameters(tls: tls, tcp: tcp)
        https.allowLocalEndpointReuse = true; deck.allowLocalEndpointReuse = true
        listen(params: http, preferred: WifiCamWire.preferredHTTPPort, role: .http, gen: gen) { [self] in
            listen(params: https, preferred: WifiCamWire.preferredHTTPSPort, role: .https, gen: gen) { [self] in
                listen(params: deck, preferred: DeckOriginRules.preferredPort, role: .deck, gen: gen) { [self] in
                    guard gen == generation else { return }
                    let a = address(); Self.log("listening on \(a?.ip ?? "?"), http \(httpPort), https \(httpsPort), decks \(deckPort)")
                    announce(a, nil)
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard running || httpListener != nil else { return }
            shutDown()
        }
    }

    /// The whole of stopping, on `queue`: also what a listener or certificate that fails to come up runs, so nothing stays half-open.
    private func shutDown() {
        running = false; generation += 1
        httpListener?.cancel(); httpsListener?.cancel(); deckListener?.cancel(); httpListener = nil; httpsListener = nil; deckListener = nil
        netWatch = nil
        let hadLive = book.live != nil
        presenter = nil; deckWatch = nil; PresenterChannel.shared.attach(nil)
        // No goodbye: a phone stays paired, so its page keeps looking and is back by itself when this listens again.
        for c in connections.values { c.cancel() }
        connections.removeAll(); bySerial.removeAll()
        if rooms { book.leaveAll() } else { book.dropLive() }
        dropPresenterFiles()
        ip = nil; httpPort = 0; httpsPort = 0; deckPort = 0; inUse = false; uploadBusy = false
        Self.log("stopped")
        DispatchQueue.main.async { PresentationFeed.shared.presenterPageURL = nil }
        if hadLive { onSessionEnd?() }
        if hadLive { onBook?(book) }
    }

    /// "New code": a fresh token. Devices already paired keep working (R47); only the old QR stops pairing.
    func newCode() {
        queue.async { [self] in
            token = WifiCamWire.makeToken()
            Self.log("new code")
            if running, let a = address() { announce(a, nil) }
        }
    }

    /// S8: a new presenter token. The old page, link and QR stop working, a live presenter is dropped (4001), and the
    /// deck and mirror of the old session go with it. Entering Stage mode and the panel's "New link" both come here.
    func rotatePresenter() {
        queue.async { [self] in
            presenterToken = WifiCamWire.makeToken()
            closePresenter(code: 4001, reason: "new link")
            dropDeckAndMirror()
            Self.log("new presenter link")
            if running, let a = address() { announce(a, nil) }
        }
    }

    /// S8: Stage mode was left: the presenter's socket closes and everything it brought is deleted. (The token is made
    /// new when Stage is entered again.)
    func endPresenterSession() {
        queue.async { [self] in
            closePresenter(code: 4001, reason: "stage mode left")
            dropPresenterFiles()
            presenterToken = WifiCamWire.makeToken()
            if running, let a = address() { announce(a, nil) }
        }
    }

    /// Closes the presenter's socket without the "Presenter left" status (the caller is resetting that).
    private func closePresenter(code: UInt16, reason: String) {
        guard let p = presenter else { return }
        presenter = nil; deckWatch = nil
        PresenterChannel.shared.attach(nil)
        presenterDecoder.reset()
        p.close(code: code, reason: reason)
    }

    /// The uploaded deck folder and the mirrored origin are forgotten; the key that opened them is useless now.
    private func dropDeckAndMirror() {
        dropDeck()
        mirrorOrigin = nil
        deckKey = WifiCamWire.makeToken()
    }

    /// Every file the presenter brought: deck folder, the PDF, anything half-uploaded.
    private func dropPresenterFiles() {
        dropDeckAndMirror()
        lastPDF = nil
        try? FileManager.default.removeItem(at: Self.presenterFolder)
    }

    /// R47.4: forget a device. If it is connected it is told ("removed") and the socket closes.
    func remove(deviceID: String) {
        queue.async { [self] in retire(deviceID) }
    }

    /// Rooms, "Remove from the room": it stays paired, is told, and needs a new scan to come back.
    func sendAway(deviceID: String) {
        queue.async { [self] in turnAway(deviceID) }
    }

    private func turnAway(_ deviceID: String) {
        let close = book.sendAway(id: deviceID)
        newToken()
        if let n = close, let c = bySerial[n] {
            c.sendText(WifiCamWire.removedMessage(macName: macName)); c.close(code: 4004, reason: "removed")
            onSessionEnd?()
        }
        onBook?(book)
    }

    /// The code a page still open holds stops working; on `queue`.
    private func newToken() {
        token = WifiCamWire.makeToken()
        if running, let a = address() { announce(a, nil) }
    }

    /// Forgets a device; on `queue`. In Rooms the code is replaced too, so a page still open cannot get back in
    /// without a new scan.
    private func retire(_ deviceID: String) {
        let result = book.remove(id: deviceID)
        guard result.existed else { return }
        if rooms { newToken() }
        if let n = result.closeConn, let c = bySerial[n] {
            c.sendText(WifiCamWire.removedMessage(macName: macName)); c.close(code: 4004, reason: "removed")
            onSessionEnd?()
        }
        onBook?(book)
    }

    /// Rooms, once a second: lets go of an away phone\u{2019}s picture, and removes a phone that is not back in time.
    func followLeaving() {
        queue.async { [self] in
            let was = book.letGo
            let due = book.followLeaving(now: clock)
            for id in due { Self.log("a phone did not come back"); book.leave(id: id) }
            if !due.isEmpty || was != book.letGo { onBook?(book) }
        }
    }

    /// R47.6: "Disconnect": the device is told ("paused") and the socket closes; it stays paired.
    func disconnect(deviceID: String) {
        queue.async { [self] in
            if rooms { turnAway(deviceID); return }
            guard let n = book.pause(id: deviceID), let c = bySerial[n] else { return }
            c.sendText(WifiCamWire.pausedMessage(macName: macName)); c.close(code: 4005, reason: "paused")
            onSessionEnd?()
            onBook?(book)
        }
    }

    func sendKeyframeRequest() { queue.async { [self] in live?.sendText(WifiCamWire.keyframeMessage) } }

    /// The decoder dropped a late or backlogged frame (counted in the 10 s line).
    func noteDrop() { queue.async { [self] in stats.recordDrop() } }

    /// Every 2 s per socket: the 10 s feed line, for the live one.
    fileprivate func tick(_ c: Connection) {
        guard book.live?.conn == c.serial else { return }
        if let line = stats.report(now: clock) { Self.log(line) }
        // R51.2: a live page that is not in the background but sends nothing is asked to rebuild its encoder.
        let now = clock, silent = now - feedMark
        if c.helloed, WifiFeedRules.shouldRestart(silentFor: silent, away: c.away, sinceLastRestart: lastRestart.map { now - $0 }) {
            lastRestart = now
            Self.log(String(format: "no picture for %.1f s from a live page: asked it to restart", silent))
            c.sendText(WifiCamWire.keyframeMessage); c.sendText(WifiCamWire.restartMessage)
        }
    }

    /// Greenroom Rooms: the room keeps its last five minutes; the phone\u{2019}s page says so.
    func setKeeps(_ on: Bool) {
        queue.async { [self] in
            guard on != keeps else { return }
            keeps = on
            live?.sendText(WifiCamWire.keepsMessage(on))
        }
    }

    func setInUse(_ on: Bool) {
        queue.async { [self] in
            guard on != inUse else { return }
            inUse = on
            live?.sendText(WifiCamWire.inUseMessage(on))
        }
    }

    /// Tell the model, and give Stage mode the presenter's address (S3: the page lives on the same HTTPS listener).
    private func announce(_ a: Address?, _ problem: String?) {
        onAddress?(a, problem)
        let url = a.flatMap { PresenterRules.pageURL(ip: $0.ip, httpsPort: $0.httpsPort, token: presenterToken) }
        DispatchQueue.main.async { PresentationFeed.shared.presenterPageURL = url }
    }

    private func address() -> Address? {
        guard let ip, httpPort != 0, httpsPort != 0 else { return nil }
        return Address(ip: ip, httpPort: httpPort, httpsPort: httpsPort, token: token)
    }

    // MARK: Listeners

    fileprivate enum Role { case http, https, deck }

    private func listen(params: NWParameters, preferred: UInt16, role: Role, gen: Int, then: @escaping () -> Void) {
        func attempt(port: UInt16?) {
            guard gen == generation else { return }
            let listener: NWListener
            do {
                if let port, let p = NWEndpoint.Port(rawValue: port) { listener = try NWListener(using: params, on: p) }
                else { listener = try NWListener(using: params) }
            } catch {
                if port != nil { attempt(port: nil) } else { fatal("\(error)") }
                return
            }
            var settled = false
            listener.stateUpdateHandler = { [self] state in
                guard gen == generation else { return }
                switch state {
                case .ready:
                    guard !settled else { return }
                    settled = true
                    let got = listener.port?.rawValue ?? 0
                    switch role {
                    case .http: httpListener = listener; httpPort = got
                    case .https: httpsListener = listener; httpsPort = got
                    case .deck: deckListener = listener; deckPort = got
                    }
                    then()
                case .failed(let error):
                    listener.cancel()
                    if !settled, port != nil { attempt(port: nil) }
                    else if !settled { fatal("\(error)") }
                    else { Self.log("\(role) listener failed: \(error)") }
                default: break
                }
            }
            listener.newConnectionHandler = { [self] nw in accept(nw, role: role) }
            listener.start(queue: queue)
        }
        attempt(port: preferred)
    }

    private func fatal(_ why: String) {
        Self.log("couldn\u{2019}t listen: \(why)")
        shutDown()
        announce(nil, "Couldn\u{2019}t open a network port: \(why)")
    }

    private func startMonitor() {
        netWatch = nil
        let gen = generation
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                let watch = NetworkPathWatch.shared
                watch.start()
                let sub = watch.events.sink { [weak self] _ in self?.queue.async { self?.addressMayHaveChanged() } }
                self?.queue.async { if let self, self.running, gen == self.generation { self.netWatch = sub } }
            }
        }
    }

    /// The network changed: the QR code has to carry the new address. A phone that comes to the new address needs a certificate
    /// that names it, so when the kept one was made for another address the listeners are opened again with a new one (phones
    /// that were connected lost their sockets with the old address anyway).
    private func addressMayHaveChanged() {
        guard running else { return }
        let now = Self.currentLANAddress()
        if httpPort != 0, httpsPort != 0 {
            guard now != ip else { return }
            ip = now
            Self.log("address now \(now ?? "none")")
            if let now, WifiCamIdentity.isStale(for: now) {
                generation += 1
                httpListener?.cancel(); httpsListener?.cancel(); deckListener?.cancel()
                httpListener = nil; httpsListener = nil; deckListener = nil
                httpPort = 0; httpsPort = 0; deckPort = 0
                beginListening(lanIP: now, gen: generation)
                return
            }
            announce(address(), now == nil ? "No wifi address found. Connect this Mac to wifi." : nil)
        } else if ip == nil, now != nil {
            // Was waiting for a network, and nothing is listening yet: start from scratch.
            running = false
            start()
        }
    }

    // MARK: Connections

    private func accept(_ nw: NWConnection, role: Role) {
        serial += 1
        let c = Connection(nw, secure: role != .http, isDeckOrigin: role == .deck, server: self, serial: serial)
        connections[ObjectIdentifier(c)] = c
        bySerial[c.serial] = c
        c.start()
    }

    fileprivate func finished(_ c: Connection) {
        connections[ObjectIdentifier(c)] = nil
        bySerial[c.serial] = nil
        if presenter === c {
            presenter = nil; deckWatch = nil
            PresenterChannel.shared.attach(nil)
            presenterDecoder.reset()
            Self.log("presenter left")
            presenterWork.async { PresentationFeed.shared.presenterDisconnected() }
            return
        }
        if c.isPresenter { return }   // a replaced presenter: the new one is already in
        if book.closed(conn: c.serial, now: clock) != nil { onSessionEnd?(); onBook?(book) }
    }

    /// A page or file for a path, or nil.
    fileprivate func file(for path: String, secure: Bool) -> (name: String, data: Data)? {
        guard let wanted = PhonePageRules.file(for: path, secure: secure, rooms: rooms) else { return nil }
        var name = wanted.name, data = Self.bundleData(name)
        if data.isEmpty, let everyday = wanted.everyday { name = everyday; data = Self.bundleData(name) }
        if (name as NSString).pathExtension == "html" {
            // R51.1: the script is asked for by its version, so a cached copy is never reused for a new build.
            let html = PhonePageRules.versionedHTML(String(decoding: data, as: UTF8.self), version: pageVersion, rooms: rooms)
            return (name, secure ? Data(html.utf8) : data)
        }
        return (name, data)
    }

    private static func bundleData(_ file: String) -> Data {
        let base = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        // The font is the app's own, not one of the phone's page files.
        let folder: String? = ext == "woff2" ? nil : "Web"
        return Bundle.main.url(forResource: base, withExtension: ext, subdirectory: folder).flatMap { try? Data(contentsOf: $0) } ?? Data()
    }

    /// The presenter's page files; the token rides on the script and style links so they pass the same check.
    private func presenterFile(_ route: PresenterRoute) -> (type: String, data: Data)? {
        switch route {
        case .page:
            let v = pageVersion
            let html = String(decoding: Self.bundleData("present.html"), as: UTF8.self)
                .replacingOccurrences(of: "/present.js", with: "/present.js?k=\(presenterToken)&v=\(v)")
                .replacingOccurrences(of: "/present.css", with: "/present.css?k=\(presenterToken)&v=\(v)")
                .replacingOccurrences(of: "/rules.js", with: "/rules.js?v=\(v)")
            return ("html", Data(html.utf8))
        case .script: return ("js", Self.bundleData("present.js"))
        case .style: return ("css", Self.bundleData("present.css"))
        default: return nil
        }
    }

    /// Stage mode (S3, S4, S6). Wrong token: 403 for the page, files, upload, slide pictures and the socket alike.
    private func handlePresenter(_ route: PresenterRoute, _ req: WifiHTTPRequest, leftover: Data, on c: Connection) {
        guard req.method == route.method else { c.respond(WifiHTTPResponse.page(status: 405, text: "Not allowed.")); return }
        guard PresenterRules.authorized(query: req.query, token: presenterToken) else {
            Self.log("presenter route refused: wrong or missing code")
            c.respond(WifiHTTPResponse.page(status: 403, text: "This link is not valid. Open the presenter link from Greenroom again.")); return
        }
        switch route {
        case .page, .script, .style:
            guard let f = presenterFile(route), !f.data.isEmpty else {
                c.respond(WifiHTTPResponse.page(status: 404, text: "This page is missing from this build of Greenroom.")); return
            }
            c.respond(WifiHTTPResponse.make(status: 200, contentType: WifiHTTPResponse.contentType(forFile: "x." + f.type), body: f.data))
        case .socket:
            guard req.isWebSocketUpgrade, let key = req.headers["sec-websocket-key"] else {
                c.respond(WifiHTTPResponse.page(status: 400, text: "Not a socket request.")); return
            }
            if let old = presenter, old !== c { old.isReplaced = true; old.close(code: 4000, reason: "replaced") }
            c.isPresenter = true; c.helloed = true
            presenter = c
            presenterDecoder.reset()
            Self.log("presenter joined")
            watchDeck()
            PresenterChannel.shared.attach { [weak c, weak self] text in self?.queue.async { c?.sendText(text) } }
            c.becomeSocket(handshake: WebSocketHandshake.upgradeResponse(clientKey: key))
        case .slide(let index, let width):
            DispatchQueue.global(qos: .userInitiated).async {
                if let png = PresentationFeed.shared.slidePNG(index: index, maxPixelWidth: width), !png.isEmpty {
                    c.respond(WifiHTTPResponse.make(status: 200, contentType: "image/png", body: png))
                } else {
                    c.respond(WifiHTTPResponse.page(status: 404, text: "No such slide."))
                }
            }
        case .link:
            probeLink(req.query["u"] ?? "", on: c)
        case .upload:
            switch PresenterRules.uploadVerdict(contentLength: req.headers["content-length"]) {
            case .refuse(let status, let text): c.respond(WifiHTTPResponse.page(status: status, text: text))
            case .ok(let length):
                let dir = Self.presenterFolder
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if let no = PresenterRules.uploadRefusal(busy: uploadBusy, freeBytes: Self.freeDiskBytes(at: dir)) {
                    Self.log("presenter upload refused: \(no.text)")
                    c.respond(WifiHTTPResponse.page(status: no.status, text: no.text)); return
                }
                let file = dir.appendingPathComponent("deck-\(UUID().uuidString).pdf")
                uploadBusy = true
                guard c.beginUpload(to: file, length: length, leftover: leftover, name: req.query["n"]) else {
                    uploadBusy = false
                    c.respond(WifiHTTPResponse.page(status: 400, text: "Couldn\u{2019}t save the file on this Mac.")); return
                }
                Self.log("presenter upload starts (\(length / 1024) KB)")
            }
        }
    }

    /// S3.2: for a link that is not a known player, the page asks first: does the site allow being framed? If so the
    /// page frames it itself ("direct"); if not (X-Frame-Options, frame-ancestors, or plain http) the Mac serves a
    /// mirror of the site on the deck origin ("mirror"). One mirrored origin per session. S8: the Mac only looks at
    /// public sites (`PresenterNetworkRules`, `MirrorFetcher.hostIsSafe`), follows redirects to the same site only, and a
    /// known player (Google Slides, Zoho Show, PowerPoint) is never fetched by the Mac at all.
    private func probeLink(_ text: String, on c: Connection) {
        c.working(limit: PresenterRules.linkCheckSeconds)
        func answer(_ obj: [String: Any]) {
            let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
            c.respond(WifiHTTPResponse.make(status: 200, contentType: "application/json", body: d))
        }
        guard let link = PresenterLinkRules.normalize(text), let pasted = URL(string: link.url), let host = pasted.host else {
            answer(["mode": "invalid", "error": "That does not look like a link."]); return
        }
        // Known players: the frame always loads link.url. The Mac may *look* (no cookies, nothing kept, only the player's own
        // hosts) to learn whether a private deck will meet a sign-in wall; "blocked" tells the page to show its helper strip.
        if let reason = PresenterSignInRules.reason(for: link.site) {
            queue.async { [self] in fetcher.look(pasted, mayFollow: { PresenterSignInRules.mayFollow(site: link.site, host: $0) }) { result in
                switch result {
                case .success(let (http, data)):
                    let body = String(decoding: data, as: UTF8.self)
                    let v = PresenterSignInRules.verdict(site: link.site, status: http.statusCode, finalHost: http.url?.host ?? "",
                                                         finalPath: http.url?.path ?? "", body: body)
                    if case .blocked = v { Self.log("presenter link: \(reason) (status \(http.statusCode))"); answer(["mode": "blocked", "reason": reason, "src": link.url]) }
                    else { answer(["mode": "direct", "src": link.url]) }
                case .failure: answer(["mode": "direct", "src": link.url])   // could not look: let the browser try
                }
            } }
            return
        }
        guard PresenterLinkRules.needsProbe(link) else { answer(["mode": "direct", "src": link.url]); return }
        let parent = httpsPort != 0 && ip != nil ? "https://\(ip!):\(httpsPort)" : nil
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard MirrorFetcher.hostIsSafe(host) else {
                Self.log("presenter link refused: not a public website")
                answer(["mode": "invalid", "error": "Greenroom only shows public websites. For a file on your own network, upload it instead."]); return
            }
            queue.async { [self] in
                fetcher.check(pasted) { [self] result in
                    switch result {
                    case .success(let http):
                        let final = http.url ?? pasted
                        let mode = PresenterFrameRules.mode(url: final, xFrameOptions: http.value(forHTTPHeaderField: "X-Frame-Options"),
                                                            csp: http.value(forHTTPHeaderField: "Content-Security-Policy"), parentOrigin: parent)
                        if mode == .mirror, let origin = PresenterFrameRules.origin(of: final), deckPort != 0 {
                            dropDeck(); mirrorOrigin = origin; deckKey = WifiCamWire.makeToken()
                            Self.log("presenter link: mirroring \(origin.host ?? "?")")
                            answer(["mode": "mirror", "port": Int(deckPort),
                                    "src": DeckOriginRules.enterPathAndQuery(key: deckKey, to: PresenterFrameRules.mirrorTarget(final: final, pasted: pasted))])
                        } else {
                            answer(["mode": "direct", "src": link.url])
                        }
                    case .failure(let error):
                        if case MirrorFetcher.CheckFailure.redirectedAway(let other) = error {
                            answer(["mode": "invalid", "error": "That link goes to another site (\(other)). Paste the address it ends on."])
                        } else {
                            answer(["mode": "direct", "src": link.url])   // the Mac could not look: let the browser try
                        }
                    }
                }
            }
        }
    }

    /// S8: everything on the deck origin (its own HTTPS port). `__enter` trades the deck key for a cookie and sends the
    /// frame to its first page; every other request needs that cookie, and only GETs are answered. Paths are served at
    /// the root, so a deck's or a mirrored site's root-relative links work.
    private func handleDeckOrigin(_ req: WifiHTTPRequest, on c: Connection) {
        guard req.method == "GET" else { c.respond(WifiHTTPResponse.page(status: 405, text: "Not allowed.")); return }
        if req.path == DeckOriginRules.pingPath { c.respond(WifiHTTPResponse.make(status: 200, body: Data("ok".utf8))); return }
        if req.path == DeckOriginRules.enterPath {
            guard WifiCamWire.tokensMatch(req.query["k"], deckKey), deckRoot != nil || mirrorOrigin != nil else {
                c.respond(WifiHTTPResponse.page(status: 403, text: "This link is not valid.")); return
            }
            guard let to = DeckOriginRules.enterTarget(req.query["to"]) else { c.respond(WifiHTTPResponse.page(status: 400, text: "Bad address.")); return }
            c.respond(WifiHTTPResponse.make(status: 302, body: Data(), extraHeaders: [("Location", to), ("Set-Cookie", DeckOriginRules.setCookieValue(key: deckKey))]))
            return
        }
        guard DeckOriginRules.authorized(cookieHeader: req.headers["cookie"], key: deckKey) else {
            c.respond(WifiHTTPResponse.page(status: 403, text: "This link is not valid.")); return
        }
        if deckRoot != nil { serveDeck(path: String(req.path.dropFirst()), on: c) }
        else if let origin = mirrorOrigin { serveMirror(origin: origin, req: req, on: c) }
        else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")) }
    }

    /// The mirror: a plain pass-through of the presenter-pasted origin (never a host taken from the request). The body is
    /// streamed (capped at `PresenterRules.mirrorMaxBytes`), the headers that forbid framing are simply not forwarded, a
    /// redirect to the same site is handed back with its Location rewritten, and any other redirect is refused.
    private func serveMirror(origin: URL, req: WifiHTTPRequest, on c: Connection) {
        guard let url = PresenterFrameRules.upstreamURL(origin: origin, path: String(req.path.dropFirst()), rawQuery: req.rawQuery) else {
            c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return
        }
        c.working(limit: PresenterRules.mirrorSeconds)
        var request = URLRequest(url: url, timeoutInterval: 30)
        for h in ["Accept", "Accept-Language", "User-Agent", "Range"] { if let v = req.headers[h.lowercased()] { request.setValue(v, forHTTPHeaderField: h) } }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let host = origin.host ?? ""
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let safe = MirrorFetcher.hostIsSafe(host)
            queue.async { [self] in
                guard safe else { c.respond(WifiHTTPResponse.page(status: 403, text: "That site cannot be shown from here.")); return }
                let stream = MirrorFetcher.Stream()
                c.attach(stream)
                stream.onHead = { [weak c] http in
                    guard let c else { return }
                    let status = http.statusCode
                    var extra: [(String, String)] = []
                    for name in ["Content-Range", "Accept-Ranges"] { if let v = http.value(forHTTPHeaderField: name) { extra.append((name, v)) } }
                    if (300...399).contains(status) {
                        guard let loc = http.value(forHTTPHeaderField: "Location"), let local = DeckOriginRules.rewriteLocation(loc, origin: origin) else {
                            c.respond(WifiHTTPResponse.page(status: 502, text: "That page sends you to another site, which Greenroom does not follow.")); return
                        }
                        c.streamSend(WifiHTTPResponse.streamHead(status: status, contentType: "text/plain", length: 0, extraHeaders: extra + [("Location", local)]))
                        c.streamEnd(); return
                    }
                    let encoding = (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased()
                    var length: Int?
                    if encoding == "identity" || encoding.isEmpty, let l = http.value(forHTTPHeaderField: "Content-Length").flatMap({ Int($0) }) {
                        if l > PresenterRules.mirrorMaxBytes {
                            c.respond(WifiHTTPResponse.page(status: 413, text: "That file is too big to show from here.")); return
                        }
                        length = l
                    }
                    let type = http.value(forHTTPHeaderField: "Content-Type") ?? PresenterDeckRules.mimeType(forPath: url.path)
                    c.streamSend(WifiHTTPResponse.streamHead(status: status, contentType: type, length: length, extraHeaders: extra))
                }
                stream.onBody = { [weak c] data in c?.streamSend(data) }
                stream.onEnd = { [weak c] _ in c?.streamEnd() }
                fetcher.stream(request, stream)
            }
        }
    }

    /// A file of the uploaded HTML deck (`path` is relative to the deck folder; empty = the entry page).
    private func serveDeck(path: String, on c: Connection) {
        guard let root = deckRoot, PresenterDeckRules.isSafeRequestPath(path) else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return }
        var rel = path
        if rel.isEmpty { rel = deckEntry ?? "index.html" } else if rel.hasSuffix("/") { rel += "index.html" }
        var file = root.appendingPathComponent(rel).resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir), isDir.boolValue { file = file.appendingPathComponent("index.html") }
        guard PresenterDeckRules.isInside(base: root.resolvingSymlinksInPath().path, path: file.path),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return }
        c.respond(WifiHTTPResponse.make(status: 200, contentType: PresenterDeckRules.mimeType(forPath: file.path), body: data))
    }

    /// Opens an uploaded .html or .zip as a deck folder: returns the entry page (relative), or nil.
    /// A zip is listed first (`zipinfo -l`) and refused on any symlink, unsafe name, more than 5000 entries or more than
    /// 1 GB (`PresenterZipRules`) BEFORE a byte is unpacked; what lands on disk is checked again afterwards.
    private static func makeDeck(from file: URL, kind: PresenterDeckRules.UploadKind) -> (root: URL, entry: String)?  {
        let fm = FileManager.default
        let root = presenterFolder.appendingPathComponent("site-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: root, withIntermediateDirectories: true) } catch { return nil }
        func fail(_ why: String? = nil) -> (root: URL, entry: String)? {
            if let why { log("presenter zip refused: \(why)") }
            try? fm.removeItem(at: root); return nil
        }
        if kind == .html {
            do { try fm.copyItem(at: file, to: root.appendingPathComponent("index.html")) } catch { return fail() }
            return (root, "index.html")
        }
        let list = Process(); list.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo"); list.arguments = ["-l", file.path]
        let pipe = Pipe(); list.standardOutput = pipe; list.standardError = FileHandle.nullDevice
        do { try list.run() } catch { return fail("zipinfo did not start") }
        var listing = Data()
        while true {
            let chunk = pipe.fileHandleForReading.readData(ofLength: 64 * 1024)
            if chunk.isEmpty { break }
            listing.append(chunk)
            if listing.count > PresenterZipRules.maxListingBytes { list.terminate(); return fail("the listing is too long") }
        }
        list.waitUntilExit()
        guard list.terminationStatus == 0, let entries = PresenterZipRules.parse(zipinfoLong: String(decoding: listing, as: UTF8.self)) else {
            return fail("the listing could not be read")
        }
        if case .refused(let why) = PresenterZipRules.verdict(entries) { return fail(why) }
        let ditto = Process(); ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); ditto.arguments = ["-x", "-k", file.path, root.path]
        ditto.standardOutput = FileHandle.nullDevice; ditto.standardError = FileHandle.nullDevice
        do { try ditto.run() } catch { return fail() }
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { return fail() }
        let base = root.resolvingSymlinksInPath().path
        var files: [String] = []
        var bytes: Int64 = 0
        if let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey], options: []) {
            for case let item as URL in walk {
                let v = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                if v?.isSymbolicLink == true { return fail("a symbolic link after unpacking") }      // a link could point out of the folder
                guard PresenterDeckRules.isInside(base: base, path: item.resolvingSymlinksInPath().path) else { return fail("a file outside the folder") }
                if v?.isRegularFile == true {
                    bytes += Int64(v?.fileSize ?? 0)
                    if !PresenterZipRules.unpackedSizeAllowed(bytes) { return fail("more than 1 GB on disk") }
                    files.append(String(item.resolvingSymlinksInPath().path.dropFirst(base.count + 1)))
                }
            }
        }
        guard let entry = PresenterDeckRules.entryPage(files: files) else { return fail() }
        return (root, entry)
    }

    static var presenterFolder: URL { AppIdentity.temporaryFolder("GreenroomPresenter") }

    private static func freeDiskBytes(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    /// The upload's body stopped arriving or was dropped: the one upload slot is free again.
    fileprivate func releaseUploadSlot() { uploadBusy = false }

    /// An upload finished (on `queue`): a PDF goes to the deck; an .html or .zip becomes a folder the Mac serves on the
    /// deck origin and the page plays like a live link. This answers the upload and frees the upload slot.
    fileprivate func uploadFinished(_ file: URL, name: String?, first: Data, on c: Connection) {
        c.working(limit: PresenterRules.uploadLoadSeconds)
        func answer(_ status: Int, _ obj: [String: Any]) {
            queue.async { [self] in uploadBusy = false }
            let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
            c.respond(WifiHTTPResponse.make(status: status, contentType: "application/json", body: d))
        }
        let kind = PresenterDeckRules.uploadKind(head: first, filename: name)
        let previous = lastPDF
        switch kind {
        case .unknown:
            try? FileManager.default.removeItem(at: file)
            answer(400, ["ok": false, "error": "That is not a PDF or an HTML deck (.html or .zip)."])
        case .pdf:
            lastPDF = file
            presenterWork.async { [weak self] in
                let ok = PresentationFeed.shared.loadPDF(at: file)
                if let previous { try? FileManager.default.removeItem(at: previous) }
                if ok {
                    self?.queue.async { self?.dropDeckAndMirror() }
                    answer(200, ["ok": true, "kind": "pdf"])
                } else {
                    try? FileManager.default.removeItem(at: file)
                    answer(400, ["ok": false, "error": "That PDF could not be read. Export it again and try once more."])
                }
            }
        case .html, .zip:
            presenterWork.async { [weak self] in
                defer { try? FileManager.default.removeItem(at: file) }
                guard let deck = Self.makeDeck(from: file, kind: kind) else {
                    answer(400, ["ok": false, "error": kind == .zip
                        ? "That zip could not be opened as a deck. It needs an index.html (or one .html page), no links, under 5000 files and under 1 GB."
                        : "That page could not be saved on this Mac."])
                    return
                }
                self?.queue.async {
                    guard let self, self.deckPort != 0 else { try? FileManager.default.removeItem(at: deck.root); answer(400, ["ok": false, "error": "Greenroom is not listening right now."]); return }
                    self.dropDeckAndMirror(); self.deckRoot = deck.root; self.deckEntry = deck.entry
                    let to = "/" + deck.entry.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
                    answer(200, ["ok": true, "kind": "deck", "port": Int(self.deckPort), "src": DeckOriginRules.enterPathAndQuery(key: self.deckKey, to: to)])
                }
            }
        }
        Self.log("presenter upload done (\(kind))")
    }

    private func dropDeck() {
        if let r = deckRoot { try? FileManager.default.removeItem(at: r) }
        deckRoot = nil; deckEntry = nil
    }

    /// The page hears the slide count whenever the deck's status says it (also once, at once, if a deck is already open).
    private func watchDeck() {
        deckWatch = PresentationFeed.shared.$status
            .compactMap { status -> Int? in if case .slides(_, let count) = status { return count }; return nil }
            .removeDuplicates()
            .receive(on: queue)
            .sink { [weak self] count in self?.presenter?.sendText(PresenterRules.deckMessage(count: count)) }
    }

    private func presenterMessage(_ m: WebSocketParser.Message, from c: Connection) {
        guard presenter === c else { return }
        switch m {
        case .text(let t):
            switch PresenterRules.parse(t) {
            case .goTo(let n): presenterWork.async { PresentationFeed.shared.goTo(slide: n) }
            case .stop: Self.log("presenter pressed Stop"); presenterWork.async { PresentationFeed.shared.presenterStopped() }
            case .hello: presenterWork.async { PresentationFeed.shared.presenterHello() }
            case .phone(.config(let cfg)): presenterDecoder.configure(cfg)
            case .phone(.ping): c.sendText(WifiCamWire.pongMessage)
            case .phone(.note(let text)): Self.log("presenter says: \(text)")
            case .phone(.bye(let why)), .phone(.leave(let why)): c.byeReason = why; Self.log("presenter is closing the socket: \(why)")
            default: break
            }
        case .binary(let d):
            guard let h = WifiCamWire.parseFrameHeader(d), !h.kind.isAudio else { return }
            presenterDecoder.submit(h, Data(d.dropFirst(WifiCamWire.FrameHeader.payloadOffset)))
        default: break
        }
    }

    fileprivate func handle(_ req: WifiHTTPRequest, leftover: Data = Data(), on c: Connection) {
        if c.isDeckOrigin { handleDeckOrigin(req, on: c); return }
        if c.secure, let route = PresenterRules.route(path: req.path, query: req.query) {
            handlePresenter(route, req, leftover: leftover, on: c); return
        }
        guard req.method == "GET" else { c.respond(WifiHTTPResponse.page(status: 405, text: "Not allowed.")); return }
        if c.secure, req.path == "/ws" {
            // R47.4: no code is checked here any more: the page's first message says who it is, and a known device needs none.
            guard req.isWebSocketUpgrade, let key = req.headers["sec-websocket-key"] else {
                c.respond(WifiHTTPResponse.page(status: 400, text: "Not a socket request.")); return
            }
            c.urlToken = req.query["k"]
            c.becomeSocket(handshake: WebSocketHandshake.upgradeResponse(clientKey: key))
            return
        }
        // The page itself is served to anyone on the network: it is only HTML, and what it may do is decided by its hello.
        guard let f = file(for: req.path, secure: c.secure) else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return }
        if f.data.isEmpty { c.respond(WifiHTTPResponse.page(status: 404, text: "This page is missing from this build of Greenroom.")); return }
        c.respond(WifiHTTPResponse.make(status: 200, contentType: WifiHTTPResponse.contentType(forFile: f.name), body: f.data))
    }

    fileprivate func socketMessage(_ m: WebSocketParser.Message, from c: Connection) {
        if c.isPresenter { presenterMessage(m, from: c); return }   // S4: never the phone's path
        switch m {
        case .text(let t):
            let message = WifiCamWire.parsePhoneMessage(t)
            if case .hello(let h) = message { handleHello(h, from: c); return }
            // R50: the page's own account of itself, and the answer to its ping, from any socket that has said hello.
            if case .ping = message { c.sendText(WifiCamWire.pongMessage); return }
            if case .note(let text) = message { Self.log("phone says: \(text)"); return }
            if case .bye(let why) = message { c.byeReason = why; Self.log("phone is closing the socket: \(why)"); return }
            if case .leave(let why) = message {
                c.byeReason = why; Self.log("phone has left: \(why)")
                // A goodbye from a socket the same phone has since replaced is not its leaving.
                if rooms, let id = c.deviceID, book.live?.deviceID != id || book.live?.conn == c.serial { book.leave(id: id); onBook?(book) }
                return
            }
            guard book.live?.conn == c.serial else { return }   // only the live socket may do anything else
            switch message {
            case .config(let cfg): onConfig?(cfg)
            case .audio(let cfg): onAudioConfig?(cfg)
            case .audioOff(let why): Self.log("phone sends no microphone: \(why)"); onAudioConfig?(nil)
            case .away(let on):
                Self.log("page \(on ? "went to the background" : "came back")"); book.away(conn: c.serial, on, now: clock); c.away = on
                if rooms { onBook?(book) }
            case .hello, .ping, .note, .bye, .leave, .unknown: break
            }
        case .binary(let d):
            guard book.live?.conn == c.serial, let h = WifiCamWire.parseFrameHeader(d) else { return }
            if h.kind.isAudio { onAudio?(h, Data(d.dropFirst(WifiCamWire.FrameHeader.payloadOffset))); return }   // R122: not a picture
            let now = clock
            book.frame(conn: c.serial, now: now)
            feedMark = now
            if let gap = stats.record(bytes: d.count, at: now) { Self.log(String(format: "frame gap %.1f s", gap)) }
            onFrame?(h, Data(d.dropFirst(WifiCamWire.FrameHeader.payloadOffset)))
        default: break
        }
    }

    /// R47.1, R47.4, R47.5: who a hello is, and what it is told.
    private func handleHello(_ h: WifiCamWire.Hello, from c: Connection) {
        c.helloed = true
        let tokenOK = WifiCamWire.tokensMatch(h.token ?? c.urlToken, token)
        let pairedBefore = book.devices.count
        let admission = book.hello(conn: c.serial, id: h.id, device: h.device, kind: h.kind, tokenOK: tokenOK, now: clock)
        switch admission {
        case .accepted(let fresh, let replacing):
            c.deviceID = h.id ?? WifiDeviceRules.legacyID(device: h.device)
            if let n = replacing, let old = bySerial[n], old !== c { old.close(code: 4000, reason: "replaced") }
            if fresh {
                c.away = false
                c.sendText(WifiCamWire.welcomeMessage(macName: macName, version: pageVersion))
                if WifiFeedRules.pageIsOld(reported: h.pageVersion, current: pageVersion) { Self.log(WifiFeedRules.oldPageLine(reported: h.pageVersion)) }
                lastRestart = nil
                if inUse { c.sendText(WifiCamWire.inUseMessage(true)) }
                if keeps { c.sendText(WifiCamWire.keepsMessage(true)) }
                stats.reset()
                Self.log("session starts: \(h.device) \(h.codec) \(h.width)\u{00D7}\(h.height) @ \(h.fps) fps")
                onSessionStart?(h)
            }
            if c.serial == book.live?.conn { feedMark = clock }   // a rebuilt encoder gets a grace period
            onHello?(h)
        case .notPaired:
            c.sendText(WifiCamWire.notPairedMessage(macName: macName)); c.close(code: 4003, reason: "not paired")
        case .removed:
            c.sendText(WifiCamWire.removedMessage(macName: macName)); c.close(code: 4004, reason: "removed")
        case .busy(let other):
            c.deviceID = h.id ?? WifiDeviceRules.legacyID(device: h.device)
            Self.log("\(h.device) waits: \(other) is the camera right now")
            c.sendText(WifiCamWire.busyMessage(macName: macName, other: other)); c.close(code: 4002, reason: "busy")
        }
        if let merge = book.lastMerge {
            onMerge?(merge)
        }
        if book.devices.count > pairedBefore || book.lastMerge != nil {
            // R47.4: the code pairs one device and is replaced, so a photographed QR is of no use.
            token = WifiCamWire.makeToken()
            if running, let a = address() { announce(a, nil) }
        }
        onBook?(book)
    }

    // MARK: Addresses

    static func currentLANAddress() -> String? { WifiCamWire.chooseLANAddress(localIPv4Pairs()) }

    static func localIPv4Pairs() -> [(name: String, address: String)] {
        var out: [(String, String)] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let i = cur.pointee
            if let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), Int32(i.ifa_flags) & IFF_UP != 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    out.append((String(cString: i.ifa_name), String(cString: host)))
                }
            }
            p = i.ifa_next
        }
        return out
    }

    static func log(_ s: String) { WifiCamLog.line("Wifi camera: \(s)") }
}

// MARK: - One connection

private final class Connection {
    let nw: NWConnection
    let secure: Bool
    /// S8: accepted on the deck origin's port (decks and mirrored sites), apart from the presenter page.
    let isDeckOrigin: Bool
    let serial: Int
    unowned let server: WifiCamServer
    /// The code in the socket's URL (an older page sends it there instead of in its hello).
    var urlToken: String?
    var helloed = false
    /// Who said hello on it.
    var deviceID: String?
    /// Stage mode's presenter socket (never in the phone book), and one that a newer presenter replaced.
    var isPresenter = false
    var isReplaced = false
    private var upload: Upload?
    private struct Upload { var handle: FileHandle; var url: URL; var remaining: Int; var name: String?; var first = Data() }
    /// The page said it went to the background (R47.7).
    var away = false
    private var head = Data()
    private var parser = WebSocketParser()
    private var isSocket = false
    var isCameraSocket: Bool { isSocket && !isPresenter }
    private var done = false
    private var lastHeard = Date()
    private let opened = Date()
    /// Why the page said it was closing (its "bye" message), kept for the line when the socket ends.
    var byeReason: String?
    /// What ended this connection, for the log line ("read error ...", "page closed code 1001").
    private var endReason = "closed"
    private var watchdog: DispatchSourceTimer?

    /// S8: when a reply started being worked on and how long it may take (nil = nothing pending, idleness decides).
    private var workStart: Date?
    private var workLimit = PresenterRules.requestSeconds
    /// A mirrored response being streamed through this connection, and how much of it the network has not taken yet.
    private var stream: MirrorFetcher.Stream?
    private var streamPending = 0
    private var streamPaused = false

    init(_ nw: NWConnection, secure: Bool, isDeckOrigin: Bool = false, server: WifiCamServer, serial: Int) {
        self.nw = nw; self.secure = secure; self.isDeckOrigin = isDeckOrigin; self.server = server; self.serial = serial
    }

    /// S8: a reply is being worked on (a link check, a mirrored response, unpacking an upload): the idle cut is off and
    /// this limit, counted from now, applies instead.
    func working(limit: Double) { workStart = Date(); workLimit = limit }

    func start() {
        nw.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled: finish()
            default: break
            }
        }
        nw.start(queue: server.queue)
        receive()
        watchIdle()
    }

    /// S8: a connection that is not a socket is let go when it is IDLE (nothing received for `PresenterRules.idleSeconds`,
    /// nothing being worked on), or when the work it started takes longer than its own limit. A browser that opens a
    /// connection and never speaks is the first case; a slow link check or a long mirrored video is not cut by it.
    private func watchIdle() {
        server.queue.asyncAfter(deadline: .now() + 1) { [self] in
            guard !done, !isSocket else { return }
            let now = Date()
            if PresenterRules.shouldCut(idle: now.timeIntervalSince(lastHeard), uploading: upload != nil,
                                        workElapsed: workStart.map { now.timeIntervalSince($0) }, workLimit: workLimit) {
                cancel(why: workStart == nil ? "idle" : "took too long")
            } else { watchIdle() }
        }
    }

    func cancel(why: String? = nil) {
        if let why, endReason == "closed" { endReason = why }
        nw.cancel(); finish()
    }

    private func finish() {
        guard !done else { return }
        done = true
        if let u = upload { try? u.handle.close(); try? FileManager.default.removeItem(at: u.url); upload = nil; server.releaseUploadSlot() }
        stream?.cancel(); stream = nil
        if isSocket && !isPresenter {
            let secs = Int(Date().timeIntervalSince(opened))
            WifiCamServer.log("socket \(serial) ended after \(secs) s: \(endReason)" + (byeReason.map { " (phone said: \($0))" } ?? ""))
        }
        watchdog?.cancel(); watchdog = nil
        server.finished(self)
    }

    private func receive() {
        nw.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, isComplete, error in
            guard !done else { return }
            if let data, !data.isEmpty {
                lastHeard = Date()
                if upload != nil { feedUpload(data) } else if isSocket { feedSocket(data) } else { feedHead(data) }
            }
            if let error { cancel(why: "read error \(error)"); return }
            if isComplete { cancel(why: "the phone closed the connection (end of stream, no close frame)"); return }
            if !done { receive() }
        }
    }

    private func feedHead(_ data: Data) {
        head.append(data)
        switch WifiHTTPRequest.parse(head) {
        case .needMore: break
        case .invalid: respond(WifiHTTPResponse.page(status: 400, text: "Bad request."))
        case .request(let r, let used):
            working(limit: PresenterRules.requestSeconds)
            let rest = head.dropFirst(used)
            head = Data(); server.handle(r, leftover: Data(rest), on: self)
        }
    }

    private func feedSocket(_ data: Data) {
        parser.append(data)
        while !done {
            switch parser.next() {
            case .needMore: return
            case .failure(let why): endReason = "framing error: \(why)"; close(code: 1002, reason: "protocol"); return
            case .message(let m):
                switch m {
                case .ping(let p): send(WebSocketEncoder.frame(.pong, p))
                case .close(let code, let reason):
                    endReason = "the page closed it, " + WifiFeedRules.closeLine(code: code, reason: reason)
                    send(WebSocketEncoder.close(code: 1000)); cancelSoon(); return
                default: server.socketMessage(m, from: self)
                }
            }
        }
    }

    /// A PDF body straight to disk (S3.1): `length` bytes, the first ones may already be in `leftover`.
    func beginUpload(to url: URL, length: Int, leftover: Data, name: String?) -> Bool {
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let h = try? FileHandle(forWritingTo: url) else { return false }
        upload = Upload(handle: h, url: url, remaining: length, name: name)
        workStart = nil   // the body's own stall rule applies while it arrives
        if !leftover.isEmpty { feedUpload(leftover) }
        watchUpload()
        return true
    }

    private func watchUpload() {
        server.queue.asyncAfter(deadline: .now() + PresenterRules.uploadStallSeconds) { [self] in
            guard upload != nil, !done else { return }
            if Date().timeIntervalSince(lastHeard) >= PresenterRules.uploadStallSeconds { abortUpload(status: 400, text: "The upload stalled.") }
            else { watchUpload() }
        }
    }

    private func abortUpload(status: Int, text: String) {
        if let u = upload { try? u.handle.close(); try? FileManager.default.removeItem(at: u.url) }
        upload = nil
        server.releaseUploadSlot()
        respond(WifiHTTPResponse.page(status: status, text: text))
    }

    private func feedUpload(_ data: Data) {
        guard var u = upload else { return }
        let part = data.prefix(u.remaining)
        if u.first.count < 1024 { u.first.append(part.prefix(1024 - u.first.count)) }
        do { try u.handle.write(contentsOf: part) } catch { upload = u; abortUpload(status: 400, text: "Couldn\u{2019}t save the file on this Mac."); return }
        u.remaining -= part.count
        upload = u
        guard u.remaining == 0 else { return }
        try? u.handle.close()
        upload = nil
        server.uploadFinished(u.url, name: u.name, first: u.first, on: self)
    }

    /// One answer, then close.
    func respond(_ data: Data) {
        nw.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in cancel() })
    }

    // MARK: A streamed answer (the mirror)

    func attach(_ s: MirrorFetcher.Stream) { stream = s }

    /// A piece of a streamed answer. When the network is slow to take it the source is paused, so a big file never piles
    /// up in memory.
    func streamSend(_ data: Data) {
        guard !done, !data.isEmpty else { return }
        streamPending += data.count
        nw.send(content: data, completion: .contentProcessed { [self] _ in
            streamPending -= data.count
            if streamPaused, streamPending < 1 << 20 { streamPaused = false; stream?.resume() }
        })
        if streamPending > 4 << 20, !streamPaused { streamPaused = true; stream?.pause() }
    }

    /// The end of a streamed answer: close once everything queued has gone out.
    func streamEnd() {
        guard !done else { return }
        nw.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in cancel() })
    }

    func becomeSocket(handshake: Data) {
        isSocket = true
        workStart = nil
        send(handshake)
        // R50.3: the Mac pings every 2 s and a browser answers by itself (even when its page is busy), so the answer, the
        // page's own ping or any frame counts as alive; ten seconds of nothing at all means it is gone (longer once the
        // page said it went to the background).
        let t = DispatchSource.makeTimerSource(queue: server.queue)
        t.schedule(deadline: .now() + WifiFeedRules.pingInterval, repeating: WifiFeedRules.pingInterval)
        t.setEventHandler { [weak self] in
            guard let self, !self.done else { return }
            let quiet = Date().timeIntervalSince(self.lastHeard)
            if WifiFeedRules.isDead(silentFor: quiet, away: self.away) {
                self.cancel(why: "silent for \(Int(quiet)) s (no frame, message or pong)"); return
            }
            self.send(WebSocketEncoder.frame(.ping))
            self.server.tick(self)
        }
        t.resume()
        watchdog = t
        // R47.1: a socket has to say hello soon (the page does it the moment it opens).
        server.queue.asyncAfter(deadline: .now() + WifiDeviceRules.helloDeadline) { [self] in if !helloed && !done { cancel(why: "no hello") } }
        if !head.isEmpty { head = Data() }
    }

    func sendText(_ s: String) { send(WebSocketEncoder.text(s)) }

    func close(code: UInt16, reason: String) {
        if endReason == "closed" { endReason = "the Mac closed it, " + WifiFeedRules.closeLine(code: code, reason: reason) }
        send(WebSocketEncoder.close(code: code, reason: reason))
        cancelSoon()
    }

    private func cancelSoon() { server.queue.asyncAfter(deadline: .now() + 0.3) { [self] in cancel() } }

    private func send(_ data: Data) {
        guard !done else { return }
        nw.send(content: data, completion: .contentProcessed { _ in })
    }
}

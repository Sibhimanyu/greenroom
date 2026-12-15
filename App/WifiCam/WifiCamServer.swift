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

    let queue = DispatchQueue(label: "greenroom.wificam.server", qos: .userInitiated)

    private var httpListener: NWListener?
    private var httpsListener: NWListener?
    private var monitor: NWPathMonitor?
    private var token = WifiCamWire.makeToken()
    private var ip: String?
    private var httpPort: UInt16 = 0, httpsPort: UInt16 = 0
    private var running = false
    private var generation = 0
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var bySerial: [Int: Connection] = [:]
    private var serial = 0
    private var book: WifiDeviceBook
    private var inUse = false
    private var stats = WifiFeedRules.Stats()
    /// R51.1: fingerprint of the page files in this build (computed once, from the bundle).
    private lazy var pageVersion: String = WifiFeedRules.pageVersion(of: ["cam.html", "cam.js", "rules.js"].map { Self.bundleData($0) })
    /// R51.2: when the live socket last sent a picture or a hello, and when the Mac last asked it to restart.
    private var feedMark: Double = 0
    // Stage mode's presenter (S3, S4, S6): one socket, apart from the phone's book; its own token and decoder.
    private let presenterToken = WifiCamWire.makeToken()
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
            let identity: sec_identity_t
            do { identity = try WifiCamIdentity.load(lanIP: lanIP) } catch {
                Self.log("certificate failed: \(error)")
                running = false; monitor?.cancel(); monitor = nil
                announce(nil, "Couldn\u{2019}t make the secure certificate: \(error)")
                return
            }
            let http = NWParameters.tcp
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
            let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
            let https = NWParameters(tls: tls, tcp: tcp)
            listen(params: http, preferred: WifiCamWire.preferredHTTPPort, secure: false, gen: gen) { [self] in
                listen(params: https, preferred: WifiCamWire.preferredHTTPSPort, secure: true, gen: gen) { [self] in
                    guard gen == generation else { return }
                    let a = address(); Self.log("listening on \(a?.ip ?? "?"), http \(httpPort), https \(httpsPort)")
                    announce(a, nil)
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard running || httpListener != nil else { return }
            running = false; generation += 1
            httpListener?.cancel(); httpsListener?.cancel(); httpListener = nil; httpsListener = nil
            monitor?.cancel(); monitor = nil
            let hadLive = book.live != nil
            for c in connections.values { c.cancel() }
            connections.removeAll(); bySerial.removeAll(); book.dropLive()
            ip = nil; httpPort = 0; httpsPort = 0; inUse = false
            Self.log("stopped")
            DispatchQueue.main.async { PresentationFeed.shared.presenterPageURL = nil }
            if hadLive { onSessionEnd?(); onBook?(book) }
        }
    }

    /// "New code": a fresh token. Devices already paired keep working (R47); only the old QR stops pairing.
    func newCode() {
        queue.async { [self] in
            token = WifiCamWire.makeToken()
            Self.log("new code")
            if running, let a = address() { announce(a, nil) }
        }
    }

    /// R47.4: forget a device. If it is connected it is told ("removed") and the socket closes.
    func remove(deviceID: String) {
        queue.async { [self] in
            let result = book.remove(id: deviceID)
            guard result.existed else { return }
            if let n = result.closeConn, let c = bySerial[n] {
                c.sendText(WifiCamWire.removedMessage(macName: macName)); c.close(code: 4004, reason: "removed")
                onSessionEnd?()
            }
            onBook?(book)
        }
    }

    /// R47.6: "Disconnect": the device is told ("paused") and the socket closes; it stays paired.
    func disconnect(deviceID: String) {
        queue.async { [self] in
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

    private func listen(params: NWParameters, preferred: UInt16, secure: Bool, gen: Int, then: @escaping () -> Void) {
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
                    if secure { httpsListener = listener; httpsPort = got } else { httpListener = listener; httpPort = got }
                    then()
                case .failed(let error):
                    listener.cancel()
                    if !settled, port != nil { attempt(port: nil) }
                    else if !settled { fatal("\(error)") }
                    else { Self.log("\(secure ? "https" : "http") listener failed: \(error)") }
                default: break
                }
            }
            listener.newConnectionHandler = { [self] nw in accept(nw, secure: secure) }
            listener.start(queue: queue)
        }
        attempt(port: preferred)
    }

    private func fatal(_ why: String) {
        Self.log("couldn\u{2019}t listen: \(why)")
        running = false; generation += 1
        httpListener?.cancel(); httpsListener?.cancel(); httpListener = nil; httpsListener = nil
        monitor?.cancel(); monitor = nil
        announce(nil, "Couldn\u{2019}t open a network port: \(why)")
    }

    private func startMonitor() {
        monitor?.cancel()
        let m = NWPathMonitor()
        var first = true
        m.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            if first { first = false; return }
            self.queue.async { self.addressMayHaveChanged() }
        }
        m.start(queue: queue)
        monitor = m
    }

    /// The network changed: the QR code has to carry the new address (the certificate keeps working, the phone
    /// already accepted it).
    private func addressMayHaveChanged() {
        guard running else { return }
        let now = Self.currentLANAddress()
        if httpPort != 0, httpsPort != 0 {
            guard now != ip else { return }
            ip = now
            Self.log("address now \(now ?? "none")")
            announce(address(), now == nil ? "No wifi address found. Connect this Mac to wifi." : nil)
        } else if ip == nil, now != nil {
            // Was waiting for a network, and nothing is listening yet: start from scratch.
            running = false
            start()
        }
    }

    // MARK: Connections

    private func accept(_ nw: NWConnection, secure: Bool) {
        serial += 1
        let c = Connection(nw, secure: secure, server: self, serial: serial)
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
        if book.closed(conn: c.serial) != nil { onSessionEnd?(); onBook?(book) }
    }

    /// A page or file for a path, or nil.
    fileprivate func file(for path: String, secure: Bool) -> (name: String, data: Data)? {
        let name: String?
        switch (secure, path) {
        case (false, "/"): name = "intro.html"
        case (true, "/cam"): name = "cam.html"
        case (true, "/cam.js"): name = "cam.js"
        case (true, "/rules.js"): name = "rules.js"
        case (true, "/cam.css"): name = "cam.css"
        default: name = nil
        }
        guard let name else { return nil }
        if secure, name == "cam.html" {
            // R51.1: the script is asked for by its version, so a cached copy is never reused for a new build.
            var html = String(decoding: Self.bundleData(name), as: UTF8.self)
            html = html.replacingOccurrences(of: "/cam.js", with: "/cam.js?v=\(pageVersion)")
                .replacingOccurrences(of: "/rules.js", with: "/rules.js?v=\(pageVersion)")
            return (name, Data(html.utf8))
        }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Web"), let data = try? Data(contentsOf: url) else {
            return (name, Data())
        }
        return (name, data)
    }

    private static func bundleData(_ file: String) -> Data {
        let base = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        return Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Web").flatMap { try? Data(contentsOf: $0) } ?? Data()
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
        var pathToken = false
        switch route { case .deck, .site: pathToken = true; default: break }
        guard pathToken || PresenterRules.authorized(query: req.query, token: presenterToken) else {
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
        case .site(let t, let path):
            guard WifiCamWire.tokensMatch(t, presenterToken) else { c.respond(WifiHTTPResponse.page(status: 403, text: "This link is not valid.")); return }
            serveMirror(path: path, req: req, on: c)
        case .deck(let t, let path):
            guard WifiCamWire.tokensMatch(t, presenterToken) else { c.respond(WifiHTTPResponse.page(status: 403, text: "This link is not valid.")); return }
            serveDeck(path: path, on: c)
        case .upload:
            switch PresenterRules.uploadVerdict(contentLength: req.headers["content-length"]) {
            case .refuse(let status, let text): c.respond(WifiHTTPResponse.page(status: status, text: text))
            case .ok(let length):
                let dir = Self.presenterFolder
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = dir.appendingPathComponent("deck-\(UUID().uuidString).pdf")
                guard c.beginUpload(to: file, length: length, leftover: leftover, name: req.query["n"]) else {
                    c.respond(WifiHTTPResponse.page(status: 400, text: "Couldn\u{2019}t save the file on this Mac.")); return
                }
                Self.log("presenter upload starts (\(length / 1024) KB)")
            }
        }
    }

    /// S3.2: for a link that is not a known player, the page asks first: does the site allow being framed? If so the
    /// page frames it itself ("direct"); if not (X-Frame-Options, frame-ancestors, or plain http) the Mac serves a
    /// mirror of the site under /present/site/<token>/ ("mirror"). One mirrored origin per session.
    private func probeLink(_ text: String, on c: Connection) {
        func answer(_ obj: [String: Any]) {
            let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
            c.respond(WifiHTTPResponse.make(status: 200, contentType: "application/json", body: d))
        }
        guard let link = PresenterLinkRules.normalize(text), let pasted = URL(string: link.url) else {
            answer(["mode": "invalid", "error": "That does not look like a link."]); return
        }
        var request = URLRequest(url: pasted, timeoutInterval: 15)
        request.setValue("text/html,*/*", forHTTPHeaderField: "Accept")
        let token = presenterToken
        let parent = httpsPort != 0 && ip != nil ? "https://\(ip!):\(httpsPort)" : nil
        Task { [weak self] in
            do {
                let (_, response) = try await URLSession(configuration: .ephemeral).bytes(for: request)   // headers only; the body is not read
                guard let http = response as? HTTPURLResponse else { answer(["mode": "direct", "src": link.url]); return }
                let final = http.url ?? pasted
                let mode = PresenterFrameRules.mode(url: final, xFrameOptions: http.value(forHTTPHeaderField: "X-Frame-Options"),
                                                    csp: http.value(forHTTPHeaderField: "Content-Security-Policy"), parentOrigin: parent)
                if mode == .mirror, let origin = PresenterFrameRules.origin(of: final) {
                    self?.queue.async { self?.mirrorOrigin = origin }
                    Self.log("presenter link: mirroring \(origin.host ?? "?")")
                    answer(["mode": "mirror", "src": PresenterFrameRules.mirrorSource(final: final, pasted: pasted, token: token)])
                } else {
                    answer(["mode": "direct", "src": link.url])
                }
            } catch {
                answer(["mode": "direct", "src": link.url])   // the Mac could not look: let the browser try
            }
        }
    }

    /// The mirror: GET <origin>/<path> for the pasted site, with the headers that forbid framing left out.
    private func serveMirror(path: String, req: WifiHTTPRequest, on c: Connection) {
        guard let origin = mirrorOrigin,
              let url = PresenterFrameRules.upstreamURL(origin: origin, path: path, rawQuery: req.rawQuery) else {
            c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        for h in ["Accept", "Accept-Language", "User-Agent"] { if let v = req.headers[h.lowercased()] { request.setValue(v, forHTTPHeaderField: h) } }
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            guard let data, let http = response as? HTTPURLResponse else {
                c.respond(WifiHTTPResponse.page(status: 404, text: "That page could not be reached from the Mac.")); return
            }
            let type = http.value(forHTTPHeaderField: "Content-Type") ?? PresenterDeckRules.mimeType(forPath: path)
            c.respond(WifiHTTPResponse.make(status: http.statusCode == 304 ? 200 : http.statusCode, contentType: type, body: data))
        }.resume()
    }

    /// A file of the uploaded HTML deck.
    private func serveDeck(path: String, on c: Connection) {
        guard let root = deckRoot, PresenterDeckRules.isSafeRequestPath(path) else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return }
        var rel = path
        if rel.isEmpty { rel = deckEntry ?? "index.html" } else if rel.hasSuffix("/") { rel += "index.html" }
        var file = root.appendingPathComponent(rel).resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir), isDir.boolValue { file = file.appendingPathComponent("index.html") }
        guard PresenterDeckRules.isInside(base: root.resolvingSymlinksInPath().path, path: file.path),
              let data = try? Data(contentsOf: file) else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return }
        c.respond(WifiHTTPResponse.make(status: 200, contentType: PresenterDeckRules.mimeType(forPath: file.path), body: data))
    }

    /// Opens an uploaded .html or .zip as a deck folder: returns the entry page (relative), or nil with the words to say.
    private static func makeDeck(from file: URL, kind: PresenterDeckRules.UploadKind) -> (root: URL, entry: String)?  {
        let fm = FileManager.default
        let root = presenterFolder.appendingPathComponent("site-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: root, withIntermediateDirectories: true) } catch { return nil }
        func fail() -> (root: URL, entry: String)? { try? fm.removeItem(at: root); return nil }
        if kind == .html {
            do { try fm.copyItem(at: file, to: root.appendingPathComponent("index.html")) } catch { return fail() }
            return (root, "index.html")
        }
        // A zip: look at every name before anything is written, unpack with ditto, then check what landed.
        let list = Process(); list.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo"); list.arguments = ["-1", file.path]
        let pipe = Pipe(); list.standardOutput = pipe; list.standardError = FileHandle.nullDevice
        do { try list.run() } catch { return fail() }
        let names = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        list.waitUntilExit()
        guard list.terminationStatus == 0, !names.isEmpty, names.allSatisfy(PresenterDeckRules.isSafeEntry) else { return fail() }
        let ditto = Process(); ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); ditto.arguments = ["-x", "-k", file.path, root.path]
        ditto.standardOutput = FileHandle.nullDevice; ditto.standardError = FileHandle.nullDevice
        do { try ditto.run() } catch { return fail() }
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { return fail() }
        let base = root.resolvingSymlinksInPath().path
        var files: [String] = []
        if let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey], options: []) {
            for case let item as URL in walk {
                let v = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                if v?.isSymbolicLink == true { return fail() }                       // a link could point out of the folder
                guard PresenterDeckRules.isInside(base: base, path: item.resolvingSymlinksInPath().path) else { return fail() }
                if v?.isRegularFile == true { files.append(String(item.resolvingSymlinksInPath().path.dropFirst(base.count + 1))) }
            }
        }
        guard let entry = PresenterDeckRules.entryPage(files: files) else { return fail() }
        return (root, entry)
    }

    static var presenterFolder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("GreenroomPresenter", isDirectory: true) }

    /// An upload finished (on `queue`): a PDF goes to the deck; an .html or .zip becomes a folder the Mac serves and the
    /// page plays like a live link. This answers the upload.
    fileprivate func uploadFinished(_ file: URL, name: String?, first: Data, on c: Connection) {
        func answer(_ status: Int, _ obj: [String: Any]) {
            let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
            c.respond(WifiHTTPResponse.make(status: status, contentType: "application/json", body: d))
        }
        let kind = PresenterDeckRules.uploadKind(head: first, filename: name)
        let previous = lastPDF
        let token = presenterToken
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
                    self?.queue.async { self?.dropDeck() }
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
                        ? "That zip could not be opened as a deck. It needs an index.html (or one .html page) and must hold only files."
                        : "That page could not be saved on this Mac."])
                    return
                }
                self?.queue.async {
                    self?.dropDeck(); self?.deckRoot = deck.root; self?.deckEntry = deck.entry
                    answer(200, ["ok": true, "kind": "deck", "src": "/present/deck/\(token)/\(deck.entry.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/"))"])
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
            case .phone(.config(let cfg)): presenterDecoder.configure(cfg)
            case .phone(.ping): c.sendText(WifiCamWire.pongMessage)
            case .phone(.note(let text)): Self.log("presenter says: \(text)")
            case .phone(.bye(let why)): c.byeReason = why; Self.log("presenter is closing the socket: \(why)")
            default: break
            }
        case .binary(let d):
            guard let h = WifiCamWire.parseFrameHeader(d) else { return }
            presenterDecoder.submit(h, Data(d.dropFirst(WifiCamWire.FrameHeader.payloadOffset)))
        default: break
        }
    }

    fileprivate func handle(_ req: WifiHTTPRequest, leftover: Data = Data(), on c: Connection) {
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
            guard book.live?.conn == c.serial else { return }   // only the live socket may do anything else
            switch message {
            case .config(let cfg): onConfig?(cfg)
            case .away(let on): Self.log("page \(on ? "went to the background" : "came back")"); book.away(conn: c.serial, on); c.away = on
            case .hello, .ping, .note, .bye, .unknown: break
            }
        case .binary(let d):
            guard book.live?.conn == c.serial, let h = WifiCamWire.parseFrameHeader(d) else { return }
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
            if let n = replacing, let old = bySerial[n], old !== c { old.close(code: 4000, reason: "replaced") }
            if fresh {
                c.away = false
                c.sendText(WifiCamWire.welcomeMessage(macName: macName, version: pageVersion))
                if WifiFeedRules.pageIsOld(reported: h.pageVersion, current: pageVersion) { Self.log(WifiFeedRules.oldPageLine(reported: h.pageVersion)) }
                lastRestart = nil
                if inUse { c.sendText(WifiCamWire.inUseMessage(true)) }
                stats.reset()
                Self.log("session starts: \(h.device) \(h.codec) \(h.width)\u{00D7}\(h.height) @ \(h.fps) fps")
                onSessionStart?(h)
            }
            if c.serial == book.live?.conn { feedMark = clock }   // a rebuilt encoder gets a grace period
            onHello?(h)
        case .notPaired:
            Self.log("a device was not paired and had no valid code")
            c.sendText(WifiCamWire.notPairedMessage(macName: macName)); c.close(code: 4003, reason: "not paired")
        case .removed:
            Self.log("a removed device tried to connect without the code")
            c.sendText(WifiCamWire.removedMessage(macName: macName)); c.close(code: 4004, reason: "removed")
        case .busy(let other):
            Self.log("\(h.device) waits: \(other) is the camera right now")
            c.sendText(WifiCamWire.busyMessage(macName: macName, other: other)); c.close(code: 4002, reason: "busy")
        }
        if let merge = book.lastMerge {
            Self.log(WifiDeviceRules.mergeLine(device: merge.device, oldID: merge.oldID, newID: merge.newID))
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
    let serial: Int
    unowned let server: WifiCamServer
    /// The code in the socket's URL (an older page sends it there instead of in its hello).
    var urlToken: String?
    var helloed = false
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
    private var done = false
    private var lastHeard = Date()
    private let opened = Date()
    /// Why the page said it was closing (its "bye" message), kept for the line when the socket ends.
    var byeReason: String?
    /// What ended this connection, for the log line ("read error ...", "page closed code 1001").
    private var endReason = "closed"
    private var watchdog: DispatchSourceTimer?

    init(_ nw: NWConnection, secure: Bool, server: WifiCamServer, serial: Int) { self.nw = nw; self.secure = secure; self.server = server; self.serial = serial }

    func start() {
        nw.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled: finish()
            default: break
            }
        }
        nw.start(queue: server.queue)
        receive()
        // A browser that opens a socket and never speaks is let go.
        server.queue.asyncAfter(deadline: .now() + 10) { [self] in if !isSocket && upload == nil && !done { cancel() } }
    }

    func cancel(why: String? = nil) {
        if let why, endReason == "closed" { endReason = why }
        nw.cancel(); finish()
    }

    private func finish() {
        guard !done else { return }
        done = true
        if let u = upload { try? u.handle.close(); try? FileManager.default.removeItem(at: u.url); upload = nil }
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

    func becomeSocket(handshake: Data) {
        isSocket = true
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

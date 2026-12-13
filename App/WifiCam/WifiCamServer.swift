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
    private var lastRestart: Double?

    init(devices: [WifiPairedDevice] = []) { book = WifiDeviceBook(devices: devices) }

    private var macName: String { Host.current().localizedName ?? "Mac" }
    private var clock: Double { ProcessInfo.processInfo.systemUptime }
    private var live: Connection? { book.live.flatMap { bySerial[$0.conn] } }

    // MARK: Lifecycle

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true; generation += 1
            let gen = generation
            startMonitor()
            guard let lanIP = Self.currentLANAddress() else {
                // Stays "running": the network monitor starts it properly when a wifi address appears.
                onAddress?(nil, "No wifi address found. Connect this Mac to wifi.")
                return
            }
            ip = lanIP
            let identity: sec_identity_t
            do { identity = try WifiCamIdentity.load(lanIP: lanIP) } catch {
                Self.log("certificate failed: \(error)")
                running = false; monitor?.cancel(); monitor = nil
                onAddress?(nil, "Couldn\u{2019}t make the secure certificate: \(error)")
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
                    onAddress?(a, nil)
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
            if hadLive { onSessionEnd?(); onBook?(book) }
        }
    }

    /// "New code": a fresh token. Devices already paired keep working (R47); only the old QR stops pairing.
    func newCode() {
        queue.async { [self] in
            token = WifiCamWire.makeToken()
            Self.log("new code")
            if running, let a = address() { onAddress?(a, nil) }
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
        onAddress?(nil, "Couldn\u{2019}t open a network port: \(why)")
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
            onAddress?(address(), now == nil ? "No wifi address found. Connect this Mac to wifi." : nil)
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

    fileprivate func handle(_ req: WifiHTTPRequest, on c: Connection) {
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
            if running, let a = address() { onAddress?(a, nil) }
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
        server.queue.asyncAfter(deadline: .now() + 10) { [self] in if !isSocket && !done { cancel() } }
    }

    func cancel(why: String? = nil) {
        if let why, endReason == "closed" { endReason = why }
        nw.cancel(); finish()
    }

    private func finish() {
        guard !done else { return }
        done = true
        if isSocket {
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
                if isSocket { feedSocket(data) } else { feedHead(data) }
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
        case .request(let r, _): head = Data(); server.handle(r, on: self)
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

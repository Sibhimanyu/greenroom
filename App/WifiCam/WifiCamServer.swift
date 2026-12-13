//
//  WifiCamServer.swift
//  Greenroom
//
//  Phone over wifi (R35): the two listeners and the one phone. Plain HTTP serves only the intro page; HTTPS (a
//  self-signed certificate, `WifiCamIdentity`) serves the camera page, its two files and the WebSocket the video
//  comes in on. Everything runs on one serial queue; the parsing and framing are the pure files beside this one
//  (`WifiHTTPRequest`, `WebSocketParser`, `WifiCamWire`). Only one phone at a time: a second valid connection
//  replaces the first (close code 4000), and "New code" drops it (4001). Callbacks arrive on `queue`; the
//  coordinator hops to the main thread for anything published.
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
    var onPhoneConnected: (() -> Void)?
    var onHello: ((WifiCamWire.Hello) -> Void)?
    var onConfig: ((WifiCamWire.Config) -> Void)?
    var onFrame: ((WifiCamWire.FrameHeader, Data) -> Void)?
    var onPhoneGone: (() -> Void)?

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
    private var phone: Connection?
    private var inUse = false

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
            for c in connections.values { c.cancel() }
            connections.removeAll(); phone = nil
            ip = nil; httpPort = 0; httpsPort = 0; inUse = false
            Self.log("stopped")
        }
    }

    /// "New code": a fresh token; the current phone is dropped.
    func newCode() {
        queue.async { [self] in
            token = WifiCamWire.makeToken()
            phone?.close(code: 4001, reason: "new code")
            Self.log("new code")
            if running, let a = address() { onAddress?(a, nil) }
        }
    }

    func sendKeyframeRequest() { queue.async { [self] in phone?.sendText(WifiCamWire.keyframeMessage) } }

    func setInUse(_ on: Bool) {
        queue.async { [self] in
            guard on != inUse else { return }
            inUse = on
            phone?.sendText(WifiCamWire.inUseMessage(on))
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
        let c = Connection(nw, secure: secure, server: self)
        connections[ObjectIdentifier(c)] = c
        c.start()
    }

    fileprivate func finished(_ c: Connection) {
        connections[ObjectIdentifier(c)] = nil
        if phone === c { phone = nil; Self.log("phone gone"); onPhoneGone?() }
    }

    /// A page or file for a path, or nil.
    fileprivate func file(for path: String, secure: Bool) -> (name: String, data: Data)? {
        let name: String?
        switch (secure, path) {
        case (false, "/"): name = "intro.html"
        case (true, "/cam"): name = "cam.html"
        case (true, "/cam.js"): name = "cam.js"
        case (true, "/cam.css"): name = "cam.css"
        default: name = nil
        }
        guard let name else { return nil }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Web"), let data = try? Data(contentsOf: url) else {
            return (name, Data())
        }
        return (name, data)
    }

    fileprivate func handle(_ req: WifiHTTPRequest, on c: Connection) {
        guard req.method == "GET" else { c.respond(WifiHTTPResponse.page(status: 405, text: "Not allowed.")); return }
        if c.secure, req.path == "/ws" {
            guard WifiCamWire.tokensMatch(req.query["k"], token) else { c.respond(WifiHTTPResponse.page(status: 403, text: "This code is not valid.")); return }
            guard req.isWebSocketUpgrade, let key = req.headers["sec-websocket-key"] else {
                c.respond(WifiHTTPResponse.page(status: 400, text: "Not a socket request.")); return
            }
            if let old = phone, old !== c { old.close(code: 4000, reason: "replaced") }
            phone = c
            c.becomeSocket(handshake: WebSocketHandshake.upgradeResponse(clientKey: key))
            c.sendText(WifiCamWire.welcomeMessage(macName: Host.current().localizedName ?? "Mac"))
            if inUse { c.sendText(WifiCamWire.inUseMessage(true)) }
            Self.log("phone connected")
            onPhoneConnected?()
            return
        }
        if c.secure, req.path == "/cam", !WifiCamWire.tokensMatch(req.query["k"], token) {
            c.respond(WifiHTTPResponse.page(status: 403, text: "This code is not valid. Scan the code on the Mac again.")); return
        }
        guard let f = file(for: req.path, secure: c.secure) else { c.respond(WifiHTTPResponse.page(status: 404, text: "Not found.")); return }
        if f.data.isEmpty { c.respond(WifiHTTPResponse.page(status: 404, text: "This page is missing from this build of Greenroom.")); return }
        c.respond(WifiHTTPResponse.make(status: 200, contentType: WifiHTTPResponse.contentType(forFile: f.name), body: f.data))
    }

    fileprivate func socketMessage(_ m: WebSocketParser.Message, from c: Connection) {
        guard phone === c else { return }
        switch m {
        case .text(let t):
            switch WifiCamWire.parsePhoneMessage(t) {
            case .hello(let h): onHello?(h)
            case .config(let cfg): onConfig?(cfg)
            case .ping, .unknown: break
            }
        case .binary(let d):
            if let h = WifiCamWire.parseFrameHeader(d) { onFrame?(h, Data(d.dropFirst(WifiCamWire.FrameHeader.payloadOffset))) }
        default: break
        }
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

/// Where the lines go: the coordinator points this at its session log.
enum WifiCamLog {
    static var sink: ((String) -> Void)?
    static func line(_ s: String) { sink?(s) }
}

// MARK: - One connection

private final class Connection {
    let nw: NWConnection
    let secure: Bool
    unowned let server: WifiCamServer
    private var head = Data()
    private var parser = WebSocketParser()
    private var isSocket = false
    private var done = false
    private var lastHeard = Date()
    private var watchdog: DispatchSourceTimer?

    init(_ nw: NWConnection, secure: Bool, server: WifiCamServer) { self.nw = nw; self.secure = secure; self.server = server }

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

    func cancel() { nw.cancel(); finish() }

    private func finish() {
        guard !done else { return }
        done = true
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
            if error != nil || isComplete { cancel(); return }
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
            case .failure(let why): WifiCamServer.log("socket closed: \(why)"); close(code: 1002, reason: "protocol"); return
            case .message(let m):
                switch m {
                case .ping(let p): send(WebSocketEncoder.frame(.pong, p))
                case .close: send(WebSocketEncoder.close(code: 1000)); cancelSoon(); return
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
        // The phone pings every 5 s; ten quiet seconds means it is gone.
        let t = DispatchSource.makeTimerSource(queue: server.queue)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in
            guard let self, !self.done else { return }
            if Date().timeIntervalSince(self.lastHeard) > 10 { WifiCamServer.log("phone silent for 10 s"); self.cancel() }
        }
        t.resume()
        watchdog = t
        if !head.isEmpty { head = Data() }
    }

    func sendText(_ s: String) { send(WebSocketEncoder.text(s)) }

    func close(code: UInt16, reason: String) {
        send(WebSocketEncoder.close(code: code, reason: reason))
        cancelSoon()
    }

    private func cancelSoon() { server.queue.asyncAfter(deadline: .now() + 0.3) { [self] in cancel() } }

    private func send(_ data: Data) {
        guard !done else { return }
        nw.send(content: data, completion: .contentProcessed { _ in })
    }
}

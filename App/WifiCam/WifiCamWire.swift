//
//  WifiCamWire.swift
//  Greenroom
//
//  Phone over wifi (docs/specs/studio-recording.md, R39): the pure parts of the contract in
//  .context/wificam/PROTOCOL.md. The one-time token, the address the phone is told to visit, which of this Mac's
//  addresses to use, the binary frame header, and the text messages. Foundation only; the tests compile this
//  file as it is.
//

import Foundation
import Security

enum WifiCamWire {

    // MARK: Ports

    static let preferredHTTPPort = AppIdentity.httpPort
    static let preferredHTTPSPort = AppIdentity.httpsPort

    // MARK: Token

    /// 32 random bytes as base64url without padding (43 characters).
    static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Constant-time comparison, so a wrong guess does not reveal how much of it was right.
    static func tokensMatch(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = x.count ^ y.count
        for i in 0..<max(x.count, y.count) {
            let p: UInt8 = i < x.count ? x[i] : 0
            let q: UInt8 = i < y.count ? y[i] : 0
            diff |= Int(p ^ q)
        }
        return diff == 0
    }

    // MARK: Address

    /// The address in the QR code: http://<ip>:<httpPort>/?k=<token>&s=<httpsPort>
    static func visitURL(ip: String, httpPort: UInt16, httpsPort: UInt16, token: String) -> String {
        "http://\(ip):\(httpPort)/?k=\(token)&s=\(httpsPort)"
    }

    /// Which of this Mac's IPv4 addresses the phone should use. Wi-Fi first (`preferred`, en0 on most Macs), then
    /// any other en* interface, then anything else that is a real network; never loopback, link-local, or a
    /// tunnel / peer-to-peer / virtual interface.
    static func chooseLANAddress(_ pairs: [(name: String, address: String)], preferred: [String] = ["en0"]) -> String? {
        let usable = usableLANPairs(pairs)
        for name in preferred { if let hit = usable.first(where: { $0.name == name }) { return hit.address } }
        if let hit = usable.first(where: { $0.name.hasPrefix("en") }) { return hit.address }
        return usable.first?.address
    }

    /// Every address `chooseLANAddress` could pick (the same skip list): the set whose change means the network changed.
    static func lanAddresses(_ pairs: [(name: String, address: String)]) -> Set<String> {
        Set(usableLANPairs(pairs).map(\.address))
    }

    private static func usableLANPairs(_ pairs: [(name: String, address: String)]) -> [(name: String, address: String)] {
        let skipPrefixes = ["lo", "utun", "awdl", "llw", "ap", "gif", "stf", "anpi", "ipsec", "bridge", "vmnet", "vboxnet", "docker", "veth"]
        return pairs.filter { pair in
            isUsableIPv4(pair.address) && !skipPrefixes.contains { pair.name.hasPrefix($0) }
        }
    }

    // MARK: Certificate addresses

    /// How many addresses the phone-camera certificate names at once (the newest).
    static let keptCertificateAddresses = 4

    /// A new certificate is needed: `now` is a usable address the kept certificate does not name. A Mac with no kept list (a
    /// certificate from an older build) keeps its certificate until `load` notes it.
    static func needsNewCertificate(kept: [String], now: String?) -> Bool {
        guard let now, isUsableIPv4(now), !kept.isEmpty else { return false }
        return !kept.contains(now)
    }

    /// The addresses a certificate made now names: the kept ones and `now`, oldest first, the newest `keptCertificateAddresses`.
    static func certificateAddresses(kept: [String], now: String?) -> [String] {
        var list = kept
        if let now, isUsableIPv4(now), !list.contains(now) { list.append(now) }
        return Array(list.suffix(keptCertificateAddresses))
    }

    static func isUsableIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let nums = parts.compactMap { UInt8($0) }
        guard nums.count == 4 else { return false }
        if nums[0] == 127 || nums[0] == 0 { return false }
        if nums[0] == 169 && nums[1] == 254 { return false }
        return true
    }

    // MARK: Frames

    /// 1 to 3 are pictures. 4 and 5 are the phone's own microphone (R122): the same 9-byte header, the phone's capture
    /// time of the block's first sample, then one Opus packet (20 ms, 48 kHz mono) or 16-bit little-endian mono PCM.
    enum FrameKind: UInt8 {
        case h264Key = 1, h264Delta = 2, jpeg = 3, opus = 4, pcm16 = 5
        var isAudio: Bool { self == .opus || self == .pcm16 }
    }

    struct FrameHeader: Equatable {
        let kind: FrameKind
        /// The phone's capture time, microseconds.
        let timestampMicros: UInt64
        /// Where the picture bytes start.
        static let payloadOffset = 9
    }

    /// Byte 0 the kind, bytes 1 to 8 the capture time (unsigned 64-bit big-endian), then the payload.
    static func parseFrameHeader(_ data: Data) -> FrameHeader? {
        guard data.count > FrameHeader.payloadOffset, let kind = FrameKind(rawValue: data[data.startIndex]) else { return nil }
        var t: UInt64 = 0
        for i in 1...8 { t = (t << 8) | UInt64(data[data.startIndex + i]) }
        return FrameHeader(kind: kind, timestampMicros: t)
    }

    static func frameHeaderBytes(kind: FrameKind, timestampMicros: UInt64) -> Data {
        var d = Data([kind.rawValue])
        for shift in stride(from: 56, through: 0, by: -8) { d.append(UInt8((timestampMicros >> UInt64(shift)) & 0xFF)) }
        return d
    }

    // MARK: avcC

    /// The pieces of an AVCDecoderConfigurationRecord (what WebCodecs gives as `description`).
    struct AVCConfig: Equatable {
        var sps: [Data]
        var pps: [Data]
        /// Bytes in each NAL unit's length prefix in the frames (almost always 4).
        var nalLengthSize: Int
    }

    static func parseAVCC(_ data: Data) -> AVCConfig? {
        let b = [UInt8](data)
        guard b.count >= 7, b[0] == 1 else { return nil }
        let lengthSize = Int(b[4] & 0x03) + 1
        var pos = 5
        func readSets(count: Int) -> [Data]? {
            var out: [Data] = []
            for _ in 0..<count {
                guard pos + 2 <= b.count else { return nil }
                let n = Int(b[pos]) << 8 | Int(b[pos + 1]); pos += 2
                guard n > 0, pos + n <= b.count else { return nil }
                out.append(Data(b[pos..<(pos + n)])); pos += n
            }
            return out
        }
        let spsCount = Int(b[pos] & 0x1F); pos += 1
        guard let sps = readSets(count: spsCount), !sps.isEmpty else { return nil }
        guard pos < b.count else { return nil }
        let ppsCount = Int(b[pos]); pos += 1
        guard let pps = readSets(count: ppsCount), !pps.isEmpty else { return nil }
        return AVCConfig(sps: sps, pps: pps, nalLengthSize: lengthSize)
    }

    // MARK: Messages from the phone

    struct Hello: Equatable {
        var device: String
        var codec: String
        var width: Int
        var height: Int
        var fps: Int
        /// R47.1: the page's own id (kept in its localStorage); nil from a page that has none.
        var id: String? = nil
        /// R47.4: the one-time code from the QR; nil when the page was opened without one (a known device needs none).
        var token: String? = nil
        var kind: WifiDeviceKind = .phone
        /// R51.1: the fingerprint of the page's own files; nil from a page that predates it.
        var pageVersion: String? = nil
    }

    struct Config: Equatable {
        var codec: String
        var width: Int
        var height: Int
        /// The avcC record.
        var description: Data
    }

    enum PhoneMessage: Equatable {
        case hello(Hello)
        case config(Config)
        case ping
        /// R47.7: the page went to the background (true) or came back (false).
        case away(Bool)
        /// R50.1: a line the page wants in the Mac's log (a rotation, an encoder error, why its last socket closed).
        case note(String)
        /// R50.1: the page says why it is about to close the socket.
        case bye(String)
        /// Rooms: the goodbye of a phone that is leaving for good (the Stop button, or the page left).
        case leave(String)
        /// R122: the page will send its microphone in this format (sent before the first audio block, and again after a reconnect).
        case audio(AudioConfig)
        /// R122: the page has no microphone to send ("denied", "unsupported", "none"); video is unaffected.
        case audioOff(String)
        case unknown
    }

    /// R122: what the phone's audio blocks are. `codec` is "opus" (one packet per binary message) or "pcm16".
    struct AudioConfig: Equatable {
        var codec: String
        var rate: Int
        var channels: Int
        var kind: FrameKind? { codec == "opus" ? .opus : codec == "pcm16" ? .pcm16 : nil }
    }

    static func parsePhoneMessage(_ text: String) -> PhoneMessage {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return .unknown }
        func int(_ k: String) -> Int { (obj[k] as? Int) ?? Int((obj[k] as? Double) ?? 0) }
        switch type {
        case "hello":
            let device = ((obj["device"] as? String) ?? "Phone").trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (obj["id"] as? String).map { String($0.prefix(64)) }.flatMap { $0.isEmpty ? nil : $0 }
            return .hello(Hello(device: String(device.prefix(40)).isEmpty ? "Phone" : String(device.prefix(40)),
                                codec: (obj["codec"] as? String) ?? "", width: int("width"), height: int("height"), fps: int("fps"),
                                id: id, token: obj["token"] as? String, kind: WifiDeviceKind(rawValue: (obj["kind"] as? String) ?? "") ?? .phone,
                                pageVersion: (obj["ver"] as? String).map { String($0.prefix(40)) }))
        case "config":
            guard let b64 = obj["description"] as? String, let desc = Data(base64Encoded: b64), !desc.isEmpty else { return .unknown }
            return .config(Config(codec: (obj["codec"] as? String) ?? "", width: int("width"), height: int("height"), description: desc))
        case "ping": return .ping
        case "away": return .away((obj["on"] as? Bool) ?? true)
        case "note": return .note(String(((obj["text"] as? String) ?? "").prefix(300)))
        case "bye":
            let why = String(((obj["reason"] as? String) ?? "").prefix(120))
            return (obj["leave"] as? Bool) == true ? .leave(why) : .bye(why)
        case "audio":
            let cfg = AudioConfig(codec: (obj["codec"] as? String) ?? "", rate: int("rate"), channels: max(1, int("channels")))
            return cfg.kind != nil && cfg.rate >= 8000 && cfg.rate <= 96000 ? .audio(cfg) : .unknown
        case "audioOff": return .audioOff(String(((obj["reason"] as? String) ?? "").prefix(40)))
        default: return .unknown
        }
    }

    // MARK: Messages to the phone

    /// R51.1: `version` is the fingerprint of the page files this build serves; a page that differs reloads itself.
    static func welcomeMessage(macName: String, version: String? = nil) -> String {
        var o: [String: Any] = ["type": "welcome", "mac": macName]
        if let version { o["version"] = version }
        return json(o)
    }
    /// R47.4: this device is not remembered here and the code did not match (or was not given): scan the QR again.
    static func notPairedMessage(macName: String) -> String { json(["type": "refused", "mac": macName]) }
    /// R47.4: removed from the Mac. The page stops its camera and says so.
    static func removedMessage(macName: String) -> String { json(["type": "removed", "mac": macName]) }
    /// R47.6: "Disconnect" on the Mac: the device stays paired and can connect again when its person taps Start.
    static func pausedMessage(macName: String) -> String { json(["type": "paused", "mac": macName]) }
    /// Rooms: the room closed (or the app is quitting). The page stops its camera and says so.
    static func closedMessage(macName: String) -> String { json(["type": "closed", "mac": macName]) }
    /// R47.5: another device is the camera right now.
    static func busyMessage(macName: String, other: String) -> String { json(["type": "busy", "mac": macName, "other": other]) }
    /// R51.2: the feed went quiet on a live socket: rebuild the encoder and start from a key frame (no page reload).
    static let restartMessage = #"{"type":"restart"}"#
    static let keyframeMessage = #"{"type":"keyframe"}"#
    /// R50.3: the answer to the page's ping, so the page can tell a dead socket from a quiet Mac.
    static let pongMessage = #"{"type":"pong"}"#
    static func inUseMessage(_ on: Bool) -> String { #"{"type":"inUse","on":\#(on ? "true" : "false")}"# }

    static func keepsMessage(_ on: Bool) -> String { #"{"type":"keeps","on":\#(on ? "true" : "false")}"# }

    private static func json(_ obj: [String: Any]) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }

    /// R39.1: the phone's card name in the camera list: the phone's model ("iPhone (Wi-Fi)", "Pixel 8 (Wi-Fi)"), "Phone (Wi-Fi)" when unknown.
    /// Never the Mac user's name: only the phone's owner could say theirs, and a page cannot.
    static func cardName(device: String) -> String {
        let d = device.trimmingCharacters(in: .whitespacesAndNewlines)
        return (d.isEmpty ? "Phone" : d) + " (Wi-Fi)"
    }

    /// The status line under the QR code.
    static func statusLine(phone: Hello?, sending: Bool, everConnected: Bool) -> String {
        guard let phone else { return everConnected ? "Phone stopped sending" : "Waiting for a phone\u{2026}" }
        guard sending else { return everConnected ? "Phone stopped sending" : "Waiting for a phone\u{2026}" }
        var parts = [phone.device]
        if phone.width > 0, phone.height > 0 { parts.append("\(phone.width)\u{00D7}\(phone.height)") }
        if phone.fps > 0 { parts.append("\(phone.fps) fps") }
        return "Connected: " + parts.joined(separator: " \u{00B7} ")
    }

    // MARK: Firewall (R121)

    enum FirewallVerdict: Equatable { case allowed, blocked, blockAll, unknown }

    static let firewallBlockedLine = "The Mac\u{2019}s firewall is blocking the phone. Open System Settings \u{2192} Network \u{2192} Firewall \u{2192} Options, set Greenroom to Allow incoming connections."
    static let firewallBlockAllLine = "The Mac\u{2019}s firewall blocks all incoming connections. Turn off \u{201C}Block all incoming connections\u{201D} in Firewall Options."

    /// Reads the output of `socketfilterfw --getglobalstate`, `--getblockall` and `--getappblocked <app>`.
    /// Nil output means the tool could not be run. Global state "disabled" means nothing is blocked.
    static func firewallVerdict(globalState: String?, blockAll: String?, appBlocked: String?) -> FirewallVerdict {
        guard let globalState else { return .unknown }
        let g = globalState.lowercased()
        if g.contains("disabled") { return .allowed }
        guard g.contains("enabled") else { return .unknown }
        if let b = blockAll?.lowercased(), b.contains("block all state set to enabled") || b.contains("block all is on") { return .blockAll }
        guard let a = appBlocked?.lowercased() else { return .unknown }
        if a.contains("is blocked") { return .blocked }
        if a.contains("is permitted") { return .allowed }
        return .unknown
    }

    /// The status line when the firewall is in the way, nil when it is not (or not known).
    static func firewallLine(_ v: FirewallVerdict) -> String? {
        switch v {
        case .blocked: return firewallBlockedLine
        case .blockAll: return firewallBlockAllLine
        case .allowed, .unknown: return nil
        }
    }
}

/// R39.1, R39.3: when the phone server listens, and what the camera cards may do with a phone. Pure.
enum WifiCamRules {
    /// The server listens while the phone is the saved second camera or the saved main camera (`mainChoices` is the
    /// camera list, whose first entry is the main camera; a dropped phone can come back, R42.2), while the pairing
    /// sheet is open, while a phone is connected, while the meeting mode is Stage (the presenter page lives on this server, stage-mode S8: it
    /// must not stop mid-talk), and (R47.3) while any device is paired, so a phone can come back by itself.
    static func shouldListen(saved: String, mainChoices: [String] = [], pairing: Bool, phoneConnected: Bool, paired: Int = 0, stageMode: Bool = false) -> Bool {
        stageMode || Camera2Rules.isWifiPhone(saved) || Camera2Rules.isWifiPhone(mainChoices.first) || pairing || phoneConnected
            || WifiDeviceRules.shouldListen(paired: paired, pairing: false, savedPhoneChoice: false)   // R47.3: any paired device
    }

    /// R42.2: a phone is a normal camera: it can be the main camera too (its pictures feed the Stage). Kept as a rule so
    /// the camera list asks one place.
    static func canBeMainCamera(_ id: String) -> Bool { true }

    /// R39.1: the one line when the phone was the second camera and went away mid-meeting or mid-take.
    static func lostLine(name: String) -> String { "\(name) disconnected. The second camera is off until it connects again." }
}

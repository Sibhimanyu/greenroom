import XCTest

// Spec: studio-recording R39, Phone over wifi (the pure contract: token, address, frame header, messages).
final class WifiCamWireTests: XCTestCase {

    // Spec: studio-recording R39.2
    func testTokenIs43UrlSafeCharsAndDiffersEachTime() {
        let a = WifiCamWire.makeToken(), b = WifiCamWire.makeToken()
        XCTAssertEqual(a.count, 43)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    // Spec: studio-recording R39.2
    func testTokenCompare() {
        XCTAssertTrue(WifiCamWire.tokensMatch("abc", "abc"))
        XCTAssertFalse(WifiCamWire.tokensMatch("abd", "abc"))
        XCTAssertFalse(WifiCamWire.tokensMatch("abcd", "abc"))
        XCTAssertFalse(WifiCamWire.tokensMatch("ab", "abc"))
        XCTAssertFalse(WifiCamWire.tokensMatch(nil, "abc"))
        XCTAssertFalse(WifiCamWire.tokensMatch("", "abc"))
    }

    // Spec: studio-recording R39.2
    func testVisitURL() {
        XCTAssertEqual(WifiCamWire.visitURL(ip: "192.168.1.20", httpPort: 8742, httpsPort: 8743, token: "T"),
                       "http://192.168.1.20:8742/?k=T&s=8743")
    }

    // Spec: studio-recording R39.2
    func testLANAddressPrefersWifiThenOtherEthernetAndSkipsTunnels() {
        let pairs = [("lo0", "127.0.0.1"), ("utun3", "10.8.0.2"), ("awdl0", "169.254.1.1"), ("en5", "192.168.5.9"),
                     ("en0", "192.168.1.20"), ("bridge100", "192.168.64.1")]
        XCTAssertEqual(WifiCamWire.chooseLANAddress(pairs), "192.168.1.20")
        XCTAssertEqual(WifiCamWire.chooseLANAddress(pairs.filter { $0.0 != "en0" }), "192.168.5.9")
        XCTAssertEqual(WifiCamWire.chooseLANAddress([("pdp_ip0", "10.1.1.1"), ("utun1", "10.2.2.2")]), "10.1.1.1")
        XCTAssertNil(WifiCamWire.chooseLANAddress([("lo0", "127.0.0.1"), ("en0", "169.254.3.3"), ("utun2", "10.0.0.1")]))
        XCTAssertNil(WifiCamWire.chooseLANAddress([]))
        XCTAssertEqual(WifiCamWire.lanAddresses([("en0", "192.168.1.20"), ("utun3", "10.8.0.2"), ("lo0", "127.0.0.1"), ("en7", "10.0.0.4")]), ["192.168.1.20", "10.0.0.4"])
    }

    // Spec: studio-recording R39.2
    func testIPv4Check() {
        XCTAssertTrue(WifiCamWire.isUsableIPv4("10.0.0.5"))
        XCTAssertFalse(WifiCamWire.isUsableIPv4("fe80::1"))
        XCTAssertFalse(WifiCamWire.isUsableIPv4("300.1.1.1"))
        XCTAssertFalse(WifiCamWire.isUsableIPv4("1.2.3"))
    }

    // Spec: studio-recording R39.5
    func testFrameHeaderRoundTrip() {
        let t: UInt64 = 0x0102_0304_0506_0708
        var d = WifiCamWire.frameHeaderBytes(kind: .h264Key, timestampMicros: t)
        XCTAssertEqual(d.count, 9)
        XCTAssertEqual(Array(d), [1, 1, 2, 3, 4, 5, 6, 7, 8])
        d.append(contentsOf: [0xAA, 0xBB])
        let h = WifiCamWire.parseFrameHeader(d)
        XCTAssertEqual(h, WifiCamWire.FrameHeader(kind: .h264Key, timestampMicros: t))
        XCTAssertEqual(d.dropFirst(WifiCamWire.FrameHeader.payloadOffset), Data([0xAA, 0xBB]))
    }

    // Spec: studio-recording R39.5
    func testFrameHeaderRejectsShortOrUnknown() {
        XCTAssertNil(WifiCamWire.parseFrameHeader(Data([1, 0, 0, 0, 0, 0, 0, 0, 0])), "no payload")
        XCTAssertNil(WifiCamWire.parseFrameHeader(Data([9, 0, 0, 0, 0, 0, 0, 0, 0, 1])), "unknown kind")
        XCTAssertNil(WifiCamWire.parseFrameHeader(Data()))
        let sliced = Data([0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 1, 7]).dropFirst(2)
        XCTAssertEqual(WifiCamWire.parseFrameHeader(sliced)?.kind, .jpeg, "works on a slice")
    }

    // Spec: studio-recording R39.5
    func testPhoneMessages() {
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"hello","device":"iPhone","codec":"h264","width":1920,"height":1080,"fps":30}"#),
                       .hello(.init(device: "iPhone", codec: "h264", width: 1920, height: 1080, fps: 30)))
        let b64 = Data([1, 2, 3]).base64EncodedString()
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"config","codec":"avc1.640028","width":1280,"height":720,"description":"\#(b64)"}"#),
                       .config(.init(codec: "avc1.640028", width: 1280, height: 720, description: Data([1, 2, 3]))))
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"ping"}"#), .ping)
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"config","description":"%%"}"#), .unknown)
        XCTAssertEqual(WifiCamWire.parsePhoneMessage("nope"), .unknown)
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"zzz"}"#), .unknown)
    }

    // Spec: studio-recording R39.5
    func testMessagesToThePhone() {
        XCTAssertEqual(WifiCamWire.welcomeMessage(macName: "Ana\u{2019}s Mac"), "{\"mac\":\"Ana\u{2019}s Mac\",\"type\":\"welcome\"}")
        XCTAssertEqual(WifiCamWire.keyframeMessage, #"{"type":"keyframe"}"#)
        XCTAssertEqual(WifiCamWire.inUseMessage(true), #"{"type":"inUse","on":true}"#)
        XCTAssertEqual(WifiCamWire.inUseMessage(false), #"{"type":"inUse","on":false}"#)
    }

    // Spec: studio-recording R39.3
    func testStatusLine() {
        let hello = WifiCamWire.Hello(device: "iPhone", codec: "h264", width: 1920, height: 1080, fps: 30)
        XCTAssertEqual(WifiCamWire.statusLine(phone: nil, sending: false, everConnected: false), "Waiting for a phone\u{2026}")
        XCTAssertEqual(WifiCamWire.statusLine(phone: hello, sending: true, everConnected: true),
                       "Connected: iPhone \u{00B7} 1920\u{00D7}1080 \u{00B7} 30 fps")
        XCTAssertEqual(WifiCamWire.statusLine(phone: hello, sending: false, everConnected: true), "Phone stopped sending")
        XCTAssertEqual(WifiCamWire.statusLine(phone: nil, sending: false, everConnected: true), "Phone stopped sending")
    }

    // Spec: studio-recording R39.6
    func testAVCCParsing() {
        let sps: [UInt8] = [0x67, 0x64, 0x00, 0x28], pps: [UInt8] = [0x68, 0xEE, 0x3C, 0x80]
        var rec: [UInt8] = [1, 0x64, 0, 0x28, 0xFF, 0xE1, 0, UInt8(sps.count)]
        rec += sps
        rec += [1, 0, UInt8(pps.count)]
        rec += pps
        let c = WifiCamWire.parseAVCC(Data(rec))
        XCTAssertEqual(c, .init(sps: [Data(sps)], pps: [Data(pps)], nalLengthSize: 4))
        XCTAssertNil(WifiCamWire.parseAVCC(Data(rec.dropLast(2))), "truncated")
        XCTAssertNil(WifiCamWire.parseAVCC(Data([2, 0, 0, 0, 0xFF, 0xE0, 0])), "wrong version")
        XCTAssertNil(WifiCamWire.parseAVCC(Data([1, 0x64, 0, 0x28, 0xFF, 0xE0, 1, 0, 1, 0x68])), "no SPS")
        XCTAssertNil(WifiCamWire.parseAVCC(Data()))
    }

    // Spec: studio-recording R39.1
    func testCardNameCarriesTheOwnerWhenKnown() {
        XCTAssertEqual(WifiCamWire.cardName(device: "iPhone", owner: "Sibhi"), "Sibhi\u{2019}s iPhone (Wi-Fi)")
        XCTAssertEqual(WifiCamWire.cardName(device: "iPhone", owner: " "), "iPhone (Wi-Fi)")
        XCTAssertEqual(WifiCamWire.cardName(device: "", owner: ""), "Phone (Wi-Fi)")
    }

    // Spec: studio-recording R39.1
    func testServerListensForTheSavedChoiceThePairingSheetAndAConnectedPhone() {
        let w = Camera2Rules.wifiPhoneUID
        XCTAssertTrue(WifiCamRules.shouldListen(saved: w, pairing: false, phoneConnected: false), "a dropped phone can come back")
        XCTAssertTrue(WifiCamRules.shouldListen(saved: "", pairing: true, phoneConnected: false))
        XCTAssertTrue(WifiCamRules.shouldListen(saved: "", pairing: false, phoneConnected: false, paired: 0, stageMode: true), "Stage mode: the presenter page needs the server with no phone at all (stage-mode S8)")
        XCTAssertFalse(WifiCamRules.shouldListen(saved: "", pairing: false, phoneConnected: false, paired: 0, stageMode: false))
        XCTAssertTrue(WifiCamRules.shouldListen(saved: "", pairing: false, phoneConnected: true))
        XCTAssertFalse(WifiCamRules.shouldListen(saved: "usb", pairing: false, phoneConnected: false))
    }

    // Spec: studio-recording R42.2
    func testAPhoneCanBeTheMainCamera() {
        XCTAssertTrue(WifiCamRules.canBeMainCamera(Camera2Rules.wifiPhoneUID), "R42.2")
        XCTAssertTrue(WifiCamRules.canBeMainCamera("usb"))
        XCTAssertTrue(WifiCamRules.lostLine(name: "Sibhi\u{2019}s iPhone (Wi-Fi)").contains("disconnected"))
    }

    // Spec: studio-recording R121
    func testFirewallVerdicts() {
        let on = "Firewall is enabled. (State = 1)\n"
        let off = "Firewall is disabled. (State = 0)\n"
        let noBlockAll = "Firewall has block all state set to disabled.\n"
        let blockAll = "Firewall has block all state set to enabled.\n"
        let blocked = "Incoming connection to /x/Greenroom.app is blocked.\n"
        let permitted = "Incoming connection to /x/Greenroom.app is permitted.\n"
        typealias W = WifiCamWire
        XCTAssertEqual(W.firewallVerdict(globalState: on, blockAll: noBlockAll, appBlocked: blocked), .blocked)
        XCTAssertEqual(W.firewallVerdict(globalState: on, blockAll: noBlockAll, appBlocked: permitted), .allowed)
        XCTAssertEqual(W.firewallVerdict(globalState: on, blockAll: blockAll, appBlocked: permitted), .blockAll)
        XCTAssertEqual(W.firewallVerdict(globalState: off, blockAll: noBlockAll, appBlocked: blocked), .allowed)
        XCTAssertEqual(W.firewallVerdict(globalState: nil, blockAll: nil, appBlocked: nil), .unknown)
        XCTAssertEqual(W.firewallVerdict(globalState: on, blockAll: noBlockAll, appBlocked: nil), .unknown)
        XCTAssertEqual(W.firewallVerdict(globalState: on, blockAll: noBlockAll, appBlocked: "garbage"), .unknown)
        XCTAssertNil(W.firewallLine(.allowed)); XCTAssertNil(W.firewallLine(.unknown))
        XCTAssertTrue(W.firewallLine(.blocked)!.contains("Allow incoming connections"))
        XCTAssertTrue(W.firewallLine(.blockAll)!.contains("Block all incoming connections"))
    }

    // MARK: the certificate's address list

    func testACertificateIsMadeOnlyForAnAddressItNeverNamed() {
        let kept = ["192.168.1.20", "10.0.0.4"]
        XCTAssertFalse(WifiCamWire.needsNewCertificate(kept: kept, now: "192.168.1.20"))
        XCTAssertFalse(WifiCamWire.needsNewCertificate(kept: kept, now: "10.0.0.4"), "back to an earlier address: no new warning")
        XCTAssertTrue(WifiCamWire.needsNewCertificate(kept: kept, now: "172.16.0.9"))
        XCTAssertFalse(WifiCamWire.needsNewCertificate(kept: kept, now: nil))
        XCTAssertFalse(WifiCamWire.needsNewCertificate(kept: kept, now: "169.254.1.1"))
        XCTAssertFalse(WifiCamWire.needsNewCertificate(kept: [], now: "10.0.0.4"), "an older build's certificate is noted, not remade")
    }

    func testTheCertificateNamesTheNewestFourAddresses() {
        XCTAssertEqual(WifiCamWire.certificateAddresses(kept: [], now: "10.0.0.4"), ["10.0.0.4"])
        XCTAssertEqual(WifiCamWire.certificateAddresses(kept: ["10.0.0.4"], now: "10.0.0.4"), ["10.0.0.4"])
        let kept = ["10.0.0.1", "10.0.0.2", "10.0.0.3", "10.0.0.4"]
        XCTAssertEqual(WifiCamWire.certificateAddresses(kept: kept, now: "10.0.0.5"), ["10.0.0.2", "10.0.0.3", "10.0.0.4", "10.0.0.5"])
        XCTAssertEqual(WifiCamWire.certificateAddresses(kept: kept, now: nil), kept)
    }
}

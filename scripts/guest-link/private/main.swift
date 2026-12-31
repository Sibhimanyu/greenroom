// A private line reaches one guest and nobody else: the real DirectLine against the local desk, with three guests.
// Their connections are stand-ins that keep what the Mac sends; no browser, no WebRTC, no camera or microphone.
import CoreVideo
import Foundation

/// In place of the WebRTC connection (DirectPeer.swift).
final class DirectPeer: NSObject, @unchecked Sendable {
    enum Event {
        case answer(String)
        case candidate([String: Any])
        case channelOpen
        case message(GuestLinkRules.PageMessage)
        case connection(up: Bool)
        case picture(CVPixelBuffer, screen: Bool)
    }
    final class Device {
        var toGuest: () -> [Int16] = { [] }
        var fromGuest: ([Int16]) -> Void = { _ in }
    }
    nonisolated(unsafe) static var made: [DirectPeer] = []
    let device = Device()
    var onEvent: (Event) -> Void = { _ in }
    private(set) var sent: [[String: Any]] = []
    override init() { super.init(); Self.made.append(self) }
    func send(_ message: [String: Any]) { sent.append(message) }
    func admit() {}
    func take(offer: String) {}
    func add(candidate: [String: Any]) {}
    func show(_ frame: CVPixelBuffer, at nanoseconds: Int64) {}
    func close() {}
    /// What this guest's page would send, read as the real connection reads it.
    func says(_ words: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: words),
              let message = GuestLinkRules.pageMessage(data) else { return }
        onEvent(.message(message))
    }
    func got(_ text: String) -> Bool {
        sent.contains { (try? JSONSerialization.data(withJSONObject: $0)).map { String(decoding: $0, as: UTF8.self).contains(text) } ?? false }
    }
}

signal(SIGPIPE, SIG_IGN); setvbuf(stdout, nil, _IONBF, 0)
let origin = CommandLine.arguments[1]
var failures = 0
func check(_ ok: Bool, _ what: String) { print("\(ok ? "ok  " : "FAIL") \(what)"); if !ok { failures += 1 } }

func page(_ path: String, _ room: String, _ ticket: String?, _ body: [String: Any]) async -> [String: Any] {
    var request = URLRequest(url: URL(string: "\(origin)/api/guests/desk/\(path)")!)
    request.httpMethod = "POST"
    request.setValue(room, forHTTPHeaderField: "x-room")
    if let ticket { request.setValue(ticket, forHTTPHeaderField: "x-guest-ticket") }
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)
    let data = (try? await URLSession.shared.data(for: request).0) ?? Data()
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

@MainActor func run() async {
    guard let address = await DirectLine.makeAddress(origin: origin) else { check(false, "made no address"); exit(1) }
    let line = DirectLine(origin: origin, address: address)
    var heard: [GuestChatMessage] = []
    line.said = { heard.append($0) }
    line.open(title: "Hall", meetingURL: nil)
    func wait(_ until: () -> Bool) async {
        for _ in 0..<300 where !until() { try? await Task.sleep(nanoseconds: 33_000_000) }
    }
    await wait { line.isOpen }
    func join(_ name: String) async -> (key: String, peer: DirectPeer) {
        let ticket = await page("probe", address.id, nil, [:])["ticket"] as? String ?? ""
        _ = await page("knock", address.id, ticket, ["name": name])
        await wait { line.waiting.contains { $0.name == name } }
        let peer = DirectPeer.made.last!
        line.admit(ticket)
        return (ticket, peer)
    }
    // Two guests on today's page, one with the same name as the first, and one on an older page.
    line.hostNames = ["Priya"]
    let a = await join("Asha"), b = await join("Ben"), old = await join("Cara")
    check(line.people.count == 3, "three guests are in")
    a.peer.says(["type": "hello", "private": true])
    b.peer.says(["type": "hello", "private": true])
    try? await Task.sleep(nanoseconds: 300_000_000)

    check(line.sendPrivately("for-asha-only", to: a.key), "the host writes to one guest")
    check(a.peer.got("for-asha-only"), "who gets it")
    check(a.peer.sent.last?["type"] as? String == "private", "as a kind of its own")
    check(!b.peer.got("for-asha-only") && !old.peer.got("for-asha-only"), "and nobody else does")

    check(!line.sendPrivately("for-cara-only", to: old.key), "an older page is sent nothing private, and the host is told")
    check(!DirectPeer.made.contains { $0.got("for-cara-only") }, "it goes to nobody at all")
    check(!line.sendPrivately("for-nobody", to: "0000"), "nor to someone who isn't in")

    a.peer.says(["type": "private", "text": "asha-answers", "reply": ["name": "Host", "text": "for-asha-only"]])
    await wait { !heard.isEmpty }
    check(heard.map(\.text) == ["asha-answers"] && heard.first?.isPrivate == true, "the answer reaches the host, marked private")
    check(heard.first?.answers?.text == "for-asha-only", "with what it answers")
    check(line.chat.last?.isPrivate == true, "and is kept as private")
    check(!b.peer.got("asha-answers") && !old.peer.got("asha-answers") && !b.peer.got("for-asha-only"), "no other guest sees it, or what it quotes")

    a.peer.says(["type": "chat", "text": "for-everyone"])
    line.send("host-to-all")
    await wait { heard.count == 2 }
    check(b.peer.got("for-everyone") && old.peer.got("for-everyone") && b.peer.got("host-to-all"), "public lines still reach everyone")

    // Started by the guest, answering nothing.
    check(a.peer.sent.contains { $0["type"] as? String == "room" && $0["host"] as? String == "Priya" }, "the page is told whom a private line goes to")
    b.peer.says(["type": "private", "text": "ben-starts"])
    await wait { heard.count == 3 }
    check(heard.last?.text == "ben-starts" && heard.last?.isPrivate == true && heard.last?.name == "Ben" && heard.last?.answers == nil,
          "a guest starts a private line and the host gets it, marked private")
    check(!a.peer.got("ben-starts") && !old.peer.got("ben-starts") && !b.peer.got("ben-starts"), "and it goes to no guest at all")

    let late = await join("Dev")
    check(!late.peer.got("for-asha-only") && !late.peer.got("asha-answers") && !late.peer.got("ben-starts"), "a later guest is told none of it")

    line.close()
    try? await Task.sleep(nanoseconds: 700_000_000)
    print(failures == 0 ? "PRIVATE CHECK OK" : "PRIVATE CHECK FAILED")
    exit(failures == 0 ? 0 : 1)
}
Task { @MainActor in await run() }
RunLoop.main.run(until: Date().addingTimeInterval(60))
print("PRIVATE CHECK FAILED: timed out")
exit(1)

// The Mac host, command line. Creates a questions session on the live service, runs the app's PresenterRTC against it and
// reports what happens as `EVT <name> <text>` lines on stdout. Commands on stdin: `overlay`, `clearoverlay`,
// `rotate` (another client rotates the presenter code under us: the Mac must ask for a new one), `quit`.
import Combine
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
func evt(_ name: String, _ text: String = "") { print("EVT \(name) \(text)") }

let origin = ProcessInfo.processInfo.environment["STAGE_ORIGIN"] ?? QuestionsRules.serviceOrigin
var hostKey = "", audience = ""
var bag = Set<AnyCancellable>()

func post(_ path: String, key: String? = nil, body: [String: Any]) async -> (Int, [String: Any]) {
    var r = URLRequest(url: URL(string: origin + path)!)
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let key { r.setValue(key, forHTTPHeaderField: "X-Host-Key") }
    r.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return (0, [:]) }
    return ((resp as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:])
}

WifiCamLog.sink = { evt("log", $0) }

Task { @MainActor in
    let (status, session) = await post("/api/questions/session", body: [:])
    guard (200...201).contains(status), let code = session["code"] as? String, let key = session["hostKey"] as? String else {
        evt("fatal", "questions session failed: \(status)"); exit(2)
    }
    audience = code; hostKey = key
    evt("session", code)
    QuestionsService.shared.set(code: code, hostKey: key)

    let rtc = PresenterRTC(origin: origin)
    // The panel's three values, as the app shows them.
    rtc.$presenterCode.removeDuplicates().sink { evt("code", $0 ?? "none") }.store(in: &bag)
    rtc.$link.removeDuplicates().sink { evt("link", "\($0)") }.store(in: &bag)
    rtc.$problem.removeDuplicates().sink { evt("problem", $0 ?? "none") }.store(in: &bag)
    PresentationFeed.shared.$status.removeDuplicates().sink { evt("feed", "\($0)") }.store(in: &bag)
    // S12: the page knocks; the harness plays the person at the Mac and answers (HARNESS_KNOCK=decline to refuse).
    let answer = ProcessInfo.processInfo.environment["HARNESS_KNOCK"] ?? "allow"
    rtc.$knocks.removeDuplicates().sink { list in
        for k in list { evt("knock", "\(k.id) \(k.label)"); if answer == "decline" { rtc.decline(k.id) } else { rtc.allow(k.id) } }
    }.store(in: &bag)
    rtc.start()

    // Video frames that reached the compositor's slot: the picture's sequence number moves with each one.
    var lastSeq: UInt64 = 0
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        let p = PresentationFeed.shared.latestPicture()
        if p.seq != lastSeq {
            let size = p.image.map { "\(Int($0.extent.width))x\(Int($0.extent.height))" } ?? "none"
            evt("picture", "seq=\(p.seq) moved=\(p.seq &- lastSeq) size=\(size)")
            lastSeq = p.seq
        }
    }

    FileHandle.standardInput.readabilityHandler = { h in
        let text = String(decoding: h.availableData, as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline) {
            Task { @MainActor in
                switch line.trimmingCharacters(in: .whitespaces) {
                case "overlay": PresentationFeed.shared.showOverlay(title: "Harness card", body: "Hello from the Mac"); evt("did", "overlay")
                case "clearoverlay": PresentationFeed.shared.hideOverlay(); evt("did", "clearoverlay")
                case "rotate":
                    let (s, b) = await post("/api/stage/session", key: hostKey, body: ["code": audience])
                    evt("did", "rotate status=\(s) newcode=\(b["presenterCode"] as? String ?? "?")")
                case "quit":
                    rtc.stop()
                    let (s, _) = await post("/api/questions/session/\(audience)/close", key: hostKey, body: [:])
                    evt("did", "quit closed-session status=\(s)"); exit(0)
                default: break
                }
            }
        }
    }
}
RunLoop.main.run()

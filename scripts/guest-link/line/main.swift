// The Mac's side of the page check: the real DirectLine against the local desk and the real page in headless Chrome.
import CoreVideo
import Foundation

final class StandHost: GuestHostAudio {
    private var at = 0.0
    private(set) var played = 0
    func start() throws {}
    func stop() {}
    func voice() -> [Int16] { defer { at += 480 }; return (0..<480).map { Int16(6000 * sin(2 * .pi * 700 * (at + Double($0)) / 48_000)) } }
    func play(_ block: [Int16]) { if block.contains(where: { abs(Int($0)) > 500 }) { played += 1 } }
}

signal(SIGPIPE, SIG_IGN); setvbuf(stdout, nil, _IONBF, 0)
DirectPeer.loopbackOnly = true
let origin = CommandLine.arguments[1]
let marks = CommandLine.arguments[2]
var failures = 0
func check(_ ok: Bool, _ what: String) { print("\(ok ? "ok  " : "FAIL") mac: \(what)"); if !ok { failures += 1 } }

@MainActor func run() async {
    guard let address = await DirectLine.makeAddress(origin: origin) else { check(false, "made no address"); exit(1) }
    let line = DirectLine(origin: origin, address: address)
    let host = StandHost()
    var recorded = 0, pictures = 0, lines: [String] = [], alone: [String] = [], left = 0
    line.sound.recordGuest = { _, samples, _ in if samples.contains(where: { abs($0) > 0.02 }) { recorded += 1 } }
    line.picture = { _, _, screen in if !screen { pictures += 1 } }
    line.arrived = { _ in try? line.sound.start(host) }
    line.said = { if $0.isPrivate { alone.append("\($0.name): \($0.text)") } else { lines.append("\($0.name): \($0.text)") } }
    line.hostNames = ["Priya"]
    line.left = { _ in left += 1 }
    line.open(title: "Hall", meetingURL: nil)
    FileHandle.standardOutput.write(Data("LINK \(line.page)\n".utf8))
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
    let call = "https://us05web.zoom.us/j/1?pwd=x"
    func mark(_ name: String) { FileManager.default.createFile(atPath: marks + "/" + name, contents: Data()) }
    func marked(_ name: String) -> Bool { FileManager.default.fileExists(atPath: marks + "/" + name) }
    func wait(_ seconds: Double, _ until: () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds * 30) {
            if !line.people.isEmpty { line.show(made!, at: Int64(DispatchTime.now().uptimeNanoseconds)) }
            if until() { return true }
            try? await Task.sleep(nanoseconds: 33_000_000)
        }
        return false
    }

    // Direct.
    _ = await wait(30) { !line.waiting.isEmpty }
    check(line.waiting.first?.name == "Asha" && line.people.isEmpty, "someone at the door, not in until let in")
    if let knock = line.waiting.first { line.admit(knock.key) }
    _ = await wait(30) { !lines.isEmpty }
    line.send("welcome")
    _ = await wait(20) { !alone.isEmpty }
    check(alone == ["Asha: just you"], "a private line started on the page arrives as private (\(alone))")
    _ = await wait(6) { recorded > 20 && host.played > 20 && pictures > 30 }
    check(recorded > 20, "the guest's voice reaches the recording on its own (\(recorded) blocks)")
    check(host.played > 20, "and this Mac's speakers (\(host.played))")
    check(pictures > 30, "their camera arrives (\(pictures) pictures)")
    check(lines == ["Asha: hello"], "their chat line arrives (\(lines))")

    // The call comes up: the direct guest is moved, and is awaited, not gone.
    line.use(meetingURL: call, alreadyThere: [])
    check(line.people.isEmpty && line.waiting.isEmpty, "nobody is left connected directly")
    check(line.move.people.map(\.name) == ["Asha"], "the moved guest is awaited by name")
    mark("moved")
    let before = recorded
    _ = await wait(30) { !line.waiting.isEmpty }
    check(line.waiting.count == 1 && line.people.isEmpty, "with a call on, a new page waits at the door too")
    mark("asked")
    _ = await wait(3) { false }
    if let knock = line.waiting.first { line.admit(knock.key) }
    _ = await wait(30) { marked("straight-done") }
    check(recorded == before, "no more of their voice by the direct way")
    check(line.people.isEmpty && line.waiting.isEmpty, "let in, they are sent to the call")
    check(line.move.arrived(["Asha", "Asha"]) && line.move.people.isEmpty, "arrived in the call: no longer awaited")

    // The call ends: direct works again. Then a page that can't connect, and a call that will not start.
    line.use(meetingURL: nil)
    line.callEnded()
    try? await Task.sleep(nanoseconds: 1_500_000_000)
    mark("call-over")
    _ = await wait(30) { line.waiting.first?.away == true }
    check(line.waiting.first?.away == true, "a page that can't connect still shows at the door")
    if let knock = line.waiting.first { line.admit(knock.key) }
    check(line.waiting.isEmpty && line.move.people.isEmpty, "let in: waiting for the call, nobody moved yet")
    line.callFailed()
    check(line.waiting.first?.away == true, "the call failed: they are at the door again")
    _ = await wait(30) { marked("told") }
    if let knock = line.waiting.first { line.admit(knock.key) }
    line.use(meetingURL: call, alreadyThere: [])
    check(line.move.people.map(\.name) == ["Asha"], "once the call is up they are awaited there")
    _ = await wait(30) { marked("away-done") }
    line.move.clear()
    line.use(meetingURL: nil)
    try? await Task.sleep(nanoseconds: 1_500_000_000)
    mark("direct-again")
    _ = await wait(30) { !line.waiting.isEmpty }
    check(line.waiting.first?.away == false, "with the call gone, direct works again")
    let had = recorded, leftBefore = left
    if let knock = line.waiting.first { line.admit(knock.key) }
    _ = await wait(30) { recorded > had + 20 }
    check(recorded > had + 20, "and their voice is recorded again after the move")
    _ = await wait(30) { left > leftBefore }
    check(left > leftBefore && line.people.isEmpty, "leaving takes them off the list")
    line.close()
    try? await Task.sleep(nanoseconds: 700_000_000)
    print(failures == 0 ? "PAGE CHECK OK" : "PAGE CHECK FAILED")
    exit(failures == 0 ? 0 : 1)
}
Task { @MainActor in await run() }
RunLoop.main.run(until: Date().addingTimeInterval(150))
print("PAGE CHECK FAILED: timed out")
exit(1)

// The Mac's side of the limits check (scripts/guest-link-page-check.sh limits): the real DirectLine. It refuses "Nope"
// at once, lets "Asha" in once when told to, and leaves everyone else at the door; drive-limits.js looks on.
import Foundation

signal(SIGPIPE, SIG_IGN); setvbuf(stdout, nil, _IONBF, 0)
DirectPeer.loopbackOnly = true
let origin = CommandLine.arguments[1]
let marks = CommandLine.arguments[2]
var failures = 0
func check(_ ok: Bool, _ what: String) { print("\(ok ? "ok  " : "FAIL") mac: \(what)"); if !ok { failures += 1 } }

@MainActor func run() async {
    guard let address = await DirectLine.makeAddress(origin: origin) else { check(false, "made no address"); exit(1) }
    let line = DirectLine(origin: origin, address: address)
    line.open(title: "Hall", meetingURL: nil)
    FileHandle.standardOutput.write(Data("LINK \(line.page)\n".utf8))
    func marked(_ name: String) -> Bool { FileManager.default.fileExists(atPath: marks + "/" + name) }
    var admitted = false, cameBack = false, most = 0, gone = false, everyone: (in: Int, coming: Int)?
    while !marked("done") {
        for knock in line.waiting {
            if knock.name == "Nope" { line.refuse(knock.key) }
            if knock.name == "Asha", !admitted, marked("admit") { admitted = true; line.admit(knock.key) }
        }
        // "Let all in" with no call: eight come in directly and the rest wait for the call, still listed.
        if everyone == nil, marked("all") {
            for knock in line.waiting { line.admit(knock.key) }
            everyone = (line.people.count, line.coming.count)
        }
        most = max(most, line.waiting.count + line.people.count)
        // In again after being lost, with no Let in from here.
        if admitted, line.people.isEmpty { gone = true }
        if gone, line.people.contains(where: { $0.name == "Asha" }) { cameBack = true }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    check(most <= GuestLinkRules.namedCap, "never more than \(GuestLinkRules.namedCap) at the door or in (\(most))")
    check(everyone?.in == GuestLinkRules.maximum && everyone?.coming == 40 - GuestLinkRules.maximum,
          "let all in: \(everyone?.in ?? 0) directly, \(everyone?.coming ?? 0) waiting for the call, none lost")
    check(cameBack, "dropped and back again is let straight in")
    line.close()
    try? await Task.sleep(nanoseconds: 700_000_000)
    print(failures == 0 ? "PAGE CHECK OK" : "PAGE CHECK FAILED")
    exit(failures == 0 ? 0 : 1)
}
Task { @MainActor in await run() }
RunLoop.main.run(until: Date().addingTimeInterval(170))
print("PAGE CHECK FAILED: timed out")
exit(1)

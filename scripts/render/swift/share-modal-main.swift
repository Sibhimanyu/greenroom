// Off-screen render of the Share modal, the chooser cards and the confirmations. Sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

/// A busy sample "frame" so legibility is judged over a real-looking picture (staged colours, nobody's footage).
let sampleFrame: NSImage = {
    let s = NSSize(width: 320, height: 180)
    return NSImage(size: s, flipped: false) { r in
        NSGradient(colors: [NSColor(srgbRed: 0.1, green: 0.3, blue: 0.5, alpha: 1), NSColor(srgbRed: 0.9, green: 0.7, blue: 0.2, alpha: 1)])!.draw(in: r, angle: 35)
        NSColor.white.withAlphaComponent(0.8).setFill(); NSBezierPath(ovalIn: NSRect(x: 200, y: 40, width: 90, height: 90)).fill()
        return true
    }
}()

struct Modal: View {
    var readiness: ShareReadiness = .ready
    var existing: [(email: String, role: ShareRole)] = []
    var draft: [(email: String, role: ShareRole)] = []
    var phase: ShareModalPhase = .form
    var link: String?
    var field = ""
    var note = ""
    var grants: [String: EditGrant] = [:]
    @State private var chat = true
    @State private var questions = false
    var body: some View {
        ShareModalView(input: ShareModalInput(title: "Intro to cells, week 3", length: 48 * 60, image: sampleFrame, readiness: readiness,
                                              ownEmail: "sibhi@example.com", existing: existing, phase: phase, pageLink: link,
                                              includedLine: "The recording, its layers, voices, edits and saved versions. About 412 MB.", grants: grants),
                       includeChat: $chat, includeQuestions: $questions, field: field, draft: draft, note: note)
    }
}

struct Chooser: View {
    let choices: [ShareOption]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Share this session").font(.system(size: 15, weight: .semibold))
            ShareChooserView(choices: choices)
        }.padding(16).frame(width: 380).background(ShareInk.surface)
    }
}

/// Over a picture, as the popover sits over the video.
struct OverPicture<V: View>: View {
    let content: V
    var body: some View {
        ZStack { Image(nsImage: sampleFrame).resizable().aspectRatio(contentMode: .fill); content.shadow(radius: 12) }
    }
}

func save<V: View>(_ view: V, _ size: NSSize, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

var cloud = CloudStatus(); cloud.uploading = 0.42
var saved = CloudStatus(); saved.inCloud = true
let people: [(email: String, role: ShareRole)] = [("meera.iyer@example.com", .editor), ("ravi@example.com", .viewer)]

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    let w = ShareModalView.width
    save(Modal(), NSSize(width: w, height: 560), dark, "share-1-empty-\(s)")
    save(Modal(draft: [("kim@example.com", .viewer), ("ravi@example.com", .editor)], field: "meera@exa", note: "Have a look at the second half."), NSSize(width: w, height: 640), dark, "share-2-with-people-\(s)")
    save(Modal(existing: people, draft: [("kim@example.com", .viewer)], phase: .uploading(fraction: 0.42, doneBytes: 173_000_000, totalBytes: 412_000_000, paused: false)), NSSize(width: w, height: 640), dark, "share-3-uploading-\(s)")
    save(Modal(existing: people, phase: .shared(people: 2), link: "https://example.com/app/session/?id=12"), NSSize(width: w, height: 640), dark, "share-4-shared-\(s)")
    save(Modal(readiness: .needsWorkDrive, draft: [("kim@example.com", .viewer)]), NSSize(width: w, height: 600), dark, "share-5-not-connected-\(s)")
    let grantPeople: [(email: String, role: ShareRole)] = [("meera.iyer@example.com", .editor), ("ravi@example.com", .editor), ("kim@example.com", .editor),
                                                          ("lee@example.com", .editor), ("sam@example.com", .editor), ("ann@example.com", .editor), ("joe@example.com", .viewer)]
    let grantStates: [String: EditGrant] = [
        "meera.iyer@example.com": EditGrant(state: .refused, code: "R910"), "ravi@example.com": EditGrant(state: .applying),
        "kim@example.com": EditGrant(state: .needsConnect), "lee@example.com": EditGrant(state: .needsCopy),
        "sam@example.com": EditGrant(state: .removing), "ann@example.com": EditGrant(state: .active)]
    save(Modal(existing: grantPeople, phase: .shared(people: 7), link: "https://example.com/app/session/?id=12", grants: grantStates), NSSize(width: w, height: 780), dark, "share-7-grant-lines-\(s)")
    save(Modal(readiness: .signedOut), NSSize(width: w, height: 540), dark, "share-6-signed-out-\(s)")
    save(CloudSetupModalView(title: "Intro to cells, week 3", image: sampleFrame, readiness: .needsWorkDrive), NSSize(width: 440, height: 330), dark, "cloud-setup-\(s)")
    let before = ShareOptionRules.choices(youtube: .available, cloud: CloudStatus(), busy: false, sharedWith: 0)
    save(OverPicture(content: Chooser(choices: before)), NSSize(width: 520, height: 400), dark, "chooser-1-\(s)")
    save(Chooser(choices: ShareOptionRules.choices(youtube: .available, cloud: cloud, busy: false, sharedWith: 0)), NSSize(width: 380, height: 300), dark, "chooser-2-uploading-\(s)")
    save(Chooser(choices: ShareOptionRules.choices(youtube: .uploaded, cloud: saved, busy: false, sharedWith: 2)), NSSize(width: 380, height: 300), dark, "chooser-3-saved-\(s)")
    save(ShareConfirmView(spec: ShareConfirmRules.stopSharing(title: "Intro to cells, week 3")), NSSize(width: 420, height: 330), dark, "confirm-stop-\(s)")
    save(ShareConfirmView(spec: ShareConfirmRules.removeFromMac(title: "Monday morning", editedOnly: true)), NSSize(width: 420, height: 240), dark, "confirm-remove-edited-\(s)")
    save(ShareConfirmView(spec: ShareConfirmRules.deleteEverywhere(title: "Intro to cells, week 3", onThisMac: true, sharedWith: 2)), NSSize(width: 420, height: 300), dark, "confirm-delete-\(s)")
}

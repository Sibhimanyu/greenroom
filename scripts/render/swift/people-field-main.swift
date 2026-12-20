// Off-screen render of the email box with live suggestions (PeopleField): the list open in the Share modal and the Invite sheet,
// recent on focus, the connect row, "Add <email>", the Host field. Sample people only (example.com), a preview model holds the list open.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func save<V: View>(_ view: V, width: CGFloat, minHeight: CGFloat = 0, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: minHeight, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    let size = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.7))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

func person(_ email: String, _ name: String?, recent: Bool = false) -> PersonSuggestion { PersonSuggestion(email: email, name: name, recent: recent) }
let recentPeople = [person("meera.iyer@example.com", "Meera Iyer", recent: true), person("ravi.kumar@example.com", "Ravi Kumar", recent: true),
                    person("asha@school.example.org", nil, recent: true)]
let orgPeople = [person("meena.rao@example.com", "Meena Rao"), person("mehul.shah@example.com", "Mehul Shah"), person("meghna@example.com", "Meghna Das")]
struct FixedDirectory: PeopleDirectory {
    let answer: DirectoryAnswer
    func search(_ query: String) async -> DirectoryAnswer { answer }
    func recent() async -> DirectoryAnswer { answer }
}
let sampleFrame: NSImage = NSImage(size: NSSize(width: 320, height: 180), flipped: false) { r in
    NSGradient(colors: [NSColor(srgbRed: 0.1, green: 0.3, blue: 0.5, alpha: 1), NSColor(srgbRed: 0.9, green: 0.7, blue: 0.2, alpha: 1)])!.draw(in: r, angle: 35); return true
}

struct Modal: View {
    var field = ""
    var model: PeopleFieldModel
    var existing: [(email: String, role: ShareRole)] = [("ravi.kumar@example.com", .viewer)]
    @State private var chat = true
    @State private var questions = false
    var body: some View {
        var v = ShareModalView(input: ShareModalInput(title: "Intro to cells, week 3", length: 48 * 60, image: sampleFrame, readiness: .ready,
                                                      ownEmail: "sibhi@example.com", existing: existing, pageLink: nil,
                                                      includedLine: "The recording, its layers, voices, edits and saved versions. About 412 MB."),
                               includeChat: $chat, includeQuestions: $questions, field: field)
        v.peopleModel = model
        return v
    }
}

func inviteSheet(text: String = "", chips: [String] = [], model: PeopleFieldModel) -> CrewInviteSheet {
    var s = CrewInviteSheet(subtitle: "Morning reading class", signedIn: true, invites: [], composerText: text,
                            send: { _, _ in }, copy: { _ in }, resend: { _ in }, revoke: { _ in }, signIn: {}, done: {})
    s.composerModel = model; s.composerChips = chips
    return s
}

func planSheet(host: String, model: PeopleFieldModel) -> PlanSessionSheet {
    var s = PlanSessionSheet(saved: nil, signedIn: true, title: "Friday review", host: host,
                             save: { _, _, _, _, _ in }, invite: { _, _ in }, copy: { _ in }, resend: { _ in }, revoke: { _ in },
                             cancelPlan: { _ in }, signIn: {}, done: {})
    s.hostModel = model
    return s
}

@MainActor func models() -> (typing: PeopleFieldModel, recent: PeopleFieldModel, connect: PeopleFieldModel, add: PeopleFieldModel, host: PeopleFieldModel) {
    (PeopleFieldModel(answer: DirectoryAnswer(people: [recentPeople[0]] + orgPeople, org: .ok), open: true, highlight: 1),
     PeopleFieldModel(answer: DirectoryAnswer(people: recentPeople, org: .ok), open: true, highlight: nil),
     PeopleFieldModel(answer: DirectoryAnswer(people: recentPeople, org: .needsConnect), open: true, highlight: nil),
     PeopleFieldModel(answer: DirectoryAnswer(people: [orgPeople[0]], org: .ok), open: true, highlight: nil),
     PeopleFieldModel(answer: DirectoryAnswer(people: [recentPeople[0]] + [orgPeople[0]], org: .ok), open: true, highlight: 0))
}

MainActor.assumeIsolated {
    for dark in [false, true] {
        let s = dark ? "dark" : "light"
        let m = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: m.typing.answer!)
        save(Modal(field: "me", model: m.typing), width: 540, minHeight: 640, dark, "mac-people-share-open-\(s)")
        let m2 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: m2.recent.answer!)
        save(Modal(field: "", model: m2.recent), width: 540, minHeight: 640, dark, "mac-people-share-recent-\(s)")
        let m3 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: m3.connect.answer!)
        save(Modal(field: "", model: m3.connect), width: 540, minHeight: 640, dark, "mac-people-share-needs-connect-\(s)")
        let m4 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: m4.add.answer!)
        save(Modal(field: "sam@newhire.example.com", model: m4.add), width: 540, minHeight: 640, dark, "mac-people-share-add-\(s)")
        let i1 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: i1.typing.answer!)
        save(inviteSheet(text: "meh", chips: ["ravi.kumar@example.com"], model: i1.typing), width: 460, minHeight: 470, dark, "mac-people-invite-open-\(s)")
        let i2 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: i2.recent.answer!)
        save(inviteSheet(model: i2.recent), width: 460, minHeight: 470, dark, "mac-people-invite-recent-\(s)")
        let i3 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: i3.connect.answer!)
        save(inviteSheet(model: i3.connect), width: 460, minHeight: 470, dark, "mac-people-invite-needs-connect-\(s)")
        let i4 = models()
        PeopleFieldHooks.directory = FixedDirectory(answer: i4.host.answer!)
        save(planSheet(host: "me", model: i4.host), width: 460, minHeight: 560, dark, "mac-people-plan-host-\(s)")
    }
}

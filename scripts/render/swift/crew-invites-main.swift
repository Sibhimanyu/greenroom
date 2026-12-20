// Off-screen render of crew invites (Mac): the invite sheet, the plan sheet, the Start offer, the console's Invite row. Sample names only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func save<V: View>(_ view: V, _ width: CGFloat, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    let size = hosting.fittingSize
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

let now = Date()
func inv(_ id: String, _ email: String, _ role: String, _ state: String, _ mail: String?, name: String? = nil, link: String? = nil) -> CrewInvite {
    CrewInvite(id: id, email: email, role: role, state: state, mail: mail, link: link, name: name)
}
let sample = [
    inv("1", "ravi@zoho.com", "operator", "joined", "sent", name: "Ravi"),
    inv("2", "meera.rao@zoho.com", "moderator", "pending", "sent", link: "https://greenroom.example/join/#i=abc"),
    inv("3", "asha@school.org", "moderator", "pending", "not_set_up", link: "https://greenroom.example/join/#i=def"),
    inv("4", "lee@school.org", "operator", "pending", "failed"),
    inv("5", "old@zoho.com", "moderator", "revoked", "sent"),
]
let noMailOnly = [inv("3", "asha@school.org", "moderator", "pending", "not_set_up", link: "https://greenroom.example/join/#i=def"),
                  inv("6", "kiran@school.org", "operator", "pending", "not_set_up", link: "https://greenroom.example/join/#i=ghi")]
let noop: () -> Void = {}
func sheet(_ subtitle: String?, signedIn: Bool = true, invites: [CrewInvite] = [], links: [String: String] = [:], notice: String? = nil, problem: String? = nil, text: String = "", copied: String? = nil) -> CrewInviteSheet {
    CrewInviteSheet(subtitle: subtitle, signedIn: signedIn, invites: invites, links: links, problem: problem, notice: notice, copiedID: copied, composerText: text,
                    send: { _, _ in }, copy: { _ in }, resend: { _ in }, revoke: { _ in }, signIn: noop, done: noop)
}
let links = ["2": "https://greenroom.example/join/#i=abc", "3": "https://greenroom.example/join/#i=def"]
let plan = CrewPlan(id: "p1", title: "Friday review", plannedAt: now.addingTimeInterval(86400 + 3600), state: "planned", sessionCode: nil, invites: sample)
let today = CrewPlan(id: "p2", title: "Morning reading class", plannedAt: now.addingTimeInterval(1800), state: "planned", sessionCode: nil, invites: Array(sample.prefix(3)))
let later = CrewPlan(id: "p3", title: "Staff briefing", plannedAt: now.addingTimeInterval(5 * 3600), state: "planned", sessionCode: nil, invites: [])

func planSheet(saved: CrewPlan? = nil, signedIn: Bool = true, title: String = "", text: String = "", upcoming: [CrewPlan] = [], notice: String? = nil) -> PlanSessionSheet {
    PlanSessionSheet(saved: saved, signedIn: signedIn, links: links, notice: notice, upcoming: upcoming, now: now, title: title, composerText: text,
                     save: { _, _, _, _ in }, invite: { _, _ in }, copy: { _ in }, resend: { _ in }, revoke: { _ in }, cancelPlan: { _ in }, signIn: noop, done: noop)
}

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    save(sheet("Morning reading class"), 460, dark, "mac-invite-sheet-empty-\(s)")
    save(sheet("Morning reading class", invites: sample, links: links, notice: "2 invites sent. 1 needs its link copied.", copied: "2"), 460, dark, "mac-invite-sheet-invites-\(s)")
    save(sheet("Morning reading class", invites: noMailOnly, links: links, notice: "2 need their links copied."), 460, dark, "mac-invite-sheet-mail-not-set-up-\(s)")
    save(sheet("Morning reading class", invites: [sample[0]], text: "meera@zoho.com, ravi@ nobody asha@school.org"), 460, dark, "mac-invite-sheet-bad-emails-\(s)")
    save(sheet(nil, signedIn: false), 460, dark, "mac-invite-sheet-signed-out-\(s)")
    save(planSheet(title: "", upcoming: [plan, later]), 460, dark, "mac-plan-sheet-\(s)")
    save(planSheet(title: "Friday review", text: "meera@zoho.com, ravi@zoho.com"), 460, dark, "mac-plan-sheet-filled-\(s)")
    save(planSheet(saved: plan, notice: "2 invites sent. 1 needs its link copied."), 460, dark, "mac-plan-sheet-saved-\(s)")
    save(CrewStartOffer(plans: [today], now: now, choose: { _ in }, cancel: noop), 400, dark, "mac-start-offer-one-\(s)")
    save(CrewStartOffer(plans: [today, later], now: now, choose: { _ in }, cancel: noop), 400, dark, "mac-start-offer-many-\(s)")
    // The console's Co-hosts card: the Invite row and who is invited (300 wide, 10 pt padding like ConsoleCard).
    save(VStack(alignment: .leading, spacing: 8) {
        CrewInviteButtonRow(signedIn: true, invite: noop, signIn: noop)
        CrewInviteeLines(invites: sample)
    }.padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06))).padding(14), 300, dark, "mac-console-invite-\(s)")
    save(VStack(alignment: .leading, spacing: 8) {
        CrewInviteButtonRow(signedIn: false, invite: noop, signIn: noop)
    }.padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06))).padding(14), 300, dark, "mac-console-invite-signed-out-\(s)")
}

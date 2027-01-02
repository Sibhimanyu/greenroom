//
//  LabStartSheet.swift
//
//  Start a session (drawing 11), the same as the website's page (docs/specs/lab-same.md): the laptops I can use now,
//  the session's name, the website to test and the crew. Start is never greyed for a missing field: a press says it.
//
import AppKit
import SwiftUI

struct LabStartLaptop: Identifiable, Equatable {
    /// The hub's id.
    var id: String
    var name: String
    var line: String
    /// Why it cannot be used now.
    var why: String?
    /// Who has it later today (LA13).
    var note: String? = nil
    /// The one Start was pressed for.
    var asked = false
    /// "Online", "Asleep" or "Not heard".
    var tag = "Online"
}

struct LabStartSheet: View {
    let laptops: [LabStartLaptop]
    let start: (_ name: String, _ website: String, _ ids: [String], _ crew: [LabCrewInvite]) -> Void
    let cancel: () -> Void
    /// Given when a laptop was not found.
    var lookAgain: (() -> Void)? = nil
    /// WorkDrive is not connected or uploads not allowed: said before the session starts, put right on the website.
    var needs: String? = nil
    /// "Laptops you can use now" for the owner and admins, "Laptops booked now" for a host.
    var heading = "Laptops booked now"
    /// The host's address: its domain is the hint, and it cannot be added.
    var me = ""

    @State private var crew: [LabCrewInvite]
    @State private var email = ""
    @State private var crewProblem: String?
    @State private var said: String?
    @State private var name: String
    @State private var website: String
    @State private var chosen: Set<String>

    static let nameLimit = 80

    init(laptops: [LabStartLaptop], name: String = "", website: String = "", needs: String? = nil, heading: String = "Laptops booked now",
         me: String = "", crew: [LabCrewInvite] = [], start: @escaping (String, String, [String], [LabCrewInvite]) -> Void,
         cancel: @escaping () -> Void, lookAgain: (() -> Void)? = nil) {
        self.lookAgain = lookAgain
        self.needs = needs
        self.heading = heading
        self.me = me
        self.laptops = laptops; self.start = start; self.cancel = cancel
        _name = State(initialValue: name)
        _website = State(initialValue: website)
        _crew = State(initialValue: crew)
        _chosen = State(initialValue: Set(LabLaptopsRules.initialChosen(usable: laptops.filter { $0.why == nil }.map(\.id),
                                                                         asked: laptops.first(where: \.asked)?.id)))
    }

    private var site: String { website.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var siteProblem: String? { LabLaptopsRules.websiteOK(site) ? nil : LabLaptopsRules.badWebsite }
    private var why: String? {
        LabLaptopsRules.startProblem(chosen: laptops.filter { chosen.contains($0.id) && $0.why == nil }.count, name: name, website: website)
    }

    var body: some View {
        LabDialog(title: "Start a session", width: 860) {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 12) {
                    card {
                        Text(heading).font(.lab(.heading, .semibold))
                        if laptops.count > 4 {
                            ScrollView { VStack(spacing: 8) { ForEach(laptops) { pick($0) } } }.frame(height: 240)
                        } else {
                            ForEach(laptops) { pick($0) }
                        }
                        if let lookAgain { Button("Try again", action: lookAgain).buttonStyle(.labPill(.white, .small)) }
                    }
                    card {
                        labelled("Name") {
                            TextField("", text: $name).textFieldStyle(.lab(fill: LabColor.surface, height: 44)).accessibilityLabel("Name")
                                .onChange(of: name) { _, new in if new.count > Self.nameLimit { name = String(new.prefix(Self.nameLimit)) } }
                        }
                        labelled("Website to test") {
                            TextField(text: $website, prompt: Text("shop.example.com").foregroundStyle(LabColor.muted)) { Text("Website to test") }
                                .labelsHidden().textFieldStyle(.lab(fill: LabColor.surface, height: 44))
                        }
                    }
                    if let needs {
                        HStack(alignment: .top, spacing: 10) {
                            Text(needs).font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Button("Open website") { if let url = LabLaptopSessions.websiteLive { NSWorkspace.shared.open(url) } }
                                .buttonStyle(.labPill(.quiet, .small))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                crewCard.frame(maxWidth: .infinity)
            }
            if let said { Text(said).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true) }
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(action: press) { LabIconLabel(title: "Start session", symbol: "play") }
                .buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
        .onChange(of: why) { _, _ in said = nil }
    }

    private func press() {
        // An address typed but not yet added is meant.
        guard add() else { return }
        if let why { said = why; return }
        start(name.trimmingCharacters(in: .whitespacesAndNewlines), site, laptops.map(\.id).filter(chosen.contains), crew)
    }

    // MARK: Crew

    private var domain: String { me.split(separator: "@").count == 2 ? String(me.split(separator: "@")[1]) : "" }

    private var crewCard: some View {
        card {
            Text("Crew").font(.lab(.heading, .semibold))
            Text("You host. Operators can control and record. Moderators watch, talk and write.")
                .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            if !crew.isEmpty {
                ScrollView { VStack(spacing: 8) { ForEach(crew) { person($0) } } }.frame(height: min(240, CGFloat(crew.count) * 48))
            }
            HStack(spacing: 8) {
                TextField(text: $email, prompt: Text(domain.isEmpty ? "Email" : "Email at \(domain)").foregroundStyle(LabColor.muted)) {
                    Text("Email of a crew member")
                }
                .labelsHidden().textFieldStyle(.lab(fill: LabColor.surface, height: 44)).onSubmit { _ = add() }
                Button("Add") { _ = add() }.buttonStyle(.labPill(.white, .medium))
            }
            if let crewProblem { Text(crewProblem).font(.lab(.caption)).foregroundStyle(LabColor.red) }
        }
    }

    private func person(_ p: LabCrewInvite) -> some View {
        let local = String(p.email.split(separator: "@").first ?? "")
        return HStack(spacing: 10) {
            LabAdminAvatar(name: local, email: p.email, size: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(local).font(.lab(.small, .semibold)).lineLimit(1)
                Text(p.email).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            LabSegmented("Role of \(p.email)", selection: Binding(get: { p.role }, set: { role in
                if let i = crew.firstIndex(where: { $0.email == p.email }) { crew[i].role = role }
            }), options: [.operating, .moderator], size: .small, track: LabColor.quietDeep) { Text($0.title) }
                .fixedSize()
            Button { crew.removeAll { $0.email == p.email } } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Remove \(p.email)")
        }
    }

    /// False: what is typed cannot be added, and why is said.
    private func add() -> Bool {
        switch LabLaptopsRules.addCrew(email, me: me, to: crew) {
        case .success(let next):
            crew = next; email = ""; crewProblem = nil
            return true
        case .failure(let problem):
            crewProblem = problem.words
            return false
        }
    }

    private func card<C: View>(@ViewBuilder _ inside: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { inside() }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
    }

    private func labelled<C: View>(_ title: String, @ViewBuilder _ inside: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.lab(.small, .semibold))
            inside()
        }
    }

    private func pick(_ laptop: LabStartLaptop) -> some View {
        let on = chosen.contains(laptop.id)
        return Button { if on { chosen.remove(laptop.id) } else { chosen.insert(laptop.id) } } label: {
            HStack(spacing: 12) {
                LabCheck(on: on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(laptop.name).font(.lab(.small, .semibold)).lineLimit(1)
                    Text(laptop.why ?? laptop.note ?? laptop.line).font(.lab(.caption)).foregroundStyle(laptop.why == nil && laptop.note == nil ? LabColor.muted : LabColor.amber).lineLimit(2).help(laptop.why ?? "")
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Circle().fill(laptop.tag == "Online" ? LabColor.live : LabColor.muted).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(laptop.tag).font(.lab(.caption, .semibold))
                }
                .padding(.horizontal, 10).frame(height: 26).background(LabColor.quiet, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(.horizontal, 12).frame(height: 54)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous).strokeBorder(LabColor.act, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .unavailable(because: laptop.why)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

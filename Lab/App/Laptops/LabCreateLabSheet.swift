//
//  LabCreateLabSheet.swift
//
//  Create a lab, three steps in one sheet (drawings 34 to 36): name it, add the first laptop by the code it shows, add
//  admins. The lab exists from the first step; the other two can be left for Admin.
//
import SwiftUI

struct LabCreateLabActions {
    /// The new lab's id.
    var create: (String) async throws -> String
    var claim: (_ place: String, _ code: String) async throws -> LabJoin
    /// Looked at while a claimed laptop waits for the yes on it.
    var joining: (_ place: String) async throws -> LabLabsClient.Joining
    var add: (_ place: String, LabLabsClient.NewPerson) async throws -> LabPersonAnswer
    var copy: (String) -> Void = { _ in }
}

struct LabCreateLabSheet: View {
    let actions: LabCreateLabActions
    let close: () -> Void

    struct Person: Identifiable, Equatable { var email: String; var id: String { email } }

    @State private var step: Int
    @State private var name: String
    @State private var place: String?
    @State private var code: String
    @State private var claimed: LabJoin?
    @State private var added: String?
    @State private var people: [Person]
    @State private var email = ""
    @State private var problem: String?
    @State private var busy = false

    /// The steps' starting values are for off-screen renders.
    init(actions: LabCreateLabActions, step: Int = 0, name: String = "", place: String? = nil, code: String = "", people: [Person] = [],
         close: @escaping () -> Void) {
        self.actions = actions; self.close = close
        _step = State(initialValue: step); _name = State(initialValue: name); _place = State(initialValue: place)
        _code = State(initialValue: code); _people = State(initialValue: people)
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var digits: String { code.filter(\.isNumber) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            steps.frame(maxWidth: .infinity)
            switch step {
            case 0: naming
            case 1: laptop
            default: adding
            }
            if let problem { Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(28)
        .frame(width: step == 1 ? 680 : 640, alignment: .leading)
        .labPopover()
        .task(id: claimed?.join) { await wait() }
    }

    private var steps: some View {
        HStack(spacing: 12) {
            ForEach(Array(["Name it", "Add a laptop", "Add admins"].enumerated()), id: \.offset) { i, title in
                if i > 0 { Rectangle().fill(LabColor.line).frame(width: 36, height: 2) }
                HStack(spacing: 8) {
                    Group {
                        if i < step { Image(systemName: "checkmark").labIcon(12, .bold) } else { Text("\(i + 1)").font(.lab(.small, .semibold)) }
                    }
                    .foregroundStyle(i <= step ? LabColor.onAct : LabColor.muted)
                    .frame(width: 28, height: 28).background(i <= step ? LabColor.act : LabColor.quiet, in: Circle())
                    Text(title).font(.lab(.small, .semibold)).foregroundStyle(i == step ? LabColor.ink : LabColor.muted)
                }
            }
        }
    }

    private func heading(_ title: String, _ sub: String) -> some View {
        VStack(spacing: 6) {
            Text(title).labHeading(.sheet).accessibilityAddTraits(.isHeader)
            Text(sub).font(.lab(.small)).foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 1

    @ViewBuilder private var naming: some View {
        heading("Name your lab", "People you invite, and people who ask to use it, see this name.")
        TextField("Lab name", text: $name).textFieldStyle(.lab)
            .onChange(of: name) { _, new in if new.count > 80 { name = String(new.prefix(80)) } }
        foot {
            Button("Cancel", action: close).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(busy ? "Creating\u{2026}" : "Continue") {
                run { place = try await actions.create(cleanName); step = 1 }
            }
            .buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
            .unavailable(because: cleanName.isEmpty ? "Type a name." : busy ? "Creating the lab." : nil)
        }
    }

    // MARK: 2

    @ViewBuilder private var laptop: some View {
        heading("Add your first laptop", "Do this with the laptop next to you. Its administrator password is needed.")
        numbered(1, "On the laptop, run")
        command("Mac", LabInstallSystem.macLinux.command)
        Text("A set-up window then opens on the laptop. Allow what it asks for, then press Get a code.").font(.lab(.small)).foregroundStyle(LabColor.muted).padding(.leading, 90)
        command("Windows", LabInstallSystem.windows.command + "\ngrlab join")
        numbered(2, "Type the code the laptop shows")
        HStack {
            TextField("6 digits", text: $code).textFieldStyle(.lab).frame(width: 220)
                .onChange(of: code) { _, new in code = String(new.filter(\.isNumber).prefix(6)) }
            Spacer()
            Button("Add laptop") {
                guard let place else { return }
                run { claimed = try await actions.claim(place, digits); added = nil }
            }
            .buttonStyle(.labPill(.main))
            .unavailable(because: digits.count == 6 ? (busy || claimed != nil ? "One moment." : nil) : "Type the 6 digits.")
        }
        if let added { Label("\(added) is added.", systemImage: "checkmark").font(.lab(.small, .semibold)).foregroundStyle(LabColor.liveText) }
        else if let claimed { Text("Now say yes on \(claimed.name).").font(.lab(.small, .semibold)) }
        HStack {
            Spacer()
            Button(added == nil ? "Add a laptop later" : "Continue") { problem = nil; step = 2 }
                .buttonStyle(.labPill(added == nil ? .plain : .main))
        }
    }

    /// The laptop is added once somebody says yes on it; looked for every few seconds.
    private func wait() async {
        guard let claim = claimed, let place else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            guard let now = try? await actions.joining(place) else { continue }
            if let laptop = now.laptops.first(where: { $0.join == claim.join }) { added = laptop.name; claimed = nil; code = ""; return }
            guard let state = now.joining.first(where: { $0.join == claim.join })?.state else { problem = "The code ran out. Try again."; claimed = nil; return }
            if state == "refused" { problem = "The laptop said no."; claimed = nil; return }
        }
    }

    // MARK: 3

    @ViewBuilder private var adding: some View {
        heading("Add admins", "An admin can manage the lab\u{2019}s laptops, people and bookings, and use any free laptop.\nPeople who want to use the laptops ask for a time, or an admin schedules one for them.")
        if !people.isEmpty {
            ScrollView { VStack(spacing: 8) { ForEach(people) { row($0) } } }
                .frame(height: min(4, CGFloat(people.count)) * 60 - 8)
        }
        HStack(spacing: 8) {
            TextField("Email at your company", text: $email).textFieldStyle(.lab).onSubmit(queue)
            Button("Add", action: queue).buttonStyle(.labPill()).unavailable(because: email.contains("@") ? nil : "Type an email.")
        }
        foot {
            Button("Back") { problem = nil; step = 1 }.buttonStyle(.labPill(.plain))
                .unavailable(because: busy ? "Adding." : nil)
            if people.isEmpty {
                Button("Skip", action: close).buttonStyle(.labPill(.plain)).keyboardShortcut(.cancelAction)
            } else {
                Button(busy ? "Adding\u{2026}" : "Done", action: finish).buttonStyle(.labPill(.main))
                    .unavailable(because: busy ? "Adding." : nil)
            }
        }
    }

    private func queue() {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard address.contains("@"), !people.contains(where: { $0.email == address }) else { return }
        people.append(Person(email: address))
        email = ""
    }

    private func finish() {
        queue()
        guard let place else { return close() }
        run {
            while let person = people.first {
                // One that is refused stays in the list, with why.
                _ = try await actions.add(place, LabLabsClient.NewPerson(email: person.email))
                people.removeFirst()
            }
            close()
        }
    }

    private func row(_ person: Person) -> some View {
        HStack(spacing: 10) {
            Text(person.email.prefix(1).uppercased()).font(.lab(.small, .semibold))
                .frame(width: 32, height: 32).background(LabColor.oat, in: Circle()).accessibilityHidden(true)
            Text(person.email).font(.lab(.small, .semibold)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Button { people.removeAll { $0.email == person.email } } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                .buttonStyle(.labPill(.white, .small, round: true)).accessibilityLabel("Remove")
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(height: 52)
        .labCard(corner: LabRadius.field)
    }

    // MARK: Parts

    private func numbered(_ n: Int, _ words: String) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.lab(.small, .semibold)).frame(width: 28, height: 28).background(LabColor.quiet, in: Circle())
            Text(words).font(.lab(.body, .semibold))
        }
    }

    private func command(_ system: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text(system).font(.lab(.small, .semibold)).frame(width: 64, alignment: .leading)
            Text(text).font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button { actions.copy(text) } label: { LabIconLabel(title: "Copy", symbol: "doc.on.doc") }.buttonStyle(.labPill(.white, .small))
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .labCard(corner: LabRadius.note)
    }

    private func foot<C: View>(@ViewBuilder _ buttons: () -> C) -> some View {
        HStack(spacing: 10) { Spacer(); buttons() }.padding(.top, 4)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true; problem = nil
        Task {
            do { try await work() }
            catch { problem = (error as? LabLabsError)?.errorDescription ?? "That did not work. Try again." }
            busy = false
        }
    }
}

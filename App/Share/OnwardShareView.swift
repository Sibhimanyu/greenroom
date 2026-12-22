//
//  OnwardShareView.swift
//  Greenroom
//
//  "Share…" for a session someone else owns, when this account has Can edit (workdrive-sharing.md W150): add people by email as
//  Can view or Can edit. Nothing is uploaded (the owner's copy is the one everybody opens), so there is no WorkDrive step. Only the
//  owner removes people or changes a role, so the list is read-only here. Solid surfaces like the main Share modal.
//
import SwiftUI

struct OnwardTarget: Identifiable, Equatable {
    var id: String
    var title: String
}

struct OnwardShareView: View {
    let target: OnwardTarget
    var done: () -> Void
    @ObservedObject private var share = ShareController.shared
    @State private var people: [AccountRules.Person] = []
    @State private var field = ""
    @State private var chips: [String] = []
    @State private var role: ShareRole = .viewer
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false
    /// The session's sections, and the limit for the people added now (Can view only; sections.md SC14: a new person's, never an existing one's).
    @State private var sections: [SectionRules.Section] = []
    @State private var scope: SharePersonScope?
    @State private var wantsSections = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Share \u{201C}\(target.title)\u{201D}").font(.system(size: 17, weight: .semibold)).lineLimit(2)
                Spacer()
                Button("Close", action: done).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    PeopleField(text: $field, chips: $chips, exclude: people.map(\.email), placeholder: "Add emails, separated by commas",
                                label: "Emails to share with", autofocus: true, onSubmit: send)
                    Picker("Access", selection: $role) {
                        ForEach(ShareRole.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().frame(width: 110)
                    Button("Share", action: send).buttonStyle(.borderedProminent).tint(Brand.green)
                        .unavailable(because: busy ? "Sharing\u{2026}" : typedAll.isEmpty ? "Type an email address." : nil)
                }
                .zIndex(1)   // the suggestion list opens over what is below
                if role == .viewer, !sections.isEmpty {
                    HStack(spacing: 6) {
                        Text("What they see").font(.system(size: 12)).foregroundStyle(ShareInk.body)
                        ShareScopeMenu(scope: scope, wantsSections: wantsSections,
                                       chooseWhole: { wantsSections = false; scope = nil }, chooseSections: { wantsSections = true })
                        Spacer(minLength: 0)
                    }
                    if wantsSections {
                        ShareSectionPicker(sections: ShareScopeWords.choices(sections), scope: scope ?? SharePersonScope(sections: [], video: .part)) { scope = $0 }
                    }
                }
                if let message {
                    Text(message).font(.system(size: 13, weight: .medium)).foregroundStyle(failed ? Color.red : Brand.link)
                }
                Text("They see it when they sign in to Greenroom with that email. Only the host removes people or changes what they can do.")
                    .font(.system(size: 12)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
                if !people.isEmpty {
                    ShareSectionLabel(text: "People")
                    ShareCardBox(padding: 4) {
                        VStack(spacing: 0) {
                            ForEach(people) { p in
                                HStack(spacing: 10) {
                                    ShareAvatar(email: p.email, size: 28)
                                    Text(p.email).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text(p.roleLine).font(.system(size: 12)).foregroundStyle(ShareInk.body)
                                }
                                .padding(8)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 480)
        .background(ShareInk.surface)
        .task { await load() }
    }

    private func load() async {
        people = await LibraryClient.shared.people(target.id) ?? []
        sections = (try? await share.carrier.sections(sessionID: target.id)) ?? []
    }

    /// The chips and anything still typed.
    private var typedAll: String { (chips + [field]).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ") }

    private func send() {
        let parsed = SessionLinkRules.parseEmails(typedAll, existing: people.map(\.email))
        if parsed.valid.isEmpty {
            failed = true
            message = parsed.invalid.isEmpty ? "Those people already have it." : "\(parsed.invalid[0]) is not an email address."
            return
        }
        if let why = ShareScopeRules.problem(role: role, scope: scope, wantsSections: wantsSections) { failed = true; message = why; return }
        busy = true; message = nil
        Task {
            let problem = await share.shareOnward(sessionID: target.id, emails: parsed.valid, role: role, scope: wantsSections ? scope : nil)
            busy = false
            await load()
            if let problem { failed = true; message = problem } else {
                failed = false; field = ""; chips = []
                message = "Shared with \(parsed.valid.count == 1 ? "1 person" : "\(parsed.valid.count) people")."
            }
        }
    }
}

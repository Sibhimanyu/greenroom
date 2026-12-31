//
//  ShareModalViews.swift
//  Greenroom
//
//  The drawn pieces of the one Share modal, the chooser cards and the confirmations, with plain values in and closures out so the
//  off-screen render (scripts/render/share-modal.sh) draws the real thing. ShareModal.swift feeds them from the controllers.
//  Every surface here is SOLID (window or control background, a hairline border) and its text is full contrast: never glass over
//  a picture, so it reads on any thumbnail, light and dark (owner, 2026-12-18; DESIGN.md decisions log). Nothing here marks what
//  leaves the Mac. Spec W120 to W129.
//
import AppKit
import SwiftUI

// MARK: - Solid surfaces and readable ink

enum ShareInk {
    /// Body text: the primary label at 72%, which is about 9:1 on the window background in light and dark (AA needs 4.5).
    static let body = Color.primary.opacity(0.72)
    static let surface = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let line = Color(nsColor: .separatorColor)
}

/// A rounded card on a solid fill with a hairline edge.
struct ShareCardBox<Content: View>: View {
    var radius: CGFloat = 12
    var padding: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ShareInk.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
    }
}

/// The small caption over a section ("PEOPLE").
struct ShareSectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold)).tracking(0.6)
            .foregroundStyle(ShareInk.body)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A person's circle: two letters on a green tint, and their photo over it when there is one.
struct ShareAvatar: View {
    let email: String
    var size: CGFloat = 30
    var body: some View {
        PersonAvatar(email: email, size: size, tint: .brand, letters: ShareModalRules.initials(email))
    }
}

// MARK: - The chooser cards

/// One choice (Upload to YouTube, Save to cloud, Share): an icon, a title, one line, and its state.
struct ShareOptionCard: View {
    let choice: ShareOption
    var run: () -> Void = {}
    var cancel: () -> Void = {}

    var body: some View {
        switch choice.state {
        case .busy: card(trailing: AnyView(EmptyView()))
        case .unavailable(let reason):
            Button(action: run) { card(trailing: AnyView(EmptyView())) }
                .buttonStyle(.plain)
                .unavailable(because: reason)
        default:
            Button(action: run) { card(trailing: AnyView(Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(ShareInk.body))) }
                .buttonStyle(.plain)
        }
    }

    private func card(trailing: AnyView) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: choice.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Brand.link)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.green.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(choice.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.primary)
                stateLine
            }
            Spacer(minLength: 0)
            trailing.padding(.top, 10)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShareInk.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(choice.title)
        .accessibilityHint(hint)
    }

    private var hint: String {
        switch choice.state {
        case .available: return choice.blurb
        case .busy(let line, _): return line
        case .done(let line): return line
        case .unavailable(let reason): return reason
        }
    }

    @ViewBuilder private var stateLine: some View {
        switch choice.state {
        case .available:
            Text(choice.blurb).font(.system(size: 12)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
        case .unavailable:
            Text(choice.blurb).font(.system(size: 12)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
        case .done(let line):
            Label(line, systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                .fixedSize(horizontal: false, vertical: true)
        case .busy(let line, let fraction):
            VStack(alignment: .leading, spacing: 6) {
                if let fraction {
                    ProgressView(value: fraction).progressViewStyle(.linear).tint(Brand.green)
                } else {
                    ProgressView().controlSize(.small)
                }
                HStack {
                    Text(line).font(.system(size: 12)).foregroundStyle(ShareInk.body)
                    Spacer(minLength: 0)
                    if fraction != nil { Button("Cancel", action: cancel).controlSize(.small) }
                }
            }
        }
    }
}

/// The three choices, one under the other.
struct ShareChooserView: View {
    let choices: [ShareOption]
    var run: (ShareOptionKind) -> Void = { _ in }
    var cancelCloud: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            ForEach(choices) { c in
                ShareOptionCard(choice: c, run: { run(c.kind) }, cancel: cancelCloud)
            }
        }
    }
}

// MARK: - Missing sign-in or WorkDrive

/// "Sign in" or "Connect WorkDrive", inside the modal, with the button that does it. The modal carries on by itself once it is done.
struct ShareMissingPanel: View {
    let readiness: ShareReadiness
    var signingIn = false
    var action: () -> Void = {}

    var body: some View {
        ShareCardBox {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: readiness == .signedOut ? "person.crop.circle.badge.checkmark" : "externaldrive.badge.icloud")
                    .font(.system(size: 18)).foregroundStyle(Brand.link).frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(ShareModalRules.missingTitle(readiness)).font(.system(size: 14, weight: .semibold))
                    Text(ShareModalRules.missingBody(readiness)).font(.system(size: 12)).foregroundStyle(ShareInk.body)
                        .fixedSize(horizontal: false, vertical: true)
                    if signingIn || readiness == .connecting || readiness == .checking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(signingIn ? "Finish signing in in your browser\u{2026}" : readiness == .connecting ? "Waiting for WorkDrive\u{2026}" : "Checking\u{2026}")
                                .font(.system(size: 12)).foregroundStyle(ShareInk.body)
                        }
                    } else if let title = ShareModalRules.missingButton(readiness) {
                        Button(action: action) { Text(title) }
                            .buttonStyle(.borderedProminent).tint(Brand.labelFill).controlSize(.regular)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - The Share modal

/// What the modal needs to know, as plain values.
struct ShareModalInput {
    var title: String
    var length: Double?
    var image: NSImage?
    var kindSymbol = "play.rectangle"
    var readiness: ShareReadiness
    var signingIn = false
    var ownEmail: String?
    var existing: [(email: String, role: ShareRole)] = []
    var phase: ShareModalPhase = .form
    var pageLink: String?
    var anotherJob = false
    var includedLine: String?
    /// Each Can edit person's WorkDrive access (by lowercased email), for the line under them.
    var grants: [String: EditGrant] = [:]
    /// The session's sections, and each existing person's limit by lowercased email (sections.md SC12).
    var sections: [SectionRules.Section] = []
    var existingScopes: [String: SharePersonScope] = [:]
    /// What the service said about each invitation email (lowercased address), and whether the sender's Zoho Mail is refused or allowed.
    var deliveries: [String: InviteDelivery] = [:]
    var mailBlocked = false
    var mailOn = false
    /// The session has a ready cloud copy (otherwise Share uploads it first).
    var inCloud = false
    /// "Share this section…" from the editor: ticked for the first Can view person added.
    var tickSection: String?
}

struct ShareModalActions {
    var share: ([(email: String, role: ShareRole)], String, ShareOptions, [String: SharePersonScope]) -> Void = { _, _, _, _ in }
    var changeScope: (String, SharePersonScope?) -> Void = { _, _ in }
    var changeRole: (String, ShareRole) -> Void = { _, _ in }
    var remove: (String) -> Void = { _ in }
    var cancelUpload: () -> Void = {}
    var signIn: () -> Void = {}
    var connect: () -> Void = {}
    var copyLink: (String) -> Void = { _ in }
    /// "Allow Zoho Mail" under an invitation that left from Greenroom's address.
    var allowMail: () -> Void = {}
    var close: () -> Void = {}
}

struct ShareModalView: View {
    let input: ShareModalInput
    var actions = ShareModalActions()
    @Binding var includeChat: Bool
    @Binding var includeQuestions: Bool
    @State private var field: String
    @State private var draft: [(email: String, role: ShareRole)]
    @State private var newRole: ShareRole = .viewer
    @State private var note: String
    @State private var message: String?
    @State private var scopes: [String: SharePersonScope] = [:]
    /// People whose "Sections…" panel is open (an open panel with nothing ticked blocks Share, SC12).
    @State private var wantsSections: Set<String> = []
    /// A Can view person with a limit that was just changed to Can edit: asked before the limit is dropped.
    @State private var askDrop: String?
    @State private var copied = false
    /// A share that asked for a sign-in or a connection and goes ahead by itself when it is there (CM10).
    @State private var waiting: (people: [(email: String, role: ShareRole)], note: String, options: ShareOptions, scopes: [String: SharePersonScope])?
    /// Only the render passes one (to show the list open); the app lets the field make its own.
    var peopleModel: PeopleFieldModel?

    static let width: CGFloat = 540

    init(input: ShareModalInput, actions: ShareModalActions = ShareModalActions(), includeChat: Binding<Bool>, includeQuestions: Binding<Bool>,
         field: String = "", draft: [(email: String, role: ShareRole)] = [], note: String = "") {
        self.input = input; self.actions = actions
        _includeChat = includeChat; _includeQuestions = includeQuestions
        _field = State(initialValue: field); _draft = State(initialValue: draft); _note = State(initialValue: note)
        _scopes = State(initialValue: input.existingScopes); _wantsSections = State(initialValue: Set(input.existingScopes.keys))
    }

    /// A section sent from the editor is ticked for each new Can view person; limits that arrive later show open.
    private func applyIncoming() {
        for (k, v) in input.existingScopes where scopes[k] == nil { scopes[k] = v; wantsSections.insert(k) }
        guard let tick = input.tickSection else { return }
        for d in draft where d.role == .viewer && scopes[d.email.lowercased()] == nil {
            scopes[d.email.lowercased()] = SharePersonScope(sections: [tick]); wantsSections.insert(d.email.lowercased())
        }
    }

    private var rows: [SharePersonRow] {
        ShareModalRules.rows(host: input.ownEmail, existing: input.existing, draft: draft, grants: input.grants, scopes: scopes,
                             deliveries: input.deliveries, mailBlocked: input.mailBlocked, mailOn: input.mailOn)
    }
    private var sectionNames: [String: String] { Dictionary(uniqueKeysWithValues: input.sections.map { ($0.id, $0.name) }) }
    /// The first reason a limit cannot go yet: a panel open with nothing ticked, for someone not yet shared with.
    private var scopeProblem: String? {
        for row in rows where row.isPending && wantsSections.contains(row.id) {
            if let p = ShareScopeRules.problem(role: row.role, scope: scopes[row.id], wantsSections: true) { return p }
        }
        return nil
    }
    private var pending: Int { draft.filter { d in !input.existing.contains { $0.email.caseInsensitiveCompare(d.email) == .orderedSame } }.count }
    private var uploading: Bool { if case .uploading = input.phase { return true }; return false }
    private var step: ShareConnectRules.Step { ShareConnectRules.step(readiness: input.readiness, signingIn: input.signingIn) }
    private var reason: String? {
        if let r = ShareConnectRules.stepReason(step) { return r }
        return ShareModalRules.shareReason(readiness: input.readiness, pending: pending, typed: field, anotherJob: input.anotherJob, ownJobRunning: uploading,
                                    scopeProblem: scopeProblem)
    }
    private var isShared: Bool { if case .shared = input.phase { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if input.readiness != .ready {
                        ShareMissingPanel(readiness: input.readiness, signingIn: input.signingIn,
                                          action: {
                                              if !draft.isEmpty { waiting = (draft, note, ShareOptions(includeChat: includeChat, includeQuestions: includeQuestions), scopes) }
                                              if input.readiness == .signedOut { actions.signIn() } else { actions.connect() }
                                          })
                    }
                    people.zIndex(1)   // the suggestion list opens over the note below
                    noteField
                    included
                    stored
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: Self.width)
        .frame(minHeight: 360, maxHeight: 640)
        .background(ShareInk.surface)
        .onAppear { applyIncoming() }
        .onChange(of: input.tickSection) { applyIncoming() }
        .onChange(of: input.readiness) { _, r in
            // The sign-in or the connection came through: the share that waited goes ahead, with the people that were typed.
            if let w = waiting, ShareConnectRules.shouldResume(waiting: true, readiness: r) {
                waiting = nil
                actions.share(w.people, w.note, w.options, w.scopes)
            }
        }
        .onChange(of: input.existingScopes) { applyIncoming() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Share \(input.title)")
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 14) {
            SessionThumbnail(image: input.image, kind: .recording, radius: 8, symbol: input.kindSymbol)
                .frame(width: 96)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Share").font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(ShareInk.body).textCase(.uppercase)
                Text(input.title).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                Text(ShareModalRules.headerLine(length: input.length)).font(.system(size: 12)).foregroundStyle(ShareInk.body)
            }
            Spacer(minLength: 0)
            Button(action: actions.close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(ShareInk.body)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .help("Close (Esc)")
                .accessibilityLabel("Close")
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    // MARK: people

    private var people: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShareSectionLabel(text: "People")
            HStack(spacing: 8) {
                PeopleField(text: $field, exclude: rows.map(\.email), ownEmail: input.ownEmail,
                            placeholder: "Add an email address", label: "Email address to share with", size: 14, radius: 8,
                            fill: AnyShapeStyle(ShareInk.card), line: ShareInk.line, disabled: uploading, problem: message != nil,
                            autofocus: true, onPick: { field = $0; add() }, onSubmit: add, model: peopleModel ?? PeopleFieldModel())
                    .onChange(of: field) { message = nil }
                roleMenu(selection: $newRole)
                Button("Add", action: add)
                    .unavailable(because: ShareModalRules.canAdd(field) ? nil : "Type an email address first.")
                    .controlSize(.large)
            }
            .zIndex(1)   // the suggestion list opens over the people below
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Divider().padding(.leading, 52) }
                    personRow(row)
                }
                if rows.count <= 1 {
                    if !rows.isEmpty { Divider().padding(.leading, 52) }
                    Text("Nobody else yet. Add an email address above.")
                        .font(.system(size: 12)).foregroundStyle(ShareInk.body)
                        .padding(.horizontal, 12).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShareInk.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
        }
    }

    private func roleMenu(selection: Binding<ShareRole>, width: CGFloat? = 110) -> some View {
        Menu {
            ForEach(ShareRole.allCases, id: \.self) { r in
                Button { selection.wrappedValue = r } label: {
                    if selection.wrappedValue == r { Label(r.title, systemImage: "checkmark") } else { Text(r.title) }
                }
            }
        } label: {
            Text(selection.wrappedValue.title).font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .frame(minWidth: width, alignment: .trailing)
        .help(ShareModalRules.roleHelp)
        .accessibilityLabel("What they can do")
        .accessibilityValue(selection.wrappedValue.title)
    }

    private func personRow(_ row: SharePersonRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            personRowTop(row)
            if row.role == .viewer, !row.isHost, row.isPending || !input.sections.isEmpty || row.scope != nil { scopeBlock(row) }
            if askDrop == row.id {
                VStack(alignment: .leading, spacing: 6) {
                    Label(ShareScopeRules.changeToEditWarning, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Make Can edit") { askDrop = nil; scopes[row.id] = nil; wantsSections.remove(row.id); setRole(.editor, for: row, confirmed: true) }
                        Button("Keep Can view") { askDrop = nil }
                    }.controlSize(.small)
                }
                .padding(.leading, 40)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    /// Under a Can view person: what they see, and the picker when it is sections.
    @ViewBuilder private func scopeBlock(_ row: SharePersonRow) -> some View {
        let open = wantsSections.contains(row.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("What they see").font(.system(size: 11)).foregroundStyle(ShareInk.body)
                ShareScopeMenu(scope: scopes[row.id], wantsSections: open,
                               chooseWhole: { wantsSections.remove(row.id); scopes[row.id] = nil; if !row.isPending { actions.changeScope(row.email, nil) } },
                               chooseSections: { wantsSections.insert(row.id) })
                Spacer(minLength: 0)
            }
            if let line = ShareModalRules.scopeLine(row, names: sectionNames) {
                Text(line).font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.text).fixedSize(horizontal: false, vertical: true)
            }
            if open {
                ShareSectionPicker(sections: ShareScopeWords.choices(input.sections), scope: scopes[row.id] ?? SharePersonScope(sections: [], video: .part)) { next in
                    scopes[row.id] = next
                    if !row.isPending, !next.sections.isEmpty { actions.changeScope(row.email, next) }
                }
            }
        }
        .padding(.leading, 40)
    }

    private func personRowTop(_ row: SharePersonRow) -> some View {
        HStack(spacing: 10) {
            ShareAvatar(email: row.email)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.isHost ? "\(row.email) (you)" : row.email).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(ShareModalRules.subline(row)).font(.system(size: 11)).foregroundStyle(ShareInk.body)
                if let line = row.grantLine {
                    HStack(spacing: 6) {
                        Label(line, systemImage: row.grantIsProblem ? "exclamationmark.triangle.fill" : "clock")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 11))
                            .foregroundStyle(row.grantIsProblem ? Brand.netText : ShareInk.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(line)
                        if let title = row.grantAction { Button(title, action: actions.connect).controlSize(.mini) }
                    }
                }
                if let d = row.delivery {
                    HStack(spacing: 6) {
                        Label(d.text, systemImage: d.tone == .ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 11))
                            .foregroundStyle(d.tone == .ok ? ShareInk.body : Brand.netText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(d.text)
                        if let title = d.actionTitle {
                            Button(title) { deliveryAction(d.action) }.controlSize(.mini)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            if row.isHost {
                Text("Can edit").font(.system(size: 13)).foregroundStyle(ShareInk.body)
            } else {
                roleMenu(selection: Binding(get: { row.role }, set: { setRole($0, for: row) }), width: nil)
                Button { remove(row) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)) }
                    .buttonStyle(.plain).foregroundStyle(ShareInk.body)
                    .help("Remove \(row.email)")
                    .accessibilityLabel("Remove \(row.email)")
            }
        }
    }

    // MARK: the rest

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShareSectionLabel(text: "Note (optional)")
            TextField("Say what it is, or what you would like them to look at", text: $note, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(2...4)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ShareInk.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
                .accessibilityLabel("Note to the people")
                .allowsHitTesting(!uploading)
        }
    }

    private var included: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(input.includedLine ?? "Working out the size\u{2026}").font(.system(size: 12)).foregroundStyle(ShareInk.body)
                Toggle("Chat messages", isOn: $includeChat).help("The meeting chat saved beside the take.")
                Toggle("Audience questions, with names", isOn: $includeQuestions)
                    .help("Questions people sent in Stage mode, with the names they gave. Off unless you want them to have it.")
            }
            .padding(.top, 6)
        } label: {
            Text("What is included").font(.system(size: 13, weight: .medium))
        }
    }

    private var stored: some View {
        ShareCardBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: storedSymbol).font(.system(size: 16)).foregroundStyle(Brand.link).frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Where it\u{2019}s stored").font(.system(size: 11, weight: .semibold)).tracking(0.6).textCase(.uppercase).foregroundStyle(ShareInk.body)
                        Text(ShareModalRules.storedLine).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                phaseView
            }
        }
    }

    private var storedSymbol: String {
        switch input.phase {
        case .uploading: return "icloud.and.arrow.up"
        case .shared: return "icloud"
        default: return "icloud"
        }
    }

    @ViewBuilder private var phaseView: some View {
        switch input.phase {
        case .form: EmptyView()
        case .uploading(let f, let done, let total, let paused):
            VStack(alignment: .leading, spacing: 6) {
                if !input.inCloud {
                    Text(ShareConnectRules.uploadHeadline(inCloud: false, sharing: true)).font(.system(size: 12, weight: .semibold))
                    Text(ShareConnectRules.uploadFirstNote).font(.system(size: 11)).foregroundStyle(ShareInk.body)
                }
                ProgressView(value: f).progressViewStyle(.linear).tint(Brand.green)
                HStack {
                    Text(ShareModalRules.uploadLine(fraction: f, done: done, total: total, paused: paused))
                        .font(.system(size: 12)).foregroundStyle(ShareInk.body)
                    Spacer(minLength: 0)
                    Button("Cancel", action: actions.cancelUpload).controlSize(.small)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Uploading \(Int(f * 100)) percent")
        case .shared(let n):
            Label(ShareModalRules.sharedLine(people: n), systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(Brand.netText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: footer

    private var footer: some View {
        HStack(spacing: 10) {
            if let link = input.pageLink {
                Button {
                    actions.copyLink(link)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy link to the session page", systemImage: copied ? "checkmark" : "link")
                }
                .help("The page on the web where people you added can open it. They still need to sign in with their email.")
            }
            Spacer(minLength: 0)
            Button(isShared && pending == 0 ? "Done" : "Cancel", action: actions.close).keyboardShortcut(.cancelAction)
            Button(step == .share ? ShareModalRules.primaryTitle(phase: input.phase, pending: pending) : ShareConnectRules.primaryTitle(step, pending: pending), action: primary)
                .buttonStyle(.borderedProminent).tint(Brand.labelFill)
                .keyboardShortcut(.defaultAction)
                .unavailable(because: isShared && pending == 0 ? nil : reason, shortcut: .defaultAction)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    // MARK: actions

    private func deliveryAction(_ a: ShareConnectRules.DeliveryAction?) {
        switch a {
        case .allowMail: actions.allowMail()
        case .copyLink: if let link = input.pageLink { actions.copyLink(link) }
        case .tryAgain, nil: break
        }
    }

    private func primary() {
        if isShared && pending == 0 { actions.close(); return }
        // Something typed that is a valid address counts as added.
        if ShareModalRules.canAdd(field) { add() }
        guard !draft.isEmpty, message == nil else { return }
        let opts = ShareOptions(includeChat: includeChat, includeQuestions: includeQuestions)
        // What is missing is asked for here, with the people kept; the share goes ahead by itself when it is there (CM10).
        switch step {
        case .signIn: waiting = (draft, note, opts, scopes); actions.signIn()
        case .connect: waiting = (draft, note, opts, scopes); actions.connect()
        default: actions.share(draft, note, opts, scopes)
        }
    }

    private func add() {
        guard !field.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let have = rows.map(\.email)
        let r = ShareModalRules.enter(field, existing: have, ownEmail: input.ownEmail)
        for e in r.added {
            draft.append((e, newRole))
            if newRole == .viewer, let tick = input.tickSection, scopes[e.lowercased()] == nil {
                scopes[e.lowercased()] = SharePersonScope(sections: [tick]); wantsSections.insert(e.lowercased())
            }
        }
        field = r.leftover
        message = r.message
    }

    private func remove(_ row: SharePersonRow) {
        if row.isPending { draft.removeAll { $0.email.caseInsensitiveCompare(row.email) == .orderedSame } } else { actions.remove(row.email) }
    }

    private func setRole(_ role: ShareRole, for row: SharePersonRow, confirmed: Bool = false) {
        // A limit is for Can view only: changing a limited person to Can edit asks first, then drops it (SC12, SC21).
        if role == .editor, !confirmed, scopes[row.id] != nil { askDrop = row.id; return }
        if role == .editor { scopes[row.id] = nil; wantsSections.remove(row.id) }
        if row.isPending {
            if let i = draft.firstIndex(where: { $0.email.caseInsensitiveCompare(row.email) == .orderedSame }) { draft[i].role = role }
        } else { actions.changeRole(row.email, role) }
    }
}

// MARK: - Save to cloud asking for what it is missing

/// The small modal Save to cloud opens only when sign-in or WorkDrive is missing. It uploads by itself the moment both are there.
struct CloudSetupModalView: View {
    let title: String
    var image: NSImage?
    var kindSymbol = "play.rectangle"
    let readiness: ShareReadiness
    var signingIn = false
    var action: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                SessionThumbnail(image: image, kind: .recording, radius: 8, symbol: kindSymbol).frame(width: 80)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save to cloud").font(.system(size: 11, weight: .semibold)).tracking(0.6).textCase(.uppercase).foregroundStyle(ShareInk.body)
                    Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            ShareMissingPanel(readiness: readiness, signingIn: signingIn, action: action)
            Text("It uploads to your own WorkDrive as soon as this is done. Only you can open it.")
                .font(.system(size: 12)).foregroundStyle(ShareInk.body)
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(ShareInk.surface)
    }
}

// MARK: - Confirmations

/// Stop sharing, Delete everywhere, Remove from this Mac: one look, a solid card, the choices as full-width buttons.
struct ShareConfirmView: View {
    let spec: ShareConfirm
    var run: (String) -> Void = { _ in }
    var cancel: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: spec.symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(spec.choices.contains { $0.destructive } ? Color(nsColor: .systemRed) : Brand.link)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(spec.title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(spec.message).font(.system(size: 13)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 8) {
                ForEach(spec.choices) { c in
                    Button { run(c.id) } label: { Text(c.label).frame(maxWidth: .infinity) }
                        .controlSize(.large)
                        .modifier(ConfirmChoiceStyle(destructive: c.destructive, isDefault: !c.destructive && c.id == spec.choices.first?.id && spec.choices.count > 1))
                }
                // With nothing to choose, the one button is the answer: filled, and Return presses it too.
                if spec.choices.isEmpty {
                    Button(action: cancel) { Text(spec.cancel).frame(maxWidth: .infinity) }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent).tint(Brand.labelFill).keyboardShortcut(.defaultAction)
                        .onExitCommand(perform: cancel)
                } else {
                    Button(action: cancel) { Text(spec.cancel).frame(maxWidth: .infinity) }
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(22)
        .frame(width: 420)
        .background(ShareInk.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spec.title)
    }
}

private struct ConfirmChoiceStyle: ViewModifier {
    let destructive: Bool
    let isDefault: Bool

    func body(content: Content) -> some View {
        if destructive {
            content.foregroundStyle(Color(nsColor: .systemRed))
        } else if isDefault {
            content.buttonStyle(.borderedProminent).tint(Brand.labelFill).keyboardShortcut(.defaultAction)
        } else {
            content
        }
    }
}

extension View {
    /// Presents `spec` as a sheet while `isPresented` is true; `run` gets the chosen id.
    func shareConfirm(isPresented: Binding<Bool>, spec: @autoclosure @escaping () -> ShareConfirm, run: @escaping (String) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            ShareConfirmView(spec: spec(), run: { id in isPresented.wrappedValue = false; run(id) }, cancel: { isPresented.wrappedValue = false })
        }
    }
}

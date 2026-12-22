//
//  CrewInviteViews.swift
//  Greenroom
//
//  The invite sheet, the plan sheet and the Start offer (contract: .context/plans/crew-invites.md, Mac). Plain values in,
//  closures out, so the off-screen render draws the real thing (scripts/render/crew-invites.sh); the live side is
//  CrewInviteLive.swift. Words are `CrewInviteRules`. Tokens only: green text is `Brand.link`, amber `Brand.netText`, fills `Brand.buttonFill`.
//
import AppKit
import SwiftUI

typealias CrewInvite = CrewInviteRules.Invite
typealias CrewPlan = CrewInviteRules.Plan

// MARK: - Pieces

private struct InviteTextButton: View {
    let title: String
    var quiet = false
    var help: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: quiet ? .regular : .semibold))
                .foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.link))
        }
        .buttonStyle(.plain)
        .help(help ?? title)
    }
}

/// Who is invited, one row each: the address, the role and what happened, and the words that act.
struct CrewInviteList: View {
    let invites: [CrewInvite]
    let links: [String: String]
    var copiedID: String?
    let copy: (CrewInvite) -> Void
    let resend: (CrewInvite) -> Void
    let revoke: (CrewInvite) -> Void
    /// The words when the list is empty (the presenter list says its own).
    var emptyLine = CrewInviteRules.nobodyInvited
    /// A small label above the list ("Crew", "Presenters"); nil for none.
    var header: String?
    /// What the recording allows (the service's word) and the one click that shares it with a person who did not join; nil on screens with no such people.
    var recording: CrewInviteRules.Recording?
    var shareRecording: ((CrewInvite) -> Void)?
    @State private var confirming: String?
    @State private var sentAgain: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header {
                Text(header).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 2)
            }
            if invites.isEmpty {
                Text(emptyLine).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 6)
            }
            let pending = CrewInviteRules.pendingInvites(invites), missed = CrewInviteRules.missedInvites(invites)
            ForEach(Array(pending.enumerated()), id: \.element.id) { n, invite in
                if n > 0 { Divider().opacity(0.5) }
                row(invite).padding(.vertical, 8)
            }
            if !missed.isEmpty {
                Text(CrewInviteRules.missedHeader).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 2)
                ForEach(Array(missed.enumerated()), id: \.element.id) { n, invite in
                    if n > 0 { Divider().opacity(0.5) }
                    missedRow(invite).padding(.vertical, 8)
                }
            }
        }
    }

    /// A "Didn't join" row: muted, no Resend. Share recording (when allowed) and Remove.
    private func missedRow(_ i: CrewInvite) -> some View {
        HStack(alignment: .top, spacing: 10) {
            PersonAvatar(name: i.name, email: i.email, size: 28).opacity(0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.email).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(CrewInviteRules.roleTitle(i.role))
                    Text("\u{00B7}")
                    Text(CrewInviteRules.stateWords(i)).foregroundStyle(i.recordingShared ? AnyShapeStyle(Brand.link) : AnyShapeStyle(.secondary))
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            HStack(spacing: 12) {
                if CrewInviteRules.canShareRecording(i, recording), let shareRecording {
                    InviteTextButton(title: CrewInviteRules.shareRecordingTitle, help: "Gives \(i.email) access to the recording and emails them.") { shareRecording(i) }
                }
                InviteTextButton(title: CrewInviteRules.removeTitle, quiet: true, help: "Takes this person off the list.") { revoke(i) }
            }
        }
    }

    /// The same list with the recording's share wired in.
    func sharing(_ recording: CrewInviteRules.Recording?, _ share: @escaping (CrewInvite) -> Void) -> CrewInviteList {
        var c = self; c.recording = recording; c.shareRecording = share; return c
    }

    private func row(_ i: CrewInvite) -> some View {
        let hasLink = !(links[i.id] ?? i.link ?? "").isEmpty
        let wait = CrewInviteRules.resendWait(i, now: Date())
        return HStack(alignment: .top, spacing: 10) {
            PersonAvatar(name: i.name, email: i.email, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.email).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(CrewInviteRules.roleTitle(i.role)).foregroundStyle(.secondary)
                    Text("\u{00B7}").foregroundStyle(.secondary)
                    Text(CrewInviteRules.stateWords(i))
                        .foregroundStyle(CrewInviteRules.needsHandOver(i) ? AnyShapeStyle(Brand.netText) : i.state == "joined" ? AnyShapeStyle(Brand.link) : AnyShapeStyle(.secondary))
                }
                .font(.system(size: 11))
                if let line = CrewInviteRules.sentLine(i, now: Date()) {
                    Text(line).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                if CrewInviteRules.needsHandOver(i) && !hasLink {
                    Text(CrewInviteRules.linkGoneLine).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if confirming == i.id {
                HStack(spacing: 8) {
                    Text(CrewInviteRules.revokeAsk).font(.system(size: 12, weight: .semibold))
                    InviteTextButton(title: CrewInviteRules.revokeKeepTitle, quiet: true) { confirming = nil }
                    InviteTextButton(title: CrewInviteRules.revokeConfirmTitle, help: "Ends this invite. The link stops working.") { confirming = nil; revoke(i) }
                }
            } else {
                HStack(spacing: 12) {
                    if CrewInviteRules.canCopyLink(CrewInvite(id: i.id, email: i.email, role: i.role, state: i.state, mail: i.mail, link: links[i.id] ?? i.link, name: i.name)) {
                        InviteTextButton(title: copiedID == i.id ? CrewInviteRules.copiedTitle : CrewInviteRules.copyLinkTitle,
                                         help: "Copies this person\u{2019}s link, to send it yourself.") { copy(i) }
                    }
                    if CrewInviteRules.canResend(i) {
                        if sentAgain == i.id {
                            Text(CrewInviteRules.sentAgainTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.link)
                        } else {
                            InviteTextButton(title: CrewInviteRules.resendTitle, quiet: true,
                                             help: wait > 0 ? "Sent a moment ago. You can send it again in \(wait) seconds." : "Sends the email again with a new link. The old one stops working.") {
                                guard wait == 0 else { return }
                                sentAgain = i.id; resend(i)
                                Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if sentAgain == i.id { sentAgain = nil } }
                            }
                            .opacity(wait > 0 ? 0.45 : 1)
                        }
                    }
                    if CrewInviteRules.canShareRecording(i, recording), let shareRecording {   // a presenter who joined (S26)
                        InviteTextButton(title: CrewInviteRules.shareRecordingTitle, help: "Gives \(i.email) access to the recording and emails them.") { shareRecording(i) }
                    }
                    if CrewInviteRules.canRevoke(i) {
                        InviteTextButton(title: CrewInviteRules.revokeTitle, quiet: true,
                                         help: "Ends this invite. The link stops working.") { confirming = i.id }
                    }
                }
            }
        }
    }
}

/// The emails box, the role and Send, with the bad addresses named under the box.
struct CrewInviteComposer: View {
    /// Addresses already invited (not added twice).
    var existing: [String] = []
    var busy = false
    /// Why Send cannot be pressed for a reason outside the box (the plan has no title yet).
    var blockedReason: String?
    var sendTitle = CrewInviteRules.sendTitle
    /// Shown on the box at once (the render).
    @State var text: String
    /// The addresses already picked or typed in full (each is a chip in the box).
    @State var chips: [String]
    @State var role: String = CrewInviteRules.roleModerator
    /// The roles the picker offers (crew only, by default).
    var roles = CrewInviteRules.roles
    /// A role that is not chosen: no picker, every invite goes out as this one (the presenter invite).
    var fixedRole: String?
    /// The label over the box.
    var label = CrewInviteRules.emailsLabel
    var directory: PeopleDirectory?
    var peopleModel: PeopleFieldModel?
    let send: (_ emails: [String], _ role: String) -> Void
    /// Cancel beside Send (the invite sheet); nil leaves the button out.
    var cancel: (() -> Void)?

    init(existing: [String] = [], busy: Bool = false, blockedReason: String? = nil, sendTitle: String = CrewInviteRules.sendTitle, text: String = "",
         chips: [String] = [], role: String = CrewInviteRules.roleModerator, roles: [String] = CrewInviteRules.roles, fixedRole: String? = nil,
         label: String = CrewInviteRules.emailsLabel, directory: PeopleDirectory? = nil, peopleModel: PeopleFieldModel? = nil,
         cancel: (() -> Void)? = nil, send: @escaping ([String], String) -> Void) {
        self.cancel = cancel; self.roles = roles; self.fixedRole = fixedRole; self.label = label
        self.existing = existing; self.busy = busy; self.blockedReason = blockedReason; self.sendTitle = sendTitle; self.send = send
        self.directory = directory; self.peopleModel = peopleModel
        _text = State(initialValue: text); _chips = State(initialValue: chips); _role = State(initialValue: fixedRole ?? role)
    }

    var body: some View {
        let parsed = CrewInviteRules.parseEmails((chips + [text]).joined(separator: ", "), existing: existing)
        // A piece still being typed is not a mistake until it looks like an address ("ravi@").
        let typing = PeopleFieldRules.token(of: text, several: true)
        let bad = parsed.bad.filter { $0 != typing || typing.contains("@") }
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.system(size: 12, weight: .semibold))
            PeopleField(text: $text, chips: $chips, exclude: existing, placeholder: CrewInviteRules.emailsPlaceholder,
                        label: label,
                        onSubmit: { if parsed.good.count > 0, blockedReason == nil, !busy { send(parsed.good, fixedRole ?? role); chips = []; text = "" } },
                        directory: directory, model: peopleModel ?? PeopleFieldModel())
            if let bad = CrewInviteRules.badEmailsLine(bad) {
                Text(bad).font(.system(size: 11)).foregroundStyle(Brand.netText)
            } else {
                Text(CrewInviteRules.emailsHint).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if fixedRole == nil {
                HStack(spacing: 10) {
                    Text(CrewInviteRules.roleLabel).font(.system(size: 12, weight: .semibold))
                    Picker("", selection: $role) {
                        ForEach(roles, id: \.self) { Text(CrewInviteRules.roleTitle($0)).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: CGFloat(roles.count) * 97)
                    Spacer(minLength: 0)
                }
            }
            Text(CrewInviteRules.roleHelp(fixedRole ?? role)).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                if let cancel { Button(CrewInviteRules.cancelTitle, action: cancel).keyboardShortcut(.cancelAction) }
                Button(sendTitle) { send(parsed.good, fixedRole ?? role); chips = []; text = "" }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .unavailable(because: blockedReason ?? (busy ? "Sending\u{2026}" : parsed.good.isEmpty ? "Type an email address first." : nil))
            }
        }
        .zIndex(1)   // the suggestion list opens over what is below
    }
}

/// "Sign in to invite people", with the one button.
struct CrewSignedOutView: View {
    let signIn: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CrewInviteRules.signedOutLine).font(.system(size: 13, weight: .semibold))
            Text(CrewInviteRules.signedOutHelp).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(CrewInviteRules.signInTitle, action: signIn).buttonStyle(.borderedProminent).tint(Brand.buttonFill)
        }
    }
}

private struct SheetHeader: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 17, weight: .semibold))
            if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - The invite sheet (Stage console)

struct CrewInviteSheet: View {
    /// The plan's name under the title; nil for a session with no plan yet.
    var subtitle: String?
    let signedIn: Bool
    let invites: [CrewInvite]
    var links: [String: String] = [:]
    var problem: String?
    var notice: String?
    var busy = false
    var copiedID: String?
    var composerText = ""
    /// Only the render passes these (a fake directory, the list open); the app uses the account's.
    var directory: PeopleDirectory?
    var composerModel: PeopleFieldModel?
    var composerChips: [String] = []
    /// The presenter invite: the role is fixed (no picker), and the list is presenters only. Otherwise crew only.
    var forPresenter = false
    let send: ([String], String) -> Void
    let copy: (CrewInvite) -> Void
    let resend: (CrewInvite) -> Void
    let revoke: (CrewInvite) -> Void
    let signIn: () -> Void
    let done: () -> Void

    var body: some View {
        let all = self.invites
        let invites = forPresenter ? CrewInviteRules.presenterInvites(all) : CrewInviteRules.crewInvites(all)
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: forPresenter ? CrewInviteRules.presenterSheetTitle : CrewInviteRules.sheetTitle, subtitle: subtitle)
            if !signedIn {
                CrewSignedOutView(signIn: signIn)
            } else {
                // `existing` is every address on the plan, so nobody is added twice, whatever they were invited as.
                CrewInviteComposer(existing: all.map(\.email), busy: busy, sendTitle: forPresenter ? CrewInviteRules.presenterSendTitle : CrewInviteRules.sendTitle,
                                   text: composerText, chips: composerChips, role: forPresenter ? CrewInviteRules.rolePresenter : CrewInviteRules.roleModerator,
                                   fixedRole: forPresenter ? CrewInviteRules.rolePresenter : nil,
                                   label: forPresenter ? CrewInviteRules.presenterEmailsLabel : CrewInviteRules.emailsLabel,
                                   directory: directory, peopleModel: composerModel, cancel: done, send: send)
                if let notice { Text(notice).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Brand.netText) }
                CrewMailBanner(invites: invites, resend: resend)
                if !forPresenter, let cap = CrewInviteRules.capWords(invites) {
                    Text(cap).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                ScrollView { CrewInviteList(invites: invites, links: links, copiedID: copiedID, copy: copy, resend: resend, revoke: revoke,
                                            emptyLine: forPresenter ? CrewInviteRules.nobodyPresenterInvited : CrewInviteRules.nobodyInvited) }
                    .frame(maxHeight: 220)
            }
            if !signedIn { HStack { Spacer(); Button(CrewInviteRules.cancelTitle, action: done).keyboardShortcut(.cancelAction) } }
        }
        .padding(20)
        .frame(width: 460)
    }
}

// MARK: - The plan sheet

struct PlanSessionSheet: View {
    /// Set once the plan is saved: the sheet then shows who is invited.
    var saved: CrewPlan?
    let signedIn: Bool
    var links: [String: String] = [:]
    var problem: String?
    var notice: String?
    var busy = false
    var copiedID: String?
    /// Plans already made, newest first, with Cancel.
    var upcoming: [CrewPlan] = []
    var now = Date()
    @State var title: String
    @State var date: Date
    /// "You" hosts (blank), or the address of another person.
    @State var hostText: String
    @State var someoneElse: Bool
    var composerText = ""
    /// Only the render passes these (a fake directory, the list open); the app uses the account's.
    var directory: PeopleDirectory?
    var hostModel: PeopleFieldModel?
    var composerModel: PeopleFieldModel?
    var composerChips: [String] = []
    let save: (_ title: String, _ date: Date, _ host: String?, _ emails: [String], _ role: String) -> Void
    let invite: ([String], String) -> Void
    let copy: (CrewInvite) -> Void
    let resend: (CrewInvite) -> Void
    let revoke: (CrewInvite) -> Void
    let rename: (_ title: String, _ date: Date) -> Void
    let cancelPlan: (CrewPlan) -> Void
    let signIn: () -> Void
    let done: () -> Void
    /// Share the recording with a person who did not join (set with `.sharingRecording`); nothing happens until it is set.
    private(set) var shareRecording: (CrewInvite) -> Void = { _ in }
    func sharingRecording(_ f: @escaping (CrewInvite) -> Void) -> PlanSessionSheet { var c = self; c.shareRecording = f; return c }

    init(saved: CrewPlan? = nil, signedIn: Bool, links: [String: String] = [:], problem: String? = nil, notice: String? = nil, busy: Bool = false,
         copiedID: String? = nil, upcoming: [CrewPlan] = [], now: Date = Date(), title: String = "", date: Date? = nil, host: String = "", composerText: String = "",
         save: @escaping (String, Date, String?, [String], String) -> Void, invite: @escaping ([String], String) -> Void,
         copy: @escaping (CrewInvite) -> Void, resend: @escaping (CrewInvite) -> Void, revoke: @escaping (CrewInvite) -> Void,
         rename: @escaping (String, Date) -> Void = { _, _ in },
         cancelPlan: @escaping (CrewPlan) -> Void, signIn: @escaping () -> Void, done: @escaping () -> Void) {
        self.saved = saved; self.signedIn = signedIn; self.links = links; self.problem = problem; self.notice = notice; self.busy = busy
        self.copiedID = copiedID; self.upcoming = upcoming; self.now = now; self.composerText = composerText
        _title = State(initialValue: saved?.title ?? title); _date = State(initialValue: saved?.plannedAt ?? date ?? now.addingTimeInterval(24 * 3600))
        self.rename = rename
        _hostText = State(initialValue: host); _someoneElse = State(initialValue: !host.isEmpty)
        self.save = save; self.invite = invite; self.copy = copy; self.resend = resend; self.revoke = revoke
        self.cancelPlan = cancelPlan; self.signIn = signIn; self.done = done
    }

    @State private var cancelling: CrewPlan?

    var body: some View {
        sheet.confirmationDialog(cancelling.map { CrewInviteRules.cancelPlanConfirm($0) } ?? "",
                                 isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }), presenting: cancelling) { plan in
            Button(CrewInviteRules.cancelPlanTitle, role: .destructive) { cancelPlan(plan) }
            Button(CrewInviteRules.cancelPlanKeep, role: .cancel) {}
        } message: { _ in Text(CrewInviteRules.cancelPlanDetail) }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: CrewInviteRules.planTitle, subtitle: saved == nil ? CrewInviteRules.planHelp : nil)
            if !signedIn {
                CrewSignedOutView(signIn: signIn)
            } else if let saved {
                savedBody(saved)
            } else {
                newBody
            }
            HStack { Spacer(); Button(saved == nil ? "Cancel" : CrewInviteRules.doneTitle, action: done).keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var hostProblem: Bool { someoneElse && !CrewInviteRules.isEmail(hostText.trimmingCharacters(in: .whitespaces)) }

    /// Host: You (default), or another person by email.
    private var hostField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(CrewInviteRules.hostLabel).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Picker("", selection: $someoneElse) {
                    Text(CrewInviteRules.hostYou).tag(false)
                    Text(CrewInviteRules.hostSomeone).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                Spacer(minLength: 0)
            }
            if someoneElse {
                PeopleField(text: $hostText, placeholder: CrewInviteRules.hostPlaceholder, label: CrewInviteRules.hostLabel, directory: directory,
                            model: hostModel ?? PeopleFieldModel())
                Text(hostProblem && !hostText.isEmpty ? CrewInviteRules.hostBadLine : CrewInviteRules.hostHelp).font(.system(size: 11))
                    .foregroundStyle(hostProblem && !hostText.isEmpty ? AnyShapeStyle(Brand.netText) : AnyShapeStyle(.secondary))
            }
        }
    }

    private var newBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(CrewInviteRules.titleLabel).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                TextField(CrewInviteRules.titlePlaceholder, text: $title).textFieldStyle(.greenroom).accessibilityLabel(CrewInviteRules.titleLabel)
            }
            HStack(spacing: 10) {
                Text(CrewInviteRules.whenLabel).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                DatePicker("", selection: $date).labelsHidden()
                Spacer(minLength: 0)
            }
            hostField.zIndex(2)   // its suggestion list opens over the invite box below
            Divider()
            CrewInviteComposer(busy: busy, blockedReason: title.trimmingCharacters(in: .whitespaces).isEmpty ? CrewInviteRules.planNeedsTitle
                                 : hostProblem ? CrewInviteRules.hostBadLine : nil,
                               sendTitle: CrewInviteRules.savePlanTitle, text: composerText, chips: composerChips, roles: CrewInviteRules.planRoles,
                               directory: directory, peopleModel: composerModel) { emails, role in
                save(title, date, someoneElse ? hostText.trimmingCharacters(in: .whitespaces) : nil, emails, role)
            }
            if title.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(CrewInviteRules.planNeedsTitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Brand.netText) }
            if !upcoming.isEmpty {
                Divider()
                Text(CrewInviteRules.plannedHeader).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(upcoming.prefix(4)) { plan in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(plan.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(CrewInviteRules.dateLine(plan.plannedAt, now: now) + " \u{00B7} " + CrewInviteRules.invitedCount(plan)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        InviteTextButton(title: CrewInviteRules.cancelPlanTitle, quiet: true) { cancelling = plan }
                    }
                }
            }
        }
    }

    private func savedBody(_ plan: CrewPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if CrewInviteRules.canEdit(plan) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(CrewInviteRules.titlePlaceholder, text: $title).textFieldStyle(.greenroom).accessibilityLabel(CrewInviteRules.titleLabel)
                    HStack(spacing: 10) {
                        DatePicker("", selection: $date).labelsHidden()
                        Spacer(minLength: 0)
                        if title != plan.title || date != plan.plannedAt {
                            InviteTextButton(title: "Save changes") { rename(title, date) }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.title).font(.system(size: 14, weight: .semibold))
                    Text(CrewInviteRules.dateLine(plan.plannedAt, now: now)).font(.system(size: 12)).foregroundStyle(.secondary)
                    if let line = CrewInviteRules.hostingLine(plan) { Text(line).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            if let host = plan.host { Text("Host: \(host.shown)" + (CrewInviteRules.hostSeenLine(plan, now: now).map { " \u{00B7} " + $0 } ?? "")).font(.system(size: 12)).foregroundStyle(.secondary) }
            if let notice { Text(notice).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Brand.netText) }
            CrewMailBanner(invites: plan.invites, resend: resend)
            if let cap = CrewInviteRules.capWords(plan.invites) { Text(cap).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            let presenters = CrewInviteRules.presenterInvites(plan.invites)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    CrewInviteList(invites: CrewInviteRules.crewInvites(plan.invites), links: links, copiedID: copiedID, copy: copy, resend: resend, revoke: revoke,
                                   header: presenters.isEmpty ? nil : CrewInviteRules.crewHeader)
                        .sharing(plan.recording, shareRecording)
                    if !presenters.isEmpty {
                        CrewInviteList(invites: presenters, links: links, copiedID: copiedID, copy: copy, resend: resend, revoke: revoke,
                                       header: CrewInviteRules.presentersHeader)
                            .sharing(plan.recording, shareRecording)
                    }
                }
            }.frame(maxHeight: 200)
            if CrewInviteRules.canInvite(plan) {
                Divider()
                CrewInviteComposer(existing: plan.invites.map(\.email), busy: busy, text: composerText, chips: composerChips, roles: CrewInviteRules.planRoles,
                                   directory: directory, peopleModel: composerModel, send: invite)
            } else if plan.mode == CrewInviteRules.modeMeeting {
                Text(CrewInviteRules.meetingNoCrewLine).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - The Start offer

/// At Start: today's plans as "Start <title>", and "Without a plan". With one plan its row is the default.
struct CrewStartOffer: View {
    let plans: [CrewPlan]
    var now = Date()
    let choose: (CrewPlan?) -> Void
    let cancel: () -> Void

    var body: some View {
        let only = CrewInviteRules.preselected(plans)
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: CrewInviteRules.offerTitle)
            VStack(spacing: 8) {
                ForEach(plans) { plan in
                    OfferRow(title: CrewInviteRules.startPlanTitle(plan),
                             detail: CrewInviteRules.dateLine(plan.plannedAt, now: now) + " \u{00B7} " + (CrewInviteRules.hostingLine(plan) ?? CrewInviteRules.invitedCount(plan)),
                             help: CrewInviteRules.startPlanHelp, primary: plan.id == only) { choose(plan) }
                }
                OfferRow(title: CrewInviteRules.withoutPlanTitle, detail: nil, help: CrewInviteRules.withoutPlanHelp, primary: false) { choose(nil) }
            }
            HStack { Spacer(); Button("Cancel", action: cancel).keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 400)
    }

    private struct OfferRow: View {
        let title: String
        let detail: String?
        let help: String
        let primary: Bool
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).lineLimit(1)
                        if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(primary ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary)) }
                    }
                    Spacer(minLength: 0)
                    if primary { Image(systemName: "return").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.85)) }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(primary ? AnyShapeStyle(Brand.buttonFill) : AnyShapeStyle(.quinary)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(primary ? 0 : 0.6), lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .modifier(DefaultKey(on: primary))
            .help(help)
        }
    }

    private struct DefaultKey: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.keyboardShortcut(.defaultAction) } else { content } }
    }
}

// MARK: - The console card's lines

/// Under the Invite button: who is invited to this live session, "Ravi · joined". At most four, then "and 2 more".
struct CrewInviteeLines: View {
    let invites: [CrewInvite]
    /// The presenter card's list (presenter invites); otherwise the crew's.
    var presenters = false
    var body: some View {
        let shown = CrewInviteRules.active(presenters ? CrewInviteRules.presenterInvites(invites) : CrewInviteRules.crewInvites(invites))
        VStack(alignment: .leading, spacing: 3) {
            ForEach(shown.prefix(4)) { i in
                Text(CrewInviteRules.consoleLine(i)).font(.system(size: 11))
                    .foregroundStyle(i.state == "joined" ? AnyShapeStyle(Brand.link) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            if shown.count > 4 { Text("and \(shown.count - 4) more").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}

/// The Invite button row of the Co-hosts card, and the signed-out line.
struct CrewInviteButtonRow: View {
    let signedIn: Bool
    let invite: () -> Void
    let signIn: () -> Void
    /// The Presenter card's "Invite a presenter" instead of the Crew card's "Invite".
    var presenter = false
    var body: some View {
        HStack(spacing: 10) {
            if signedIn {
                Button(action: invite) { Label(presenter ? CrewInviteRules.presenterInviteTitle : CrewInviteRules.inviteTitle, systemImage: "person.badge.plus") }
                    .controlSize(.small).help(presenter ? CrewInviteRules.presenterInviteHelp : CrewInviteRules.inviteHelp)
            } else {
                Text(CrewInviteRules.signedOutLine).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                InviteTextButton(title: CrewInviteRules.signInTitle, help: CrewInviteRules.signedOutHelp, action: signIn)
            }
            if signedIn { Spacer(minLength: 0) }
        }
    }
}

func crewCopyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}


/// Under the invite form (I12): when the sender has no Mail permission, "Send from your own address?" with "Allow Zoho Mail" (or the plain
/// organisation line); once it is allowed, "Resend from my address" sends the invites that went another way again; and for invites that did
/// not go out, to copy the link.
struct CrewMailBanner: View {
    let invites: [CrewInvite]
    let resend: (CrewInvite) -> Void
    @ObservedObject private var share = ShareController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let notice = MailNotice.of(share.carrierStatus) {
                switch notice {
                case .ask:
                    HStack(spacing: 6) {
                        Text(notice.text).font(.system(size: 11)).foregroundStyle(.secondary)
                        InviteTextButton(title: MailNotice.allowTitle, help: "Opens Zoho in your browser to let Greenroom send invites from your own Zoho Mail.") { share.allowZohoMail() }
                    }
                case .blocked:
                    Text(notice.text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if MailNotice.isOn(share.carrierStatus), !CrewInviteRules.resendFromMine(invites).isEmpty {
                InviteTextButton(title: MailNotice.resendTitle, help: "Sends the invites that did not leave from your address again, with a new link each.") {
                    for i in CrewInviteRules.resendFromMine(invites) { resend(i) }
                }
            }
            if invites.contains(where: CrewInviteRules.needsHandOver) {
                Text(invites.contains(where: { $0.state == "pending" && $0.mail == "needs_mail" }) ? CrewInviteRules.copyLinkBanner : CrewInviteRules.mailNotSetUpBanner)
                    .font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await share.refreshConnection() }
    }
}

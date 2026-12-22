//
//  CrewUpcomingViews.swift
//  Greenroom
//
//  Planned sessions shown on their own (owner, 2026-12-20): Home's "Upcoming" card (next plans, a live countdown, who is invited and
//  how far they got, Start / Edit / Invite), the Sessions page's Upcoming group, and the live wrappers that feed them from
//  `CrewInviteClient.shared`. Plain values in, closures out, so the off-screen render draws the real views
//  (scripts/render/crew-invites.sh, mac-upcoming-*). The words are `PlanCountdown` and `CrewUpcomingRules`. Tokens only.
//
import SwiftUI

// MARK: - Pieces

/// The countdown in words, in the colour of what it means: green for soon, amber for late, quiet otherwise.
struct CountdownText: View {
    let plan: CrewPlan
    let now: Date
    var body: some View {
        let words = PlanCountdown.words(plannedAt: plan.plannedAt, now: now, state: plan.state)
        let late = PlanCountdown.isLate(plannedAt: plan.plannedAt, now: now, state: plan.state)
        let hot = PlanCountdown.isSoon(plannedAt: plan.plannedAt, now: now, state: plan.state) || plan.state == "live"
        Text(words).font(.system(size: 11, weight: hot || late ? .semibold : .regular))
            .foregroundStyle(late ? AnyShapeStyle(Brand.netText) : hot ? AnyShapeStyle(Brand.link) : AnyShapeStyle(.secondary))
    }
}

/// Invitees as small circles with an initial; a dot says how far each got (joined green, waiting grey, mail trouble amber).
struct InviteeAvatars: View {
    let invites: [CrewInvite]
    var body: some View {
        let shown = CrewInviteRules.active(invites)
        HStack(spacing: -1) {
            ForEach(shown.prefix(5)) { i in
                let initial = String((i.name ?? i.email).first.map { String($0) }?.uppercased() ?? "?")
                PersonAvatar(name: i.name, email: i.email, size: 22, letters: initial)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(dot(i)).frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                    }
                    .help(CrewInviteRules.consoleLine(i))
                    .accessibilityLabel(CrewInviteRules.consoleLine(i))
            }
            if shown.count > 5 { Text("+\(shown.count - 5)").font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 8) }
        }
    }
    private func dot(_ i: CrewInvite) -> AnyShapeStyle {
        i.state == "joined" ? AnyShapeStyle(Brand.green) : CrewInviteRules.needsHandOver(i) ? AnyShapeStyle(Brand.net) : AnyShapeStyle(Color.secondary.opacity(0.7))
    }
}

private struct UpcomingTextButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(.system(size: 12)).foregroundStyle(Brand.link) }.buttonStyle(.plain)
    }
}

// MARK: - A plan's row

/// One plan: title, the absolute date and the countdown, the invitees, and the buttons. A plan the account is only invited to has the
/// "Invited · Operator · Meera" line, and no Start.
struct UpcomingRow: View {
    let plan: CrewPlan
    let now: Date
    /// This account's address (who hosts is read against it).
    var me: String?
    var showsInvitees = true
    let start: () -> Void
    let edit: () -> Void
    let invite: () -> Void
    let openCrew: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plan.title.isEmpty ? "Untitled session" : plan.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(CrewInviteRules.tag(plan)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                }
                HStack(spacing: 6) {
                    // "Tomorrow, 9:56 AM" already is the date and time: said once.
                    if !PlanCountdown.words(plannedAt: plan.plannedAt, now: now, state: plan.state).hasPrefix("Tomorrow,") {
                        Text(CrewInviteRules.dateLine(plan.plannedAt, now: now)).font(.system(size: 11)).foregroundStyle(.secondary)
                        Text("\u{00B7}").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    CountdownText(plan: plan, now: now)
                }
                .lineLimit(1)
                if let line = CrewUpcomingRules.invitedLine(plan) ?? CrewInviteRules.hostingLine(plan) {
                    Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                } else if let line = CrewInviteRules.startsElsewhere(plan, me: me) ?? CrewInviteRules.hostLine(plan, me: me).map({ l in CrewInviteRules.hostSeenLine(plan, now: now).map { l + " \u{00B7} " + $0 } ?? l }) {
                    Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                } else if showsInvitees {
                    if plan.invites.isEmpty { Text(CrewInviteRules.invitedCount(plan)).font(.system(size: 11)).foregroundStyle(.secondary) }
                    else { InviteeAvatars(invites: plan.invites) }
                }
            }
            Spacer(minLength: 8)
            if CrewUpcomingRules.canOpenCrewPage(plan) {
                UpcomingTextButton(title: CrewUpcomingRules.openCrewPageTitle, action: openCrew)
            } else {
                HStack(spacing: 12) {
                    if CrewInviteRules.canEdit(plan) { UpcomingTextButton(title: CrewUpcomingRules.editTitle, action: edit) }
                    if CrewInviteRules.canInvite(plan) { UpcomingTextButton(title: CrewUpcomingRules.inviteTitle, action: invite) }
                    if CrewUpcomingRules.canStart(plan, me: me) {
                        Button(CrewUpcomingRules.startTitle, action: start).buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.small)
                    }
                }
            }
        }
        .frame(height: CrewUpcomingRules.rowHeight)
    }
}

// MARK: - Home's card

struct UpcomingCard: View {
    let plans: [CrewPlan]
    var me: String?
    /// Fixed for the render; nil ticks every 30 seconds.
    var now: Date?
    let start: (CrewPlan) -> Void
    let edit: (CrewPlan) -> Void
    let invite: (CrewPlan) -> Void
    let openCrew: (CrewPlan) -> Void

    var body: some View {
        if let now { card(now) } else {
            TimelineView(.periodic(from: .now, by: 30)) { card($0.date) }
        }
    }

    private func card(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: CrewUpcomingRules.rowGap) {
            Text(CrewUpcomingRules.upcomingTitle).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary).frame(height: CrewUpcomingRules.headerHeight - CrewUpcomingRules.rowGap, alignment: .top)
            ForEach(plans.prefix(CrewUpcomingRules.maxOnHome)) { plan in
                UpcomingRow(plan: plan, now: now, me: me, start: { start(plan) }, edit: { edit(plan) }, invite: { invite(plan) }, openCrew: { openCrew(plan) })
            }
        }
        .padding(CrewUpcomingRules.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
    }
}

// MARK: - The Sessions page's group

/// At the top of the Sessions page: every upcoming plan (the missed ones too), the account's own and the ones it is invited to.
struct UpcomingGroup: View {
    let plans: [CrewPlan]
    var me: String?
    var now: Date?
    let start: (CrewPlan) -> Void
    let edit: (CrewPlan) -> Void
    let invite: (CrewPlan) -> Void
    let openCrew: (CrewPlan) -> Void

    var body: some View {
        if let now { group(now) } else {
            TimelineView(.periodic(from: .now, by: 30)) { group($0.date) }
        }
    }

    private func group(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(CrewUpcomingRules.upcomingTitle).font(.system(size: 13, weight: .semibold))
            VStack(spacing: 0) {
                ForEach(Array(plans.enumerated()), id: \.element.id) { n, plan in
                    if n > 0 { Divider().opacity(0.5) }
                    UpcomingRow(plan: plan, now: now, me: me, start: { start(plan) }, edit: { edit(plan) }, invite: { invite(plan) }, openCrew: { openCrew(plan) })
                        .padding(.horizontal, 12)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quinary.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

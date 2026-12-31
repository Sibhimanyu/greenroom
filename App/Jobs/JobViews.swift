//
//  JobViews.swift
//  Greenroom
//
//  The Activity lists (docs/specs/background-jobs.md): one row per job and the list of "Activity" plus "Recently finished".
//  The drawn pieces take plain values and closures, so scripts/render/jobs.sh draws the real thing; the live wrappers
//  are in JobLive.swift. Failure speaks in amber (Brand.netText), never red; no marker for what leaves the Mac (DESIGN.md 2026-12-18).
//
import SwiftUI

/// What a row's buttons do. A nil closure means the row does not offer that button.
struct JobRowActions {
    var pause: (() -> Void)?
    var resume: (() -> Void)?
    var cancel: (() -> Void)?
    var retry: (() -> Void)?
    var open: (() -> Void)?
    var reveal: (() -> Void)?
    var dismiss: (() -> Void)?
}

// MARK: - The toolbar button's label

struct ActivityButtonLabel: View {
    let look: ActivityButtonLook

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: look.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(look.failed ? Brand.net : Color.primary)
            if let words = look.words {
                Text(words).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, look.words == nil ? 0 : 4)
        .frame(minWidth: 20, minHeight: 20)
    }
}

// MARK: - A row

struct ActivityRowView: View {
    let item: JobItem
    var actions = JobRowActions()
    var now = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.state == .failed ? "exclamationmark.triangle.fill" : item.kind.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(item.state == .failed ? Brand.net : Color.secondary)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.isEmpty ? JobTextRules.headline(item) : item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(item.state == .failed ? Brand.netText : Color.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if item.state == .running || item.state == .paused || item.state == .queued {
                    ProgressView(value: item.state == .queued ? 0 : item.progress)
                        .progressViewStyle(.linear)
                        .tint(Brand.green)
                        .opacity(item.state == .paused ? 0.5 : 1)
                }
                buttons
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(JobTextRules.headline(item)), \(statusText)")
    }

    /// What it is doing, then how far: "Saving to the cloud \u{B7} 42% \u{B7} About 3 min left".
    private var statusText: String {
        JobTextRules.rowLine(item, now: now)
    }

    @ViewBuilder private var buttons: some View {
        switch item.state {
        case .done:
            HStack(spacing: 10) {
                if let open = actions.open { link("Open", open) }
                if let reveal = actions.reveal { link("Show in Finder", reveal) }
            }
        case .failed:
            HStack(spacing: 10) {
                if let retry = actions.retry { link("Try again", retry) }
                if let dismiss = actions.dismiss { link("Dismiss", dismiss) }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var trailing: some View {
        if item.isActive {
            HStack(spacing: 2) {
                if item.state == .paused, let resume = actions.resume {
                    iconButton("play.fill", "Resume", resume)
                } else if item.state == .running, let pause = actions.pause {
                    iconButton("pause.fill", "Pause", pause)
                }
                if let cancel = actions.cancel { iconButton("xmark", "Cancel", cancel) }
            }
        }
    }

    private func iconButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.text) }
            .buttonStyle(.plain)
    }
}

// MARK: - The list

/// "Activity" (running, paused, waiting, failed) then "Recently finished". Plain values in, closures out.
struct ActivityListView: View {
    var active: [JobItem]
    var finished: [JobItem]
    var actions: (JobItem) -> JobRowActions = { _ in JobRowActions() }
    var now = Date()
    /// The menu draws a few rows and says how many more; the toolbar's list draws all.
    var rowLimit: Int?

    var body: some View {
        let shown = rowLimit.map { Array(active.prefix($0)) } ?? active
        VStack(alignment: .leading, spacing: 0) {
            if !shown.isEmpty {
                header("Activity")
                ForEach(shown) { ActivityRowView(item: $0, actions: actions($0), now: now) }
                if let rowLimit, let more = JobActivityRules.moreLine(total: active.count), active.count > rowLimit {
                    Text(more).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 30).padding(.bottom, 4)
                }
            }
            if !finished.isEmpty {
                header("Recently finished")
                ForEach(finished) { ActivityRowView(item: $0, actions: actions($0), now: now) }
            }
            if shown.isEmpty && finished.isEmpty {
                Text("Nothing is running.").font(.system(size: 12)).foregroundStyle(.secondary).padding(12)
            }
        }
        .frame(width: 300, alignment: .leading)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

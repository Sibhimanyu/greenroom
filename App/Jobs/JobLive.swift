//
//  JobLive.swift
//  Greenroom
//
//  The Activity lists fed from `JobCenter`: the menu bar popout's section, what the toolbar button opens, and the
//  toolbar button itself. The drawing is JobViews.swift.
//
import SwiftUI

// MARK: - Live

@MainActor
func jobRowActions(_ job: JobItem, center: JobCenter, then: @escaping () -> Void = {}) -> JobRowActions {
    var a = JobRowActions()
    let id = job.id
    switch job.state {
    case .running:
        if job.canPause { a.pause = { center.pause(id) } }
        if job.canCancel { a.cancel = { center.cancel(id) } }
    case .paused:
        a.resume = { center.resume(id) }
        if job.canCancel { a.cancel = { center.cancel(id) } }
    case .queued:
        if job.canCancel { a.cancel = { center.cancel(id) } }
    case .failed:
        if job.canRetry { a.retry = { center.retry(id) } }
        a.dismiss = { center.dismiss(id) }
    case .done:
        if job.sessionPath != nil { a.open = { center.open(id); then() } }
        if job.outputPath != nil || job.sessionPath != nil { a.reveal = { center.reveal(id); then() } }
    }
    return a
}

/// The menu bar popout's Activity section: the live list at the top of the menu while anything runs.
struct ActivityMenuSection: View {
    @ObservedObject private var center = JobCenter.shared
    var close: () -> Void

    var body: some View {
        ActivityListView(active: center.activity, finished: center.recentlyFinished,
                         actions: { jobRowActions($0, center: center, then: close) }, now: Date(),
                         rowLimit: JobActivityRules.menuRows)
    }
}

/// What the toolbar button opens: the same list, every row.
struct ActivityPopoverContent: View {
    @ObservedObject private var center = JobCenter.shared
    var close: () -> Void = {}

    var body: some View {
        ActivityListView(active: center.activity, finished: center.recentlyFinished,
                         actions: { jobRowActions($0, center: center, then: close) }, now: Date())
            .padding(6)
    }
}

/// The small Activity indicator in the main window's toolbar: shown while anything runs or finished lately.
struct ActivityToolbarButton: View {
    @ObservedObject private var center = JobCenter.shared
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            ZStack {
                if let f = center.iconFraction {
                    Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.04, f)).stroke(Brand.green, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: center.activity.contains { $0.state == .failed } ? "exclamationmark.triangle" : "arrow.up.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .frame(width: 20, height: 20)
        }
        .help("Activity: uploads, saves and exports")
        .accessibilityLabel(JobActivityRules.iconDescription(center.items))
        .greenroomPopover(isPresented: $open) { ActivityPopoverContent(close: { open = false }) }
    }
}

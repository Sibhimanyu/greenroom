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

/// The Activity button in the main window's toolbar: "Uploading 69%" while anything runs, a tick once it is done. It is the
/// only progress on the page; nothing floats over the content.
struct ActivityToolbarButton: View {
    @ObservedObject private var center = JobCenter.shared
    @State private var open = false

    var body: some View {
        if let look = JobActivityRules.buttonLook(center.items) {
            Button { open.toggle() } label: { ActivityButtonLabel(look: look) }
                .help(look.words == nil ? "Recent uploads and exports" : "Uploads, downloads and exports. Click for details.")
                .accessibilityLabel(look.words.map { "Activity, \($0)" } ?? "Activity, all done")
                .greenroomPopover(isPresented: $open) { ActivityPopoverContent(close: { open = false }) }
        }
    }
}

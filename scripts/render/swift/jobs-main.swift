// Off-screen render of the Activity list (ActivityListView) with sample jobs, in a light and a dark plate.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

@MainActor func sampleJobs() -> (active: [JobItem], finished: [JobItem]) {
    let now = Date()
    var save = JobItem(id: "a", kind: .cloudUpload, title: "Quarterly review", state: .running, progress: 0.42)
    save.secondsLeft = 190; save.canPause = true
    var yt = JobItem(id: "b", kind: .youtube, title: "Team standup", state: .running, progress: 0.78)
    yt.secondsLeft = 35
    var wait = JobItem(id: "w", kind: .render, title: "Onboarding walkthrough", state: .queued)
    wait.detail = "Waiting for the other export"
    var bad = JobItem(id: "c", kind: .download, title: "Design crit", state: .failed)
    bad.detail = "No internet connection. It carries on when the Mac is back online."; bad.canRetry = true
    var d1 = JobItem(id: "d", kind: .render, title: "Customer call", state: .done, progress: 1)
    d1.finishedAt = now.addingTimeInterval(-300); d1.sessionPath = "/s"; d1.outputPath = "/x.mp4"
    var d2 = JobItem(id: "e", kind: .cloudUpload, title: "Sprint demo", state: .done, progress: 1)
    d2.finishedAt = now.addingTimeInterval(-3600 * 3); d2.sessionPath = "/s2"
    return ([save, yt, wait, bad], [d1, d2])
}

@MainActor func renderAll() {
    let (active, finished) = sampleJobs()
    for (dark, name) in [(false, "activity-light"), (true, "activity-dark")] {
        func actions(_ j: JobItem) -> JobRowActions {
            var a = JobRowActions()
            switch j.state {
            case .running: a.pause = j.canPause ? {} : nil; a.cancel = {}
            case .queued: a.cancel = {}
            case .failed: a.retry = {}; a.dismiss = {}
            case .done: a.open = {}; a.reveal = {}
            default: break
            }
            return a
        }
        let looks = [[active[0]], [active[1], active[2]], [active[0], { var r = active[2]; r.state = .running; r.progress = 0.3; return r }()], [active[3]], [finished[0]]]
        let buttons = HStack(spacing: 10) {
            ForEach(Array(looks.enumerated()), id: \.offset) { _, items in
                if let look = JobActivityRules.buttonLook(items) {
                    ActivityButtonLabel(look: look).padding(6).background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
        }
        let list = VStack(alignment: .leading, spacing: 12) { buttons; ActivityListView(active: active, finished: finished, actions: actions, now: Date()) }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(dark ? Color(white: 0.16) : Color(white: 0.97)))
            .padding(16)
            .background(dark ? Color(white: 0.08) : Color(white: 0.86))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: list)
        host.setFrameSize(host.fittingSize)
        let window = NSWindow(contentRect: CGRect(x: -4000, y: -4000, width: host.frame.width, height: host.frame.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderBack(nil); spin(0.5)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
        print("wrote \(name)")
        window.orderOut(nil)
    }
}
MainActor.assumeIsolated { renderAll() }

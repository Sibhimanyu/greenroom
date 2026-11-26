#if DEBUG
//
//  VideoProbe.swift
//  Greenroom (DEBUG only: never in a Release build)
//
//  The live video probe (docs/specs/video-subscriptions.md, Probe). The owner opens it
//  from the Debug menu in a meeting with one other person (a phone). It runs
//  VideoProbeScript against the real SDK, in its own visible window, and writes every
//  return code, every container callback and the drawing signal to
//  ~/Library/Logs/Greenroom-video.log, each line starting "VideoProbe".
//
//  The runner (VideoProbeRunner, pure, tested) decides what happens when; this file
//  only performs it. It makes its own elements and never touches the stage, the tiles
//  or the view windows; their delegate routing hands the probe's elements here first.
//
//  The drawing signal is read three ways per sample: the element's data type, its
//  layer tree (ZoomMeetingSDKClient.layerProbe) and, the one that counts, the pixels
//  of this window where the slot sits (ScreenCaptureKit screenshot, 8x8 luminance),
//  judged by ProbeDrawJudge. Zoom's getUserVideoSize is logged beside them.
//
import AppKit
import ScreenCaptureKit
import SwiftUI
import ZoomSDK

@MainActor
final class VideoProbe: ObservableObject {

    private(set) static var shared: VideoProbe?

    /// The Debug menu's "Video Probe…": one probe window per app run.
    static func open(client: ZoomMeetingSDKClient) {
        if shared == nil { shared = VideoProbe(client: client) }
        shared?.showWindow()
    }

    // MARK: Published, for the panel

    @Published private(set) var status: ProbeStatus = .ready
    @Published private(set) var scenarioLine = "Not started"
    @Published private(set) var caseLine = ""
    @Published private(set) var timeLine = ""
    @Published private(set) var otherPerson = "Looking for the other person"
    @Published private(set) var canStart = false
    @Published private(set) var slotFrames: [ProbeSlot: CGRect] = [:]

    // MARK: State

    private let client: ZoomMeetingSDKClient
    private var runner = VideoProbeRunner(scenarios: VideoProbeScript.scenarios)
    private var window: NSWindow?
    private let canvas = ProbeCanvasView(frame: NSRect(origin: .zero, size: ProbeLayout.canvas))
    private var timer: Timer?
    private var startedAt = Date()
    private var scenarioStartedAt = Date()
    private var remoteUserID: UInt32?
    private var lastRequestAt: Date?
    private var screenshotWindow: SCWindow?

    private final class Slot {
        let name: ProbeSlot
        let host: NSView
        var element: ZoomSDKNormalVideoElement?
        var size: ProbeSize
        var lastRequestAt: Date?
        var pixels: [ProbePixels] = []
        var events: [String] = []
        init(name: ProbeSlot, size: ProbeSize) {
            self.name = name
            self.size = size
            host = NSView(frame: .zero)
            host.wantsLayer = true
            host.layer?.borderWidth = 1
            host.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
    private var slots: [ProbeSlot: Slot] = [:]

    private init(client: ZoomMeetingSDKClient) {
        self.client = client
        refreshOtherPerson()
    }

    // MARK: Window

    private func showWindow() {
        if window == nil {
            let panel = VideoProbePanel(probe: self, canvas: canvas)
            let hosting = NSHostingView(rootView: panel)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: ProbeLayout.canvas.width + 20, height: ProbeLayout.canvas.height + 130),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Video probe (debug)"
            w.contentView = hosting
            w.isReleasedWhenClosed = false
            w.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { VideoProbe.shared?.windowClosing() }
            }
            window = w
        }
        // Opened from a menu the owner just used: ordered front, never made key by us.
        window?.orderFrontRegardless()
        refreshOtherPerson()
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated { VideoProbe.shared?.tick() }
            }
        }
    }

    private func windowClosing() {
        if status == .running || isWaiting { perform(runner.stop(at: Date())) }
        timer?.invalidate()
        timer = nil
        VideoProbe.shared = nil
    }

    var isWaiting: Bool { if case .waitingForOwner = status { return true } else { return false } }
    var prompt: String? { if case .waitingForOwner(let p) = status { return p } else { return nil } }

    // MARK: Buttons

    func start() {
        refreshOtherPerson()
        guard remoteUserID != nil else { return }
        runner = VideoProbeRunner(scenarios: VideoProbeScript.scenarios)
        startedAt = Date()
        log("START \(VideoProbeScript.scenarios.count) scenarios, about \(Int(VideoProbeScript.estimatedSeconds(VideoProbeScript.scenarios) / 60)) min."
            + " SDK \(Bundle(identifier: "us.zoom.ZoomSDK")?.infoDictionary?["CFBundleShortVersionString"] ?? "?")")
        perform(runner.start(at: startedAt))
    }

    func skip() { perform(runner.skip(at: Date())) }
    func stop() { perform(runner.stop(at: Date())) }
    func done() {
        log("owner pressed Done")
        perform(runner.ownerDone(at: Date()))
    }

    private func tick() {
        if status == .ready || status == .finished || status == .stopped { refreshOtherPerson() }
        perform(runner.tick(at: Date()))
        if status == .running || isWaiting {
            let remaining = remainingSeconds()
            timeLine = "\(Self.clock(Date().timeIntervalSince(startedAt))) elapsed, about \(Self.clock(remaining)) left"
        }
    }

    private func remainingSeconds() -> TimeInterval {
        let p = runner.progress
        let rest = Array(VideoProbeScript.scenarios.dropFirst(p.scenario))
        let current = VideoProbeScript.scenarios[max(0, p.scenario - 1)]
        let currentLeft = max(0, VideoProbeScript.estimatedSeconds([current]) - Date().timeIntervalSince(scenarioStartedAt))
        return currentLeft + VideoProbeScript.estimatedSeconds(rest)
    }

    private static func clock(_ s: TimeInterval) -> String {
        String(format: "%d:%02d", Int(s) / 60, Int(s) % 60)
    }

    // MARK: Performing what the runner says

    private func perform(_ commands: [ProbeCommand]) {
        for command in commands {
            switch command {
            case .begin(let id, let title):
                scenarioStartedAt = Date()
                let p = runner.progress
                scenarioLine = "Scenario \(p.scenario) of \(p.of): \(title)"
                caseLine = id
                log("BEGIN \(id) \"\(title)\" " + baseline())
            case .perform(let step, let label):
                caseLine = label
                run(step, label: label)
            case .sample(let names, let label):
                caseLine = label
                sample(names, label: label)
            case .verdict(let names, let label):
                verdict(names, label: label)
            case .releaseAll(let reason):
                log("RELEASE ALL (\(reason))")
                for name in slots.keys.sorted() { release(name, label: reason) }
            case .finished:
                log("FINISHED after \(Self.clock(Date().timeIntervalSince(startedAt)))")
                scenarioLine = "Finished. The results are in Greenroom-video.log (lines starting VideoProbe)."
            case .stopped:
                log("STOPPED after \(Self.clock(Date().timeIntervalSince(startedAt)))")
                scenarioLine = "Stopped. What ran is in Greenroom-video.log."
            }
        }
        status = runner.status
    }

    private func run(_ step: ProbeStep, label: String) {
        switch step {
        case .make(let name, let size): make(name, size: size, label: label)
        case .setUser(let name):
            guard let (slot, element) = live(name, label), let user = remoteUserID else { return }
            let gaps = noteRequest(slot)
            element.userid = user
            log("\(label) setUser slot=\(name) \(ZoomMeetingSDKClient.tag(element)) user=\(user) \(gaps) dataTypeAfter=\(element.getDataType().rawValue)")
        case .setResolution(let name, let tier):
            guard let (slot, element) = live(name, label) else { return }
            let gaps = noteRequest(slot)
            let rc = element.setResolution(Self.resolution(tier))
            log("\(label) setResolution(\(tier.rawValue)p) slot=\(name) \(ZoomMeetingSDKClient.tag(element)) rc=\(rc.rawValue) \(gaps)"
                + " dataType=\(element.getDataType().rawValue) \(viewFacts(slot))")
        case .resize(let name, let size):
            guard let (slot, element) = live(name, label) else { return }
            slot.size = size
            layoutSlots()
            let gaps = noteRequest(slot)
            let rc = element.resize(NSRect(x: 0, y: 0, width: size.width, height: size.height))
            element.getVideoView().frame = slot.host.bounds
            log("\(label) resize slot=\(name) \(ZoomMeetingSDKClient.tag(element)) to \(Int(size.width))x\(Int(size.height)) rc=\(rc.rawValue) \(gaps) \(viewFacts(slot))")
        case .subscribe(let name, let on):
            guard let (slot, element) = live(name, label) else { return }
            let gaps = noteRequest(slot)
            let before = element.getDataType().rawValue
            let rc = element.subscribeVideo(on)
            log("\(label) subscribeVideo(\(on ? "YES" : "NO")) slot=\(name) \(ZoomMeetingSDKClient.tag(element)) rc=\(rc.rawValue) \(gaps) dataTypeBefore=\(before)")
        case .show(let name):
            guard let (_, element) = live(name, label) else { return }
            let rc = element.showVideo(true)
            log("\(label) showVideo slot=\(name) \(ZoomMeetingSDKClient.tag(element)) rc=\(rc.rawValue)")
        case .release(let name):
            release(name, label: label)
        case .wait, .observe, .ask, .note:
            break
        }
    }

    private func live(_ name: ProbeSlot, _ label: String) -> (Slot, ZoomSDKNormalVideoElement)? {
        guard let slot = slots[name], let element = slot.element else {
            log("\(label) slot=\(name) has no element (made failed earlier); step skipped")
            return nil
        }
        return (slot, element)
    }

    private func make(_ name: ProbeSlot, size: ProbeSize, label: String) {
        guard let container = ZoomSDK.shared().getMeetingService()?.getVideoContainer() else {
            log("\(label) make slot=\(name) FAILED: no video container (not in a meeting?)")
            return
        }
        client.adopt(container: container)
        let slot = Slot(name: name, size: size)
        slots[name] = slot
        canvas.addSubview(slot.host)
        layoutSlots()
        var element = ZoomSDKNormalVideoElement(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        let rc = container.createNormalVideoElement(&element)
        guard rc == ZoomSDKError_Success else {
            log("\(label) make slot=\(name) createNormalVideoElement rc=\(rc.rawValue): FAILED")
            return
        }
        let view = element.getVideoView()
        view.frame = slot.host.bounds
        view.autoresizingMask = [.width, .height]
        slot.host.addSubview(view)
        slot.element = element
        log("\(label) make slot=\(name) \(ZoomMeetingSDKClient.tag(element)) rc=0 size=\(Int(size.width))x\(Int(size.height))pt"
            + " \(viewFacts(slot)) containerElements=\(container.getVideoElementList()?.count ?? -1)")
    }

    private func release(_ name: ProbeSlot, label: String) {
        guard let slot = slots.removeValue(forKey: name) else { return }
        if let element = slot.element {
            let gaps = noteRequest(slot)
            let unsub = element.subscribeVideo(false)
            let clean = (ZoomSDK.shared().getMeetingService()?.getVideoContainer()?.clean(element).rawValue).map { Int($0) } ?? -1
            element.getVideoView().removeFromSuperview()
            log("\(label) release slot=\(name) \(ZoomMeetingSDKClient.tag(element)) subscribeVideo(NO) rc=\(unsub.rawValue) clean rc=\(clean) \(gaps)")
        }
        slot.host.removeFromSuperview()
        layoutSlots()
    }

    private func layoutSlots() {
        let frames = ProbeLayout.frames(slots.mapValues(\.size))
        for (name, frame) in frames { slots[name]?.host.frame = frame }
        slotFrames = frames
    }

    /// The gaps before this request, on this element and app-wide. Our requests only:
    /// the probe asks the owner to close every other video surface first.
    private func noteRequest(_ slot: Slot) -> String {
        let now = Date()
        func gap(_ d: Date?) -> String { d.map { String(format: "%.2fs", now.timeIntervalSince($0)) } ?? "none" }
        let text = "sinceThisElement=\(gap(slot.lastRequestAt)) sinceAnyRequest=\(gap(lastRequestAt))"
        slot.lastRequestAt = now
        lastRequestAt = now
        return text
    }

    private func viewFacts(_ slot: Slot) -> String {
        let scale = window?.backingScaleFactor ?? 0
        let h = slot.host.bounds.height
        return "viewPt=\(Int(slot.host.bounds.width))x\(Int(h)) scale=\(scale) viewPx=\(Int(slot.host.bounds.width * scale))x\(Int(h * scale))"
            + " windowVisible=\(window?.isVisible == true) screen=\(window?.screen?.localizedName ?? "?")"
    }

    private static func resolution(_ tier: ProbeTier) -> ZoomSDKVideoRenderResolution {
        switch tier {
        case .p90: return ZoomSDKVideoRenderResolution_90p
        case .p180: return ZoomSDKVideoRenderResolution_180p
        case .p360: return ZoomSDKVideoRenderResolution_360p
        case .p720: return ZoomSDKVideoRenderResolution_720p
        case .p1080: return ZoomSDKVideoRenderResolution_1080p
        }
    }

    // MARK: The other person

    private func refreshOtherPerson() {
        let others = client.meetingRoster().filter { !$0.isMyself }
        if let first = others.first {
            remoteUserID = first.id
            otherPerson = "Other person: \(first.name), camera \(first.videoOn ? "on" : "off")"
                + (others.count > 1 ? " (\(others.count) people: the probe uses \(first.name))" : "")
        } else {
            remoteUserID = nil
            otherPerson = "No one else is in the meeting yet. Start needs one other person (a phone)."
        }
        canStart = remoteUserID != nil && (status == .ready || status == .finished || status == .stopped)
    }

    private func baseline() -> String {
        let service = ZoomSDK.shared().getMeetingService()
        let user = remoteUserID ?? 0
        let roster = client.meetingRoster()
        let entry = roster.first { $0.id == user }
        let size = service?.getUserVideoSize(user) ?? .zero
        let others = service?.getVideoContainer()?.getVideoElementList()?.count ?? -1
        return "user=\(user) videoOn=\(entry?.videoOn ?? false) people=\(roster.count) userVideoSize=\(Int(size.width))x\(Int(size.height))"
            + " containerElements=\(others) (the probe holds \(slots.count)) scale=\(window?.backingScaleFactor ?? 0)"
            + " screen=\(window?.screen?.localizedName ?? "?")"
    }

    // MARK: Callbacks (routed here by ZoomMeetingSDKClient's container delegate)

    /// True when the element is one of the probe's; the caller then does nothing else with it.
    func owns(_ element: ZoomSDKVideoElement) -> Bool { slot(for: element) != nil }

    private func slot(for element: ZoomSDKVideoElement) -> Slot? {
        slots.values.first { $0.element === element }
    }

    func noteRefusal(_ code: Int, element: ZoomSDKVideoElement) {
        guard let slot = slot(for: element) else { return }
        let since = slot.lastRequestAt.map { String(format: "%.2fs", Date().timeIntervalSince($0)) } ?? "?"
        slot.events.append("refused\(code)@\(since)")
        log("\(caseLine) CALLBACK onSubscribeUserFail code=\(code) slot=\(slot.name) \(ZoomMeetingSDKClient.tag(element))"
            + " sinceThisElementsLastRequest=\(since) dataType=\(element.getDataType().rawValue) \(ZoomMeetingSDKClient.layerProbe(element))")
    }

    func noteDataType(_ type: Int, element: ZoomSDKVideoElement) {
        guard let slot = slot(for: element) else { return }
        slot.events.append("dataType\(type)")
        log("\(caseLine) CALLBACK onRenderDataTypeChanged type=\(type) slot=\(slot.name) \(ZoomMeetingSDKClient.tag(element))")
    }

    func noteUserChanged(_ user: UInt32, element: ZoomSDKVideoElement) {
        guard let slot = slot(for: element) else { return }
        log("\(caseLine) CALLBACK onRenderUserChanged user=\(user) slot=\(slot.name) \(ZoomMeetingSDKClient.tag(element))")
    }

    /// Any user's video status and quality, from the action controller; logged only.
    func noteVideoStatus(_ status: Int, user: UInt32) {
        guard user == remoteUserID else { return }
        log("\(caseLine) CALLBACK onVideoStatusChange user=\(user) status=\(status)")
    }

    func noteVideoQuality(_ quality: Int, user: UInt32) {
        guard user == remoteUserID else { return }
        log("\(caseLine) CALLBACK onUserVideoQualityChanged user=\(user) quality=\(quality)")
    }

    // MARK: The drawing signal

    private func sample(_ names: Set<ProbeSlot>, label: String) {
        let size = ZoomSDK.shared().getMeetingService()?.getUserVideoSize(remoteUserID ?? 0) ?? .zero
        for name in names.sorted() {
            guard let slot = slots[name], let element = slot.element else { continue }
            log("\(label) sample slot=\(name) \(ZoomMeetingSDKClient.tag(element)) dataType=\(element.getDataType().rawValue)"
                + " userVideoSize=\(Int(size.width))x\(Int(size.height)) \(ZoomMeetingSDKClient.layerProbe(element))")
        }
        let targets = names.compactMap { name -> (ProbeSlot, CGRect)? in
            guard let slot = slots[name], slot.element != nil else { return nil }
            return (name, slot.host.convert(slot.host.bounds, to: nil))
        }
        Task { @MainActor in await self.capturePixels(targets, label: label) }
    }

    private func capturePixels(_ targets: [(ProbeSlot, CGRect)], label: String) async {
        guard let window, !targets.isEmpty else { return }
        do {
            if screenshotWindow == nil {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                screenshotWindow = content.windows.first { $0.windowID == CGWindowID(window.windowNumber) }
            }
            guard let scWindow = screenshotWindow else {
                log("\(label) pixels unavailable: the probe window is not on screen")
                return
            }
            let scale = window.backingScaleFactor
            let config = SCStreamConfiguration()
            config.width = Int(scWindow.frame.width * scale)
            config.height = Int(scWindow.frame.height * scale)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: scWindow), configuration: config)
            let frameHeight = window.frame.height
            for (name, rect) in targets {
                // Window coordinates (points, y up) to image pixels (y down), inset 10%
                // so the slot's outline is never read.
                let inset = rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
                let crop = CGRect(x: inset.minX * scale, y: (frameHeight - inset.maxY) * scale,
                                  width: inset.width * scale, height: inset.height * scale)
                guard let pixels = Self.lumas(of: image, in: crop), let slot = slots[name] else { continue }
                slot.pixels.append(pixels)
                log("\(label) pixels slot=\(name) mean=\(String(format: "%.1f", pixels.mean)) spread=\(String(format: "%.1f", pixels.spread))"
                    + (slot.pixels.count > 1 ? " moved=\(String(format: "%.2f", slot.pixels[slot.pixels.count - 2].difference(to: pixels)))" : ""))
            }
        } catch {
            screenshotWindow = nil
            log("\(label) pixels unavailable: \(error.localizedDescription)")
        }
    }

    /// The crop drawn into an 8x8 grey bitmap: 64 luminance values.
    private static func lumas(of image: CGImage, in crop: CGRect) -> ProbePixels? {
        guard let part = image.cropping(to: crop.integral) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 64)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 8,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(part, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        return drawn ? ProbePixels(lumas: bytes) : nil
    }

    private func verdict(_ names: Set<ProbeSlot>, label: String) {
        for name in names.sorted() {
            guard let slot = slots[name] else { continue }
            let judgement = ProbeDrawJudge.decide(slot.pixels)
            let type = slot.element.map { Int($0.getDataType().rawValue) } ?? -1
            log("\(label) VERDICT slot=\(name) drawing=\(judgement.rawValue) samples=\(slot.pixels.count)"
                + " dataType=\(type) events=[\(slot.events.joined(separator: ","))]")
            slot.pixels = []
            slot.events = []
        }
    }

    // MARK: Log

    private func log(_ message: String) {
        let t = String(format: "t=+%.3f", Date().timeIntervalSince(startedAt))
        ZoomMeetingSDKClient.videoLog("VideoProbe \(t) \(message)")
    }
}

/// The probe window's video area: y grows down, so ProbeLayout's frames read top-left first.
final class ProbeCanvasView: NSView {
    override var isFlipped: Bool { true }
}

/// The probe's controls above its video area.
struct VideoProbePanel: View {
    @ObservedObject var probe: VideoProbe
    let canvas: ProbeCanvasView

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(probe.scenarioLine).font(.headline)
                    Text([probe.caseLine, probe.timeLine].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(probe.otherPerson).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Start") { probe.start() }.disabled(!probe.canStart)
                Button("Skip") { probe.skip() }.disabled(!(probe.status == .running || probe.isWaiting))
                Button("Stop") { probe.stop() }.disabled(!(probe.status == .running || probe.isWaiting))
            }
            if let prompt = probe.prompt {
                HStack(spacing: 12) {
                    Image(systemName: "person.wave.2").font(.title2)
                    Text(prompt).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Done") { probe.done() }.keyboardShortcut(.defaultAction)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            ProbeCanvasHost(canvas: canvas)
                .frame(width: ProbeLayout.canvas.width, height: ProbeLayout.canvas.height)
                .background(Color.black.opacity(0.85))
        }
        .padding(10)
        .frame(width: ProbeLayout.canvas.width + 20, alignment: .topLeading)
    }
}

private struct ProbeCanvasHost: NSViewRepresentable {
    let canvas: ProbeCanvasView
    func makeNSView(context: Context) -> ProbeCanvasView { canvas }
    func updateNSView(_ nsView: ProbeCanvasView, context: Context) {}
}
#endif

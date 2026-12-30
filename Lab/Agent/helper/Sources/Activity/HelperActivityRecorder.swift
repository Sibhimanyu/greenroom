//
//  HelperActivityRecorder.swift
//
//  `activity.event` for one session (PROTOCOL.md 6.24): the app in front, what a tester's click landed on, and the
//  tester going quiet. It gets only the tester's own input (the event tap drops the control room's). The accessibility
//  tree is asked on a queue of its own, never on the event tap's thread. Rules in HelperActivityRules.
//
import CoreGraphics
import Foundation

struct ElementAnswer: Equatable {
    var app: FrontApp
    var element: ElementDescription
}

/// What the recorder needs from the Mac. `SyntheticActivityProbe` makes it all up.
protocol ActivityProbe: AnyObject {
    var ownPID: Int32 { get }
    /// Accessibility is already granted. Never asks for it.
    var canAsk: Bool { get }
    func frontApp() -> FrontApp?
    /// Called on any thread each time another app comes to the front; nil stops.
    func watchFrontApp(_ handler: ((FrontApp) -> Void)?)
    func snapshot() -> WindowSnapshot
    /// What is at this point (global), within `seconds`. Blocks; nil when nothing can be told.
    func element(at point: CGPoint, in snapshot: WindowSnapshot, seconds: Double) -> ElementAnswer?
}

final class ActivityRecorder {
    private struct Click {
        var point: CGPoint
        var hostSeconds: Double
        var before: WindowSnapshot
    }

    private let probe: ActivityProbe
    private let display: () -> CGRect
    private let webPID: () -> Int32?
    /// Greenroom Lab on This Mac: never an app the tester went to.
    private let leftOut: Int32?
    private let stamp: (Double) -> UInt64
    private let now: () -> Double
    private let emit: (HostActivity) -> Void
    private let q = DispatchQueue(label: "greenroom.lab.helper.activity", qos: .userInitiated)
    private let asking = DispatchQueue(label: "greenroom.lab.helper.activity.ask", qos: .userInitiated)
    private var running = false
    private var sentApp: FrontApp?
    private var idle: IdleTracker
    private var clicks = NewestWins<Click>()
    private var timer: DispatchSourceTimer?

    /// `stamp` maps host-clock seconds to the agent clock; `webPID` is the website test's Chrome, whose clicks are the page's.
    init(probe: ActivityProbe, display: @escaping () -> CGRect, webPID: @escaping () -> Int32?, stamp: @escaping (Double) -> UInt64,
         now: @escaping () -> Double, leftOut: Int32? = nil, idleAfter: Double = ActivityRules.idleSeconds, emit: @escaping (HostActivity) -> Void) {
        self.probe = probe
        self.display = display
        self.webPID = webPID
        self.leftOut = leftOut
        self.stamp = stamp
        self.now = now
        self.emit = emit
        idle = IdleTracker(now: now(), after: idleAfter)
    }

    /// `watchIdle`: false when the tester's input cannot be seen (no Input Monitoring), so quiet means nothing.
    func start(watchIdle: Bool) {
        q.async { [self] in
            running = true
            probe.watchFrontApp { [weak self] app in self?.q.async { self?.front(app) } }
            if let app = probe.frontApp() { front(app) }
            guard watchIdle else { return }
            let t = DispatchSource.makeTimerSource(queue: q)
            t.schedule(deadline: .now() + 0.25, repeating: 0.25)
            t.setEventHandler { [weak self] in
                guard let self, self.running, let since = self.idle.tick(now: self.now()) else { return }
                self.emit(HostActivity(t: self.stamp(since), kind: "idle", on: true))
            }
            t.resume()
            timer = t
        }
    }

    /// Nothing is emitted once this returns.
    func stop() {
        q.sync {
            running = false
            timer?.cancel(); timer = nil
            probe.watchFrontApp(nil)
        }
    }

    /// Any mouse or key of the tester's.
    func input(at hostSeconds: Double) {
        q.async { [self] in
            guard running, let ended = idle.input(at: hostSeconds) else { return }
            emit(HostActivity(t: stamp(ended), kind: "idle", on: false))
        }
    }

    /// A tester's click, 0 to 1 on the captured display.
    func click(x: Double, y: Double, hostSeconds: Double) {
        q.async { [self] in
            guard running, probe.canAsk else { return }
            let point = HelperInputRules.globalPoint(x: x, y: y, display: display())
            let before = probe.snapshot()
            // Never ask the test's Chrome: its clicks are the web recorder's.
            if let web = webPID(), before.window(at: point, excluding: probe.ownPID)?.pid == web { return }
            if let next = clicks.offer(Click(point: point, hostSeconds: hostSeconds, before: before)) { ask(next) }
        }
    }

    private func front(_ app: FrontApp) {
        guard running, app.pid != probe.ownPID, app.pid != leftOut, app.name != sentApp?.name || app.bundleID != sentApp?.bundleID else { return }
        sentApp = app
        emit(HostActivity(t: stamp(now()), kind: "app", app: app.name, id: app.bundleID))
    }

    private func ask(_ click: Click) {
        asking.async { [weak self, probe] in
            let started = ProcessInfo.processInfo.systemUptime
            let answer = probe.element(at: click.point, in: click.before, seconds: ActivityRules.askSeconds)
            let late = ProcessInfo.processInfo.systemUptime - started > ActivityRules.askSeconds
            self?.q.async { self?.answered(click, late ? nil : answer) }
        }
    }

    private func answered(_ click: Click, _ answer: ElementAnswer?) {
        defer { if let next = clicks.finished() { ask(next) } }
        guard running, let answer, answer.app.pid != probe.ownPID, answer.app.pid != leftOut, answer.app.pid != webPID(),
              !ActivityRules.changed(from: click.before, to: probe.snapshot(), at: click.point, app: answer.app.pid),
              let event = ActivityRules.element(t: stamp(click.hostSeconds), app: answer.app, element: answer.element, click: click.point, display: display())
        else { return }
        emit(event)
    }
}

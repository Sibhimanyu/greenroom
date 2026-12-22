//
//  LayerCostLog.swift
//  Greenroom
//
//  DEBUG only (Debug UI never ships): every 10 s while a take saves layers, one line saying what they cost.
//  Read it with
//      log stream --predicate 'category == "layers-cost"'
//  The compositor's tick p95 and the MP4's busy drops show whether the layers slowed the picture the meeting
//  sees; per layer: pictures written, repeated, dropped, how long a picture waited (queue p95), how much
//  the file grew, and the process's CPU. docs/specs/recording-layers.md R12.
//
#if DEBUG
import Foundation
import os

enum LayerCostLog {
    private static let logger = Logger(subsystem: "com.sibhimanyu.greenroom", category: "layers-cost")
    private static let lock = NSLock()
    private static var ticks: [Double] = []
    private static var active = false
    private static var timer: DispatchSourceTimer?

    /// Called by the compositor for every tick; free while no take saves layers.
    static func recordTick(_ seconds: Double) {
        lock.lock(); defer { lock.unlock() }
        if active, ticks.count < 2000 { ticks.append(seconds) }
    }

    static func start(layers: TakeLayers, mainDropped: @escaping () -> Int) {
        stop()
        var last = (screen: TakeLayers.LayerStats(), camera: TakeLayers.LayerStats(), bytes: Int64(0), cpu: cpuSeconds(),
                    wall: ProcessInfo.processInfo.systemUptime, dropped: 0, screenLat: 0, cameraLat: 0)
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "greenroom.layers.cost", qos: .utility))
        t.schedule(deadline: .now() + 10, repeating: 10)
        t.setEventHandler { [weak layers] in
            guard let layers else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let (screen, camera) = layers.stats()
            let bytes = layers.bytesOnDisk
            let cpu = cpuSeconds()
            let dropped = mainDropped()
            lock.lock(); let tickSamples = ticks; ticks = []; lock.unlock()
            func p95(_ values: ArraySlice<Double>) -> Double {
                guard !values.isEmpty else { return 0 }
                let sorted = values.sorted()
                return sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))] * 1000
            }
            func part(_ name: String, _ now: TakeLayers.LayerStats, _ before: TakeLayers.LayerStats, _ from: Int) -> String {
                "\(name) frames=\(now.frames - before.frames) repeats=\(now.repeated - before.repeated) "
                    + "drops=\(now.dropped - before.dropped) queueP95=\(String(format: "%.1f", p95(now.latencies.dropFirst(max(0, from - now.latencyBase))))) ms"
            }
            let line = "tickP95=\(String(format: "%.1f", p95(tickSamples[...]))) ms mainDroppedBusy=\(dropped - last.dropped) | "
                + part("screen", screen, last.screen, last.screenLat) + " | " + part("camera", camera, last.camera, last.cameraLat)
                // R148: the people and the share together (frames and drops since the take began).
                + " | others files=\(layers.meetingStats().count) frames=\(layers.meetingStats().reduce(0) { $0 + $1.frames }) drops=\(layers.meetingStats().reduce(0) { $0 + $1.dropped })"
                + " | growth=\(bytes - last.bytes) B cpu=\(String(format: "%.0f", (cpu - last.cpu) / max(now - last.wall, 0.001) * 100))%"
            logger.notice("\(line, privacy: .public)")
            last = (screen, camera, bytes, cpu, now, dropped, screen.latencyCount, camera.latencyCount)
        }
        lock.lock(); active = true; timer = t; ticks = []; lock.unlock()
        t.resume()
    }

    static func stop() {
        lock.lock(); active = false; let t = timer; timer = nil; ticks = []; lock.unlock()
        t?.cancel()
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(usage.ru_utime) + s(usage.ru_stime)
    }
}
#endif

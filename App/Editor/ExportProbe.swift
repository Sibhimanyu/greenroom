//
//  ExportProbe.swift
//  Greenroom
//
//  An opt-in stopwatch for the composed save (scripts/bench-export.sh sets `ExportProbe.shared`; the app never does, so every
//  call below is one nil check). Adds up the time the compositor spends in each step of a frame, so a slow save can be
//  priced step by step instead of guessed at.
//
import Foundation

final class ExportProbe: @unchecked Sendable {
    nonisolated(unsafe) static var shared: ExportProbe?

    private let lock = NSLock()
    private var seconds: [String: Double] = [:]
    private var counts: [String: Int] = [:]

    /// Runs `body`, adding its time under `name` when a probe is on.
    @inline(__always)
    static func time<T>(_ name: String, _ body: () -> T) -> T {
        guard let probe = shared else { return body() }
        let start = DispatchTime.now().uptimeNanoseconds
        let result = body()
        probe.add(name, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
        return result
    }

    func add(_ name: String, _ elapsed: Double) {
        lock.lock(); seconds[name, default: 0] += elapsed; counts[name, default: 0] += 1; lock.unlock()
    }

    func summary() -> String {
        lock.lock(); defer { lock.unlock() }
        return seconds.sorted { $0.value > $1.value }.map {
            String(format: "  probe %-26@ %8.2f s total  %7.2f ms a frame  (%d calls)", $0.key as NSString, $0.value,
                   $0.value / Double(max(1, counts[$0.key] ?? 1)) * 1000, counts[$0.key] ?? 0)
        }.joined(separator: "\n")
    }
}

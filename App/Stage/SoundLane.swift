//
//  SoundLane.swift
//  Greenroom
//
//  The screen's sound, handed on one buffer at a time on its own thread with a large stack (studio-recording R86).
//  Work runs in order, one item at a time. The stack overflows that led here were not the queue's fault: the sound
//  handler grew one wrapper per read in `LockedBox` (R103, fixed there). The lane stays as plain ordered sound work.
//  Foundation only.
//

import Foundation

final class SoundLane {
    private let condition = NSCondition()
    private var pending: [() -> Void] = []
    private var stopped = false
    /// How much may wait. ScreenCaptureKit delivers about 50-100 buffers a second and keeps a small pool of them: a handler
    /// that stalls must cost a gap in the sound, not a queue that grows without end or a pool the capture starves on.
    /// 400 is several seconds of sound (studio-recording R104.2).
    static let maxPending = 400
    private(set) var dropped = 0

    /// `stackSize` in bytes; the thread starts at once and waits for work.
    init(name: String, stackSize: Int = 8 << 20) {
        let thread = Thread { [condition] in
            // The thread holds the lane strongly only while it runs; `stop()` lets it end.
            self.run(condition)
        }
        thread.name = name
        thread.stackSize = stackSize
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Run `work` on the lane, after everything given before it. Dropped once the lane is stopped, or when `maxPending` are
    /// already waiting (the newest is the one lost).
    func async(_ work: @escaping () -> Void) {
        condition.lock()
        defer { condition.unlock() }
        guard !stopped else { return }
        guard pending.count < Self.maxPending else { dropped += 1; return }
        pending.append(work)
        condition.signal()
    }

    /// Ends the thread after the item running now; what is still waiting is dropped.
    func stop() {
        condition.lock()
        stopped = true
        pending.removeAll()
        condition.signal()
        condition.unlock()
    }

    private func run(_ condition: NSCondition) {
        while true {
            condition.lock()
            while pending.isEmpty && !stopped { condition.wait() }
            if stopped { condition.unlock(); return }
            let work = pending.removeFirst()
            condition.unlock()
            autoreleasepool { work() }
        }
    }
}

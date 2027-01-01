//
//  RoomStallWatch.swift
//  Greenroom Rooms
//
//  Says in the session log when the main thread was busy too long, and doing what. It times each turn of the main
//  run loop, from waking to sleeping again: two clock reads a turn and no timer of its own while all is well. A look
//  every two seconds from another queue catches a stall that never ends, which the run loop could not report.
//
//  A line says how much of the time the main thread was running (`working`): little of a long turn means it was
//  waiting (for another process, the disk or the processor), not doing our work. It also says how many long turns
//  were not written since the line before, so a steady ten seconds between lines is not read as a clock of ours.
//
//  Once a minute, when the app used much of a processor, one line also says which threads did (`CPU: …`): the
//  picture benches cannot see what Zoom's client and macOS's sound do inside our process. A pool thread's time is
//  said under the queues it was seen running, and an audio thread under who runs it (`RoomThreadSampler`).
//
//  The step is a `StaticString` or a name from our own code, so no name, code or word of anybody\u{2019}s can get in.
//

import Foundation

final class RoomStallWatch: @unchecked Sendable {   // lock-guarded
    static let over: TimeInterval = 0.25
    static let quiet: TimeInterval = 10
    static let stuck: TimeInterval = 5

    private let lock = NSLock()
    private var now: () -> TimeInterval
    /// The running time of the thread the loop is on, or nil where it is not counted.
    private let cpu: (() -> TimeInterval)?
    private var ranFrom: TimeInterval = 0
    private var unsaid = 0
    private var log: (String) -> Void = { _ in }
    private var busyFrom: TimeInterval?
    private var saidAt = -TimeInterval.infinity
    private var saidStuck = false
    private var step = "starting"
    /// When `step` began: a line about a much later turn says how long ago that was.
    private var stepFrom: TimeInterval?
    /// The thread the loop is on, and the look at its stack that is running.
    private var loopThread: thread_t = 0
    private var close: DispatchSourceTimer?
    private var observers: [CFRunLoopObserver] = []
    private var timer: DispatchSourceTimer?
    /// The look's queue only.
    private var threads = RoomThreadCost()
    /// Looks at the running threads\u{2019} queues, only while the app is busy.
    private let sampler = RoomThreadSampler()
    private var energyLog: RoomEnergyLog?
    /// Ticked by the look, so the energy lines need no timer of their own.
    var energy: RoomEnergyLog? {
        get { lock.lock(); defer { lock.unlock() }; return energyLog }
        set { lock.lock(); energyLog = newValue; lock.unlock() }
    }

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, cpu: (() -> TimeInterval)? = nil) {
        self.now = now
        self.cpu = cpu
    }

    /// The calling thread\u{2019}s running time.
    static func threadSeconds() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    deinit { stop() }

    /// The last thing begun. Fixed words only.
    func doing(_ name: String) {
        lock.lock(); step = name; stepFrom = now(); lock.unlock()
    }

    /// For a few seconds (from a press that has stalled before), a turn still going after `after` has the main
    /// thread\u{2019}s stack written down, a few times at most: a line that only says "waiting" cannot say on what.
    func lookClosely(for seconds: TimeInterval = 5, after: TimeInterval = 0.15) {
        lock.lock(); defer { lock.unlock() }
        guard loopThread != 0 else { return }
        close?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        let until = now() + seconds
        var seen: TimeInterval = 0
        var left = 3
        timer.schedule(deadline: .now() + after / 3, repeating: after / 3)
        timer.setEventHandler { [weak self, weak timer] in
            guard let self else { timer?.cancel(); return }
            self.lock.lock()
            let (from, at, thread, step, log) = (self.busyFrom, self.now(), self.loopThread, self.step, self.log)
            self.lock.unlock()
            if let from, from != seen, at - from > after {
                seen = from
                left -= 1
                let stack = RoomThreadStack.of(thread)
                log("Stall stack, \(Int(((at - from) * 1000).rounded())) ms into a turn, doing \(step): \(stack)")
            }
            if at > until || left == 0 { timer?.cancel() }
        }
        close = timer
        timer.resume()
    }

    /// Watches the main run loop.
    func start(log: @escaping (String) -> Void) {
        guard observers.isEmpty else { return }
        lock.lock(); self.log = log; loopThread = pthread_mach_thread_np(pthread_self()); lock.unlock()
        // First to hear the loop wake, and last to hear it go to sleep, so the drawing done on the way is counted.
        let first = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeTimers.rawValue
        let last = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        for (activities, order, goesOn) in [(first, CFIndex.min, true), (last, CFIndex.max, false)] {
            guard let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, order, { [weak self] _, _ in
                self?.turned(busy: goesOn)
            }) else { continue }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }
        let look = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        look.schedule(deadline: .now() + 2, repeating: 2, leeway: .seconds(1))
        look.setEventHandler { [weak self] in self?.look() }
        look.resume()
        timer = look
    }

    func stop() {
        observers.forEach(CFRunLoopObserverInvalidate)
        observers = []
        timer?.cancel()
        timer = nil
        sampler.stop()
        lock.lock(); close?.cancel(); close = nil; lock.unlock()
    }

    /// The loop went round: what it was busy with until now is over. `busy`: it goes straight on to more.
    func turned(busy: Bool) {
        lock.lock()
        let at = now()
        let took = busyFrom.map { at - $0 } ?? 0
        let ran = cpu?()
        let working = ran.map { $0 - ranFrom }
        busyFrom = busy ? at : nil
        ranFrom = ran ?? 0
        saidStuck = false
        let long = took > Self.over
        let say = long && at - saidAt >= Self.quiet
        var line = ""
        if say {
            saidAt = at
            line = Self.line(took, step, stillGoing: false, working: working, unsaid: unsaid,
                             // A page is where one is, not something begun.
                             ago: step.hasPrefix("page ") ? nil : stepFrom.map { at - took - $0 })
            unsaid = 0
        } else if long {
            unsaid += 1
        }
        let log = self.log
        lock.unlock()
        if say { log(line) }
    }

    /// From another queue: a turn that has not ended is said once.
    func look() {
        lock.lock()
        let took = busyFrom.map { now() - $0 } ?? 0
        let say = took > Self.stuck && !saidStuck
        if say { saidStuck = true }
        let (line, log) = (Self.line(took, step, stillGoing: true), self.log)
        lock.unlock()
        if say { log(line) }
        lock.lock(); let at = now(); lock.unlock()
        sampler.follow(at: at)
        if let cost = threads.line(at: at, read: RoomThreadCost.read, queues: sampler.take) { log(cost) }
        if let drawn = RoomPictureCount.shared.line(at: at) { log(drawn) }
        energy?.tick()
    }

    private static func line(_ took: TimeInterval, _ step: String, stillGoing: Bool, working: TimeInterval? = nil,
                             unsaid: Int = 0, ago: TimeInterval? = nil) -> String {
        let ms = { (s: TimeInterval) in Int((s * 1000).rounded()) }
        return "Stall: main thread \(ms(took)) ms\(stillGoing ? " so far" : "")\(working.map { " (working \(ms($0)) ms)" } ?? ""), "
            + "doing \(step)\(ago.map { $0 >= 10 ? ", begun \(Int($0)) s before" : "" } ?? "")\(unsaid > 0 ? " (\(unsaid) more not written before it)" : "")"
    }
}

/// Another thread\u{2019}s call stack, as image and symbol names: code names only.
enum RoomThreadStack {
    static func of(_ thread: thread_t, frames most: Int = 40) -> String {
        #if arch(arm64)
        // All room is made before the thread is held: it may hold the allocator\u{2019}s lock.
        var found = [UInt](repeating: 0, count: most)
        var count = 0
        var state = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        guard thread_suspend(thread) == KERN_SUCCESS else { return "not read" }
        let got = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                thread_get_state(thread, ARM_THREAD_STATE64, $0, &size)
            }
        }
        if got == KERN_SUCCESS {
            // The high bits of a return address are its signature.
            let address: (UInt64) -> UInt = { UInt($0 & 0x0000_7FFF_FFFF_FFFF) }
            found.withUnsafeMutableBufferPointer { out in
                out[0] = address(state.__pc)
                out[1] = address(state.__lr)
                count = 2
                var frame = address(state.__fp)
                var pair: (UInt64, UInt64) = (0, 0)
                while count < out.count, frame != 0 {
                    var read: vm_size_t = 0
                    let ok = withUnsafeMutablePointer(to: &pair) {
                        vm_read_overwrite(mach_task_self_, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: $0)), &read)
                    }
                    guard ok == KERN_SUCCESS, pair.1 != 0 else { break }
                    out[count] = address(pair.1)
                    count += 1
                    let next = address(pair.0)
                    guard next > frame else { break }
                    frame = next
                }
            }
        }
        thread_resume(thread)
        return found.prefix(count).map { address -> String in
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let file = info.dli_fname else { return "?" }
            let image = String(cString: file).split(separator: "/").last.map(String.init) ?? "?"
            guard let symbol = info.dli_sname, let start = info.dli_saddr else {
                return "\(image)+\(address - UInt(bitPattern: info.dli_fbase))"
            }
            return "\(image) \(String(cString: symbol))+\(address - UInt(bitPattern: start))"
        }.joined(separator: " < ")
        #else
        return "not read on this Mac"
        #endif
    }
}

/// Which threads used the processor since the last time it was looked at, by the names they were given.
struct RoomThreadCost {
    static let every: TimeInterval = 60
    /// Of one processor: under this there is nothing to explain.
    static let worthSaying = 0.3

    struct Used { var thread: UInt32; var name: String; var seconds: Double }

    private var last: [UInt32: Double] = [:]
    private var since: TimeInterval?

    /// Names a thread has from the libraries on its stack when it is one of a pool: it does a different job each time.
    static let pooled: Set<String> = ["system", "ours", "video coding", "sound", "vision", "graphics", "network", "web view"]

    /// `queues`: how often each thread was seen running each queue since the last line (`RoomQueueTally`).
    mutating func line(at now: TimeInterval, read: () -> [Used], queues: () -> [UInt32: [String: Int]] = { [:] }) -> String? {
        if let since, now - since < Self.every { return nil }
        let used = read()
        let seen = queues()
        let was = last, from = since
        last = Dictionary(used.map { ($0.thread, $0.seconds) }, uniquingKeysWith: { a, _ in a })
        since = now
        guard let from else { return nil }
        var named: [String: (Double, Int)] = [:]
        for one in used {
            let spent = max(0, one.seconds - (was[one.thread] ?? 0))
            // A pool thread\u{2019}s time, shared out by the samples of it; one never caught running keeps its name.
            var parts = [(one.name, 1)]
            if Self.pooled.contains(one.name), let hits = seen[one.thread], !hits.isEmpty { parts = hits.map { ($0.key, $0.value) } }
            let samples = parts.reduce(0) { $0 + $1.1 }
            for (name, hits) in parts {
                let (seconds, count) = named[name] ?? (0, 0)
                named[name] = (seconds + spent * Double(hits) / Double(samples), count + 1)
            }
        }
        let all = named.values.reduce(0) { $0 + $1.0 } / (now - from)
        guard all >= Self.worthSaying else { return nil }
        let percent = { (seconds: Double) in Int((seconds / (now - from) * 100).rounded()) }
        let top = named.filter { percent($0.value.0) >= 1 }.sorted { ($1.value.0, $0.key) < ($0.value.0, $1.key) }.prefix(10)
            .map { "\($0.key) \(percent($0.value.0))%\($0.value.1 > 1 ? " (\($0.value.1) threads)" : "")" }
        return "CPU: \(Int((all * 100).rounded()))% of one processor over \(Int((now - from).rounded())) s: " + top.joined(separator: ", ")
    }

    /// This process\u{2019}s threads. The first is the main one; a thread nobody named is called after the library that runs it.
    static func read() -> [Used] {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        return (0..<Int(count)).compactMap { index -> Used? in
            let thread = list[index]
            defer { mach_port_deallocate(mach_task_self_, thread) }
            var info = thread_extended_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<natural_t>.size)
            let got = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &size)
                }
            }
            guard got == KERN_SUCCESS else { return nil }
            let name = withUnsafeBytes(of: info.pth_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return Used(thread: thread, name: index == 0 ? "main" : name.isEmpty ? RoomThreadOwner.of(thread)
                            : RoomAudioOwner.isAudioThread(name) ? RoomAudioOwner.said(thread) : name,
                        seconds: Double(info.pth_user_time + info.pth_system_time) / 1e9)
        }
    }
}

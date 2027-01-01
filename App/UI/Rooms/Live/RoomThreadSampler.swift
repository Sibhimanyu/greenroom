//
//  RoomThreadSampler.swift
//  Greenroom Rooms
//
//  What the `CPU:` line needs that the minute\u{2019}s end cannot say: which queue a pool thread was running, and whose an
//  audio thread is. While the app is busy, the threads that are running just then are looked at about four times a
//  second: a queue\u{2019}s label, or an audio thread\u{2019}s stack. No thread is stopped, and everything of another thread is
//  read with `vm_read_overwrite`, so a queue that has just gone gives nothing, not a crash. Code names only.
//

import Foundation

/// A queue\u{2019}s label as it may be written down.
enum RoomQueueName {
    /// The code name at the front of a label: it ends at the first character no code name has (a space, a colon, a
    /// quote), and parts that are numbers of a device or a thing (an address, a UUID) are left out.
    static func clean(_ label: String) -> String? {
        let head = label.unicodeScalars.prefix { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._-".unicodeScalars.contains(scalar))
        }
        let parts = String(String.UnicodeScalarView(head)).split(separator: ".").filter { part in
            let bare = part.filter { $0 != "-" && $0 != "_" }
            return !(bare.count >= 6 && bare.allSatisfy(\.isHexDigit))
        }
        let name = String(parts.joined(separator: ".").prefix(60))
        return name.isEmpty ? nil : name
    }

    /// Where libdispatch keeps a queue\u{2019}s label; it says so itself, for tools that sample.
    private static let labelOffset: UInt64? = {
        struct Offsets { var version: UInt16; var label: UInt16 }
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "dispatch_queue_offsets") else { return nil }
        return UInt64(found.assumingMemoryBound(to: Offsets.self).pointee.label)
    }()

    /// The queue the thread is running now, nil when it is on none.
    static func of(_ thread: thread_act_t) -> String? {
        guard let offset = labelOffset else { return nil }
        var who = thread_identifier_info()
        var size = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / MemoryLayout<natural_t>.size)
        let got = withUnsafeMutablePointer(to: &who) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &size)
            }
        }
        var queue: UInt64 = 0, label: UInt64 = 0
        guard got == KERN_SUCCESS, read(who.dispatch_qaddr, into: &queue), queue != 0,
              read(queue + offset, into: &label), label != 0 else { return nil }
        // In eights, so a short label at the end of what may be read is still had.
        var bytes: [UInt8] = []
        while bytes.count < 96 {
            var next: UInt64 = 0
            guard read(label + UInt64(bytes.count), into: &next) else { break }
            let eight = withUnsafeBytes(of: next) { Array($0) }
            bytes += eight.prefix { $0 != 0 }
            if eight.contains(0) { break }
        }
        return clean(String(decoding: bytes, as: UTF8.self))
    }

    private static func read(_ address: UInt64, into value: inout UInt64) -> Bool {
        guard address != 0 else { return false }
        var count: vm_size_t = 0
        let ok = withUnsafeMutablePointer(to: &value) {
            vm_read_overwrite(mach_task_self_, vm_address_t(address), 8, vm_address_t(UInt(bitPattern: $0)), &count)
        }
        return ok == KERN_SUCCESS && count == 8
    }
}

/// Who runs an audio thread, from the libraries on its stack while it works.
enum RoomAudioOwner {
    static func isAudioThread(_ name: String) -> Bool { name.hasPrefix("com.apple.audio.IOThread") }

    /// Nil when the stack shows nobody: a thread waiting for its next turn.
    static func name(images: [String], main: String) -> String? {
        var found = Set<String>()
        for path in images {
            let file = (path as NSString).lastPathComponent
            if file == "WebRTC" { found.insert("WebRTC") }
            else if path == main || file.hasSuffix(".debug.dylib") { found.insert("ours") }
            else if !path.hasPrefix("/System/"), !path.hasPrefix("/usr/"),
                    path.contains("/Contents/Frameworks/") || path.contains("/Contents/PlugIns/") { found.insert("meeting client") }
            else if file.contains("VoiceProcess") || file.contains("VoiceIO") || file.contains("VPIO") { found.insert("echo cleaning") }
            else if file.hasPrefix("AVFCapture") || file.hasPrefix("CMCapture") { found.insert("plain microphone") }
            else if file.hasPrefix("AVFAudio") { found.insert("audio engine") }
        }
        // The one that says most first.
        return ["meeting client", "WebRTC", "echo cleaning", "plain microphone", "audio engine", "ours"].first(where: found.contains)
    }

    private static let lock = NSLock()
    /// By the thread\u{2019}s own number, for its life.
    private static var kept: [UInt64: String] = [:]

    private static func id(_ thread: thread_act_t) -> UInt64? {
        var who = thread_identifier_info()
        var size = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / MemoryLayout<natural_t>.size)
        let got = withUnsafeMutablePointer(to: &who) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &size)
            }
        }
        return got == KERN_SUCCESS ? who.thread_id : nil
    }

    /// A working audio thread\u{2019}s stack, until its owner has shown.
    static func look(_ thread: thread_act_t) {
        guard let id = id(thread) else { return }
        lock.lock(); let known = kept[id] != nil; lock.unlock()
        guard !known, let found = name(images: RoomThreadOwner.images(thread), main: Bundle.main.executablePath ?? "")
        else { return }
        lock.lock(); kept[id] = found; lock.unlock()
    }

    /// What the log calls it.
    static func said(_ thread: thread_act_t) -> String {
        let owner = id(thread).flatMap { id in lock.withLock { kept[id] } }
        return "audio IO, \(owner ?? "owner not seen")"
    }
}

/// How often each thread was seen running each queue.
struct RoomQueueTally {
    private var hits: [UInt32: [String: Int]] = [:]

    mutating func add(thread: UInt32, queue: String) { hits[thread, default: [:]][queue, default: 0] += 1 }

    mutating func take() -> [UInt32: [String: Int]] {
        defer { hits = [:] }
        return hits
    }
}

final class RoomThreadSampler: @unchecked Sendable {   // lock-guarded
    /// Not a round quarter second: work done in time with the pictures would be met at the same point each look.
    static let every = 0.237
    /// Of one processor: under this there will be no `CPU:` line to explain, so nothing is looked at.
    static let busyFrom = 0.3

    static func busy(cpu: Double, over seconds: Double) -> Bool { seconds > 0 && cpu / seconds >= busyFrom }

    private let lock = NSLock()
    private var tally = RoomQueueTally()
    private var timer: DispatchSourceTimer?
    private var lastLook: (at: TimeInterval, cpu: Double)?

    deinit { stop() }

    /// Told every few seconds (by the stall watch\u{2019}s look): the sampling runs only while the app is busy.
    func follow(at now: TimeInterval) {
        var used = rusage()
        getrusage(RUSAGE_SELF, &used)
        let seconds = { (t: timeval) in Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        let cpu = seconds(used.ru_utime) + seconds(used.ru_stime)
        lock.lock(); defer { lock.unlock() }
        let was = lastLook
        lastLook = (now, cpu)
        guard let was else { return }
        if !Self.busy(cpu: cpu - was.cpu, over: now - was.at) {
            timer?.cancel()
            timer = nil
        } else if timer == nil {
            let made = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            made.schedule(deadline: .now() + Self.every, repeating: Self.every, leeway: .milliseconds(20))
            made.setEventHandler { [weak self] in self?.sample() }
            made.resume()
            timer = made
        }
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        timer?.cancel()
        timer = nil
        lastLook = nil
    }

    func take() -> [UInt32: [String: Int]] { lock.withLock { tally.take() } }

    /// One look at the threads that are running.
    private func sample() {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        let me = pthread_mach_thread_np(pthread_self())
        for index in 0..<Int(count) {
            let thread = list[index]
            defer { mach_port_deallocate(mach_task_self_, thread) }
            // The first is the main one, which has its own name.
            guard index > 0, thread != me else { continue }
            var info = thread_extended_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<natural_t>.size)
            let got = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &size)
                }
            }
            guard got == KERN_SUCCESS, info.pth_run_state == TH_STATE_RUNNING else { continue }
            let name = withUnsafeBytes(of: info.pth_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if RoomAudioOwner.isAudioThread(name) {
                RoomAudioOwner.look(thread)
            } else if name.isEmpty, let queue = RoomQueueName.of(thread) {
                lock.withLock { tally.add(thread: thread, queue: queue) }
            }
        }
    }
}

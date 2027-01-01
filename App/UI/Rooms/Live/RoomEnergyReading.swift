//
//  RoomEnergyReading.swift
//  Greenroom Rooms
//
//  macOS\u{2019}s counters for this process and its helpers, and which library a thread nobody named belongs to.
//  Reading only: no extra rights, no thread is stopped.
//

import Foundation

enum RoomEnergyReading {
    static func sample() -> RoomEnergySample {
        var made = RoomEnergySample(app: use(getpid()) ?? RoomEnergyUse())
        for pid in helpers() {
            var name = [CChar](repeating: 0, count: 128)
            proc_name(pid, &name, UInt32(name.count))
            guard let one = use(pid) else { continue }
            let key = String(cString: name).replacingOccurrences(of: "com.apple.", with: "")
            var sum = made.helpers[key] ?? RoomEnergyUse()
            sum.cpu += one.cpu; sum.joules += one.joules; sum.wakeups += one.wakeups
            made.helpers[key] = sum
        }
        made.threads = RoomThreadCost.read()
        return made
    }

    static func use(_ pid: pid_t) -> RoomEnergyUse? {
        var info = rusage_info_v6()
        let got = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard got == 0 else { return nil }
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        let seconds = Double(base.numer) / Double(max(1, base.denom)) / 1e9
        return RoomEnergyUse(cpu: Double(info.ri_user_time + info.ri_system_time) * seconds,
                             joules: Double(info.ri_energy_nj) / 1e9,
                             wakeups: Double(info.ri_pkg_idle_wkups + info.ri_interrupt_wkups))
    }

    /// The processes macOS holds this app answerable for: its own helpers, and the web view\u{2019}s, which are not its children.
    private static func helpers() -> [pid_t] {
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        // Not in a public header; where it is gone, no helper is counted.
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return [] }
        let responsible = unsafeBitCast(found, to: Responsible.self)
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        let me = getpid()
        return pids.prefix(Int(max(0, count))).filter { $0 > 0 && $0 != me && responsible($0) == me }
    }
}

/// Whose a thread with no name is, from the libraries on its stack.
enum RoomThreadOwner {
    /// `images`: the files of the thread\u{2019}s frames, the newest first. `lasting`: true for a library\u{2019}s own thread, which
    /// stays its; a system worker thread does a different job each time.
    static func name(images: [String], main: String) -> (name: String, lasting: Bool) {
        for path in images.reversed() {
            let file = (path as NSString).lastPathComponent
            if path == main || file.hasSuffix(".debug.dylib") { return ("ours", false) }
            guard !path.hasPrefix("/usr/lib/"), !path.hasPrefix("/System/") else { continue }
            if ["WebRTC", "Sparkle", "Heresay"].contains(file) { return (file, true) }
            if path.contains("/Contents/Frameworks/") || path.contains("/Contents/PlugIns/") {
                return ("meeting client (\(file))", true)
            }
        }
        for path in images.reversed() {
            for (name, marks) in kinds where marks.contains(where: { path.contains($0) }) { return (name, false) }
        }
        return ("system", false)
    }

    private static let kinds: [(String, [String])] = [
        ("video coding", ["VideoToolbox", "VideoProcessing", "AppleVideoEncoder", "CoreMedia"]),
        ("sound", ["CoreAudio", "AudioToolbox", "libAudio"]),
        ("vision", ["/Vision.framework", "CoreML", "Espresso", "AppleNeuralEngine"]),
        ("graphics", ["Metal", "CoreImage", "QuartzCore"]),
        ("network", ["CFNetwork", "Network.framework"]),
        ("web view", ["WebKit", "JavaScriptCore"]),
    ]

    private static let lock = NSLock()
    private static var kept: [UInt64: String] = [:]

    static func of(_ thread: thread_act_t) -> String {
        lock.lock(); defer { lock.unlock() }
        // By the thread\u{2019}s own number: the handle of one that has gone is given to another.
        var who = thread_identifier_info()
        var size = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / MemoryLayout<natural_t>.size)
        let known = withUnsafeMutablePointer(to: &who) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &size)
            }
        } == KERN_SUCCESS
        if known, let name = kept[who.thread_id] { return name }
        let main = Bundle.main.executablePath ?? ""
        let found = name(images: images(thread), main: main)
        if known && found.lasting { kept[who.thread_id] = found.name }
        return found.name
    }

    /// The files of the thread\u{2019}s frames, the newest first.
    static func images(_ thread: thread_act_t) -> [String] {
        frames(thread).compactMap { address -> String? in
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: UInt(address)), &info) != 0, let file = info.dli_fname else { return nil }
            return String(cString: file)
        }
    }

    /// The thread\u{2019}s return addresses, read without stopping it: a stack that moves meanwhile only ends the walk early.
    static func frames(_ thread: thread_act_t) -> [UInt64] {
        #if arch(arm64)
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let got = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
                thread_get_state(thread, ARM_THREAD_STATE64, $0, &count)
            }
        }
        guard got == KERN_SUCCESS else { return [] }
        let mask: UInt64 = 0x0000_007f_ffff_ffff   // signed pointers keep their address in the low bits
        var addresses = [state.__pc & mask, state.__lr & mask]
        var frame = state.__fp & mask
        for _ in 0..<64 {
            var pair: (UInt64, UInt64) = (0, 0)
            var read = vm_size_t(0)
            let ok = withUnsafeMutablePointer(to: &pair) {
                vm_read_overwrite(mach_task_self_, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: $0)), &read)
            }
            guard ok == KERN_SUCCESS, read == 16 else { break }
            addresses.append(pair.1 & mask)
            let next = pair.0 & mask
            guard next > frame else { break }
            frame = next
        }
        return addresses.filter { $0 > 0 }
        #else
        return []
        #endif
    }
}

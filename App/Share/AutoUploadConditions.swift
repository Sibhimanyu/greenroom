//
//  AutoUploadConditions.swift
//  Greenroom
//
//  What the Mac is like right now, for the automatic upload (library-sync.md): on power or not, on Wi-Fi (or a cable) or not. The decision
//  is `LibrarySyncRules.autoUpload`; this only reads the machine.
//
import Foundation
import IOKit.ps
import Network

enum AutoUploadConditions {
    /// A desktop Mac has no battery, so it counts as on power.
    static var onPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else { return true }
        return type != kIOPSBatteryPowerValue
    }

    /// The battery's charge in percent; nil with no battery or when it cannot be read.
    static var batteryPercent: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return now * 100 / full
        }
        return nil
    }

    /// Wi-Fi or a cable, not a phone's hotspot or a cellular link (the path says "expensive").
    static func onWiFi() async -> Bool {
        await withCheckedContinuation { cont in
            let m = NWPathMonitor()
            let once = Once()
            m.pathUpdateHandler = { path in
                guard once.take() else { return }
                m.cancel()
                cont.resume(returning: path.status == .satisfied && !path.isExpensive && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)))
            }
            m.start(queue: DispatchQueue(label: "greenroom.autoupload.path"))
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }
}

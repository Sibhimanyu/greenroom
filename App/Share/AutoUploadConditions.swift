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

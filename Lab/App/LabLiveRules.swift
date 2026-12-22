//
//  LabLiveRules.swift
//
//  Live view from Devices (docs/specs/lab.md R47): whether a click on a device opens it live, who the next tester is called and
//  whether a tile can be closed. Pure: Foundation only; tested in Lab/Tests/LabLiveRulesTests.swift.
//
import Foundation

enum LabLiveRules {
    static let fullReason = "Four laptops are already live. Close one first."

    /// Why a device cannot be opened live now, nil when it can. One already live can always be shown again.
    static func openBlockReason(name: String, link: WifiLink, alreadyLive: Bool, liveCount: Int, updating: Bool) -> String? {
        if alreadyLive { return nil }
        if link == .notConnected { return "\(name) is not on the network. Start grlab on it and join the same Wi-Fi." }
        if updating { return "\(name) is updating. Try again when it has restarted." }
        if liveCount >= LabDeviceRules.maxDevicesPerSession { return fullReason }
        return nil
    }

    /// The lowest "Tester N" nobody in the room's list has.
    static func nextTesterLabel(used: [String]) -> String {
        var index = 0
        while used.contains(LabDeviceViewRules.defaultTesterLabel(index: index)) { index += 1 }
        return LabDeviceViewRules.defaultTesterLabel(index: index)
    }

    /// Why a live tile cannot be closed: its take is still being written.
    static func removeBlockReason(state: LabTakeState, recorded: Bool) -> String? {
        recorded && state != .idle ? "Stop the take first. This laptop is in it." : nil
    }
}

// MARK: Full screen while controlling (R48)

enum LabFullScreenRules {
    static let barHeight: CGFloat = 44
    static let revealDistance: CGFloat = 4

    /// The bar comes down when the pointer touches the top edge and stays while the pointer is over it. `fromTop` in points.
    static func showsBar(pointerFromTop fromTop: CGFloat, barShown: Bool) -> Bool {
        fromTop <= (barShown ? barHeight + 8 : revealDistance)
    }

    /// Where the tester's screen is drawn: as large as fits at its own shape, centred (black bars around it).
    static func pictureRect(aspect: CGFloat, in size: CGSize) -> CGRect { LabGeometryRules.fit(aspect: aspect, in: size) }
}

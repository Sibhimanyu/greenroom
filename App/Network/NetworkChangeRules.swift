//
//  NetworkChangeRules.swift
//  Greenroom
//
//  The pure decisions of "the Mac's network changed" (docs/specs/stage-mode.md S18): what counts as lost, returned or
//  changed, which of those make a Stage connection reconnect at once, when the Mac's address change is worth telling the
//  host about, and the plain words of the warning lines. Foundation only, so the test target compiles this file as it is;
//  `NetworkPathWatch` is the one place that watches the system and feeds this.
//
import Foundation

enum NetworkChangeRules {
    /// What the system said about the network at one moment (after the debounce).
    struct Snapshot: Equatable {
        /// There is a usable path (`NWPath.status == .satisfied`).
        var online: Bool
        /// Every LAN address the Mac has (the same skip list as `WifiCamWire.chooseLANAddress`: no tunnels, no loopback). A VPN
        /// interface coming up changes neither this nor the connections' routes, so it is not a change.
        var lanAddresses: Set<String>
        /// The Mac's wifi/LAN IPv4 address, nil when it has none.
        var lanAddress: String?
    }

    enum Change: Equatable {
        case none
        /// There was a path and now there is none.
        case lost
        /// There was none and now there is one.
        case returned
        /// Still online, but the set of LAN addresses is not the same.
        case changed

        /// A live connection may be dead: drop what waits, forget the backoff, connect now.
        var reconnects: Bool { self == .returned || self == .changed }
    }

    /// What `new` is compared with the last snapshot that was published. The first snapshot (`old == nil`) is never a change.
    static func decide(old: Snapshot?, new: Snapshot) -> Change {
        guard let old else { return .none }
        switch (old.online, new.online) {
        case (true, false): return .lost
        case (false, true): return .returned
        case (false, false): return .none
        case (true, true):
            return old.lanAddresses != new.lanAddresses || old.lanAddress != new.lanAddress ? .changed : .none
        }
    }

    /// The Mac's own address is a different one (phones that were connected to the old address cannot find it again).
    static func addressChanged(old: Snapshot?, new: Snapshot) -> Bool {
        guard let old, let was = old.lanAddress, let now = new.lanAddress else { return false }
        return was != now
    }

    /// A path update that comes within this long of the next is one change (a switch from one wifi to another reports
    /// several in a row).
    static let debounce: TimeInterval = 1

    // MARK: Words

    /// One line for the host when the Mac has no network at all (shown where a connection's own problem line shows).
    static let noNetworkLine = "No network. Presenter, co-hosts and questions will come back when it returns."

    /// The connection's own line, or the no-network line while the Mac is offline (the cause, not the symptom).
    static func line(own: String, offline: Bool) -> String { offline ? noNetworkLine : own }

    /// A line to leave alone or take away when the network returns: only the lines this file or the connection itself wrote.
    static func clearing(_ current: String?, own: String) -> String? {
        current == own || current == noNetworkLine ? nil : current
    }

    /// Shown in the Stage console beside "Add camera" when the Mac's address changed while a phone had been connected.
    static let phoneAddressChangedLine = "Your Mac\u{2019}s address changed. Scan again on each phone."
    static let showCodeTitle = "Show code"

    /// Whether the address change is worth a line: a phone camera has been connected in this run.
    static func tellsAboutPhones(addressChanged: Bool, phoneEverConnected: Bool) -> Bool { addressChanged && phoneEverConnected }
}

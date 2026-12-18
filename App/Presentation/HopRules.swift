//
//  HopRules.swift
//  Greenroom
//
//  The hop device's pure decisions (docs/specs/stage-hop.md). The Projector shows either on THIS Mac (its window, as always)
//  or on a hop device: a laptop in the room, plugged into the room screen, that opens a page and is let in like a presenter;
//  the Mac then sends it the picture the Projector window would draw. One hop device per session, never both places at once.
//  Foundation only: no WebRTC, no AppKit; the test target compiles this file as it is.
//
import Foundation

enum HopRules {

    // MARK: Where the Projector is

    /// The host's choice, "Room screen": who drives the screen in the room. Remembered per Mac (`defaultsKey`), so the next session
    /// starts where the host left it; a new user starts on the presenter's laptop (the old guided flow, today's behaviour).
    enum Place: String, Equatable, CaseIterable, Identifiable {
        /// The presenter's own laptop is plugged into the room screen (HDMI). The Projector is off; the Mac only records.
        case presenterLaptop
        /// The room screen is plugged into this Mac and the Projector window shows on it.
        case thisMac
        /// A laptop in the room, plugged into the room screen, shows the Projector over the Wi-Fi.
        case hopDevice
        var id: String { rawValue }
        var title: String {
            switch self {
            case .presenterLaptop: return "Presenter\u{2019}s laptop"
            case .thisMac: return "This Mac"
            case .hopDevice: return "Hop device"
            }
        }
        /// The one short line under the choice, in plain words.
        var help: String {
            switch self {
            case .presenterLaptop: return "The presenter plugs their laptop into the room screen. This Mac only records."
            case .thisMac: return "The room screen is plugged into this Mac. Presenters just share their screen."
            case .hopDevice: return "A laptop at the room screen shows it over Wi-Fi. Presenters just share their screen."
            }
        }
        /// The presenter is taken through Share only (no HDMI steps): the Projector, here or on a hop device, draws the room screen.
        var presenterSharesOnly: Bool { self != .presenterLaptop }
        static let `default`: Place = .presenterLaptop
        static let defaultsKey = "roomScreenPlace"
        /// What was saved (nil or anything unknown: the default).
        static func restore(_ raw: String?) -> Place { raw.flatMap(Place.init(rawValue:)) ?? .default }
    }

    /// Where the link starts for a place: waiting when it is the hop device (restored from last time), else off.
    static func initialLink(place: Place) -> Link { place == .hopDevice ? .waiting : .off }

    // MARK: The hop device's link

    /// What the Mac knows of the hop device. `offline`: it was in and the link dropped (its page is reconnecting by itself).
    enum Link: Equatable {
        /// The Projector is on this Mac: no hop device.
        case off
        /// Chosen; nobody is let in yet.
        case waiting
        /// Let in; the connection is being made.
        case connecting
        /// The picture is flowing.
        case live
        /// Let in once and the link is down now.
        case offline
        var isPaired: Bool { self == .connecting || self == .live || self == .offline }
    }

    enum Event: Equatable {
        case choseHop, choseThisMac
        case joined          // a hop device was let in (or came back with its token)
        case connected, disconnected, failed
        case byeFromDevice   // its page said bye (closed the tab)
        case roomLost        // the service forgot the room; the page will knock again
    }

    static func reduce(_ link: Link, _ event: Event) -> Link {
        switch (link, event) {
        case (_, .choseThisMac): return .off
        case (.off, .choseHop): return .waiting
        case (.off, _): return .off
        case (_, .choseHop): return link
        case (_, .joined): return .connecting
        case (.connecting, .connected), (.offline, .connected), (.live, .connected): return .live
        case (.live, .disconnected): return .offline
        case (.connecting, .disconnected): return .connecting
        case (.connecting, .failed), (.live, .failed): return .offline
        case (_, .byeFromDevice): return link.isPaired ? .offline : link
        case (_, .roomLost): return link.isPaired ? .offline : link
        default: return link
        }
    }

    /// The Projector counts as open (cards drawn by the Mac, the presenter page told `projector: true`) while a hop device is
    /// paired, even through a blip: the cards must not flip between owners every time the Wi-Fi hiccups.
    static func projectorIsOpen(windowOpen: Bool, link: Link) -> Bool { windowOpen || link.isPaired }

    /// The picture is drawn and sent only while the connection is up.
    static func feedsPicture(link: Link) -> Bool { link == .live }

    /// The Projector window may open unless the hop device is the place (choosing it closes the window first: never both).
    /// With the presenter's laptop chosen, a window opened by a layout or the Views menu means the room screen is on this Mac:
    /// the coordinator then moves the choice to This Mac (`RoomScreenRules.placeWhenWindowOpens`).
    static func windowMayOpen(place: Place) -> Bool { place != .hopDevice }

    // MARK: Words

    static let sectionTitle = "Room screen"
    static let pickerLabel = "Room screen"
    static let showQRTitle = "Link and QR\u{2026}"
    static let showQRHelp = "Shows the link for the laptop at the room screen."
    static let removeTitle = "Remove"
    static let removeHelp = "Disconnects the hop device. Its page says the host removed it."
    static let wantsToProject = "Hop device wants to project"
    static let sheetTitle = "Set up a hop device"
    static let sheetScanLine = "Open this on the laptop at the room screen. Nothing to install."
    static let waitingForScan = "Waiting for the hop device\u{2026}"
    static let codeHelp = "The hop device opens the link, then asks to be let in."

    static func statusLine(_ link: Link) -> String {
        switch link {
        case .off: return ""
        case .waiting: return "Waiting for the hop device"
        case .connecting: return "Hop device: connecting\u{2026}"
        case .live: return "Hop device connected"
        case .offline: return "Hop device offline"
        }
    }

    /// The detail under the status (what to do, or what the recording does).
    static func detailLine(_ link: Link) -> String? {
        switch link {
        case .off, .live: return nil
        case .waiting: return "Open the link on the laptop at the room screen, then Allow it here."
        case .connecting: return nil
        case .offline: return "It reconnects by itself. The recording is not affected."
        }
    }

    /// The bottom bar's words while the hop device is the place: "Room screen: hop device \u{00B7} live" and its state (a status, not a button).
    static func buttonTitle(_ link: Link, compact: Bool) -> String {
        switch link {
        case .off, .waiting: return compact ? "Room screen: hop" : "Room screen: waiting for hop device"
        case .connecting: return compact ? "Room screen: hop" : "Room screen: hop device \u{00B7} connecting"
        case .live: return compact ? "Room screen: hop \u{00B7} live" : "Room screen: hop device \u{00B7} live"
        case .offline: return compact ? "Room screen: hop offline" : "Room screen: hop device \u{00B7} offline"
        }
    }

    /// The knock's detail line: the browser the page named, unless the label already says it.
    static func knockDetail(label: String, browser: String) -> String? { StageKnockRules.browserLine(label: label, browser: browser) }

    // MARK: Addresses

    /// The page the hop device opens: the one service address and the TEAM code in the fragment (it never reaches the server).
    static func link(origin: String, teamCode: String) -> String { origin + "/hop/#" + teamCode }

    // MARK: Sending the picture

    /// At most this many pictures a second go to the hop device. 30 is plenty for slides and the room's half second of delay.
    static let maxFPS: Double = 30
    /// The picture's size: the Projector's own 1920x1080 buffer is sent as it is.
    static let maxBitrateBps = 8_000_000

    /// Whether the picture that just arrived is sent (`now` and `lastSent` are uptime seconds; `lastSent` nil = none yet).
    static func shouldSend(now: TimeInterval, lastSent: TimeInterval?, maxFPS: Double = maxFPS) -> Bool {
        guard let lastSent else { return true }
        return now - lastSent >= (1 / maxFPS) * 0.9
    }

    /// The Mac says `beat` on `control` this often; the page counts a link dead when none came for `beatDeadAfter`.
    static let beatEvery: TimeInterval = 2
    static let beatDeadAfter: TimeInterval = 7

    /// The control channel's words from the Mac.
    static let beat = #"{"type":"beat"}"#
    static func hello(width: Int, height: Int) -> String { #"{"height":\#(height),"type":"hello","width":\#(width)}"# }

    /// What the hop device sent on `control` (it says hello when the channel opens; anything else is ignored).
    static func isHello(_ text: String) -> Bool {
        guard let d = text.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (o["type"] as? String) == "hello"
    }

    // MARK: Whether a hop knock is wanted

    /// A hop device knocking while the Projector is on this Mac is declined at once (a stale page), never shown to the host.
    static func answersHopKnock(place: Place) -> KnockAnswer { place == .hopDevice ? .show : .decline }
    enum KnockAnswer: Equatable { case show, decline }

    /// What the host's Remove (and switching back to this Mac) tells the service, which tells the page.
    enum EndReason: String, Equatable { case removed, ended }
}

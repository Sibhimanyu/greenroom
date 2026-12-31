//
//  HopProjector.swift
//  Greenroom
//
//  The Mac's side of the hop device (docs/specs/stage-hop.md): where the Projector is (this Mac's window, or a hop device),
//  the one `HopPeer` that talks to the hop device's page, and the `ProjectorRenderer` that draws the Projector's picture
//  for it. The signalling is PresenterRTC's own (one room, one host stream): it hands the hop device's signals here and
//  sends ours out marked for the hop device. The decisions are in `HopRules`. Main actor for state; libwebrtc is in `HopPeer`.
//
//  While the hop device is the place, the Projector WINDOW never opens (`RoomScreen.place` asks `blocksWindow`): never both.
//  The recording is not touched by any of this: the renderer only reads the program, as the window's does.
//
import Combine
import Foundation

@MainActor
final class HopProjector: ObservableObject {
    static let shared = HopProjector()

    /// Remembered per Mac: the next session starts where the host left it (default: the presenter's laptop).
    @Published private(set) var place: HopRules.Place
    @Published private(set) var link: HopRules.Link

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = HopRules.Place.restore(defaults.string(forKey: HopRules.Place.defaultsKey))
        place = saved
        link = HopRules.initialLink(place: saved)
    }

    /// The Projector counts as open (for the program viewers and for who draws the cards); see `HopRules.projectorIsOpen`.
    var isOpen: Bool { link.isPaired }
    /// While true the Projector window may not open.
    var blocksWindow: Bool { !HopRules.windowMayOpen(place: place) }

    /// Told when `isOpen` changes, so the coordinator keeps the program's viewers and the cards' owner in step.
    var onOpenChange: (() -> Void)?
    /// Set by `PresenterRTC`: send a signal to the hop device, and end the hop device's visit with a reason.
    var sendSignal: ((StageSignal.Payload) -> Void)?
    var endHop: ((HopRules.EndReason) -> Void)?
    var closeWindow: (() -> Void)?
    /// Told after the choice changed, so the coordinator opens the window (This Mac) and tells the presenter page.
    var onPlaceChange: (() -> Void)?

    private weak var program: ProgramCompositor?
    private var peer: HopPeer?
    private var renderer: ProjectorRenderer?
    private var peerID = 0
    private var peerOffered = false   // main actor: the current peer was handed the page's offer

    private func log(_ text: String) { WifiCamLog.line("Hop device: \(text)") }

    // MARK: The host's choice

    func choose(_ next: HopRules.Place) {
        guard next != place else { return }
        let wasOpen = isOpen
        let old = place
        place = next
        defaults.set(next.rawValue, forKey: HopRules.Place.defaultsKey)
        if next == .hopDevice {
            closeWindow?()   // never both: the window closes first
            move(.choseHop)
            log("the room screen is a hop device")
        } else {
            if old == .hopDevice {
                if link.isPaired || link == .waiting { endHop?(.ended) }
                dropPeer()
                move(.choseThisMac)
            }
            if next == .presenterLaptop { closeWindow?() }   // the audience screen is off: the laptop drives the audience screen
            log(next == .thisMac ? "the room screen is on this Mac" : "the room screen is the presenter's laptop")
        }
        syncRenderer()
        if wasOpen != isOpen { onOpenChange?() }
        onPlaceChange?()
    }

    /// The host's Remove: the page is told and shows its ended state; the Projector stays on the hop device, waiting for another.
    func remove() {
        guard link.isPaired else { return }
        endHop?(.removed)
        dropPeer()
        let wasOpen = isOpen
        link = .waiting
        syncRenderer()
        if wasOpen != isOpen { onOpenChange?() }
        log("hop device removed")
    }

    /// The session ended or the stage was left: the choice stays, a hop device is gone (it knocks again next session).
    func reset() {
        dropPeer()
        let wasOpen = isOpen
        link = HopRules.initialLink(place: place)
        syncRenderer()
        if wasOpen != isOpen { onOpenChange?() }
    }

    /// The service forgot the room (a restart): the page knocks again by itself.
    func roomLost() {
        guard link != .off else { return }
        dropPeer()
        move(.roomLost)
        syncRenderer()
    }

    /// The program exists while a session runs; the picture is drawn from it.
    func setProgram(_ program: ProgramCompositor?) {
        self.program = program
        syncRenderer()
    }

    // MARK: Signals from the hop device

    func handle(_ payload: StageSignal.Payload) {
        guard place == .hopDevice else { return }
        switch payload {
        case .joined:
            // H16: a `joined` that arrives after the page's offer (the two come by different roads) must not kill the peer being built.
            if HopRules.joinedAction(peerHasOffer: peerOffered) == .keep { log("hop device joined (its offer is already being answered)"); break }
            dropPeer()
            move(.joined)
            log("hop device joined")
        case .offer(let sdp):
            // H16: every offer gets a fresh peer. A second offer on a peer that is already answered would be a renegotiation the
            // page never means (it rejoined and made a new connection), and would leave it waiting for media that never comes.
            if peerOffered { dropPeer(); log("a new offer: the old connection is replaced") }
            makePeer()
            if link == .waiting || link == .offline || link == .live { move(.joined) }
            peerOffered = true
            log("the page's offer arrived; answering")
            peer?.handleOffer(sdp: sdp)
        case .ice(let candidate, let mid, let index, _):
            peer?.addRemoteCandidate(candidate: candidate, sdpMid: mid, sdpMLineIndex: index)
        case .bye:
            guard peer != nil || link.isPaired else { return }
            dropPeer()
            move(.byeFromDevice)
            log("hop device left")
        case .answer, .knock, .knockGone: break
        }
        syncRenderer()
    }

    // MARK: The peer

    private func makePeer() {
        peerID += 1
        let mine = peerID
        peer = HopPeer(
            onSignal: { [weak self] payload in Task { @MainActor in self?.sendSignal?(payload) } },
            onEvent: { [weak self] event in Task { @MainActor in self?.peerEvent(event, id: mine) } },
            log: { [weak self] text in Task { @MainActor in self?.log(text) } })
    }

    private func peerEvent(_ event: HopPeer.Event, id: Int) {
        guard id == peerID, peer != nil else { return }
        switch event {
        case .connected: move(.connected); log("connected")
        case .disconnected: move(.disconnected); log("link dropped; its page reconnects by itself")
        case .failed: dropPeer(); move(.failed); log("could not connect; its page tries again")
        }
        syncRenderer()
    }

    private func dropPeer() {
        stopRenderer()
        peerID += 1
        peerOffered = false
        let old = peer
        peer = nil
        if let old { DispatchQueue.global(qos: .utility).async { old.close() } }
    }

    private func move(_ event: HopRules.Event) {
        let was = isOpen
        let next = HopRules.reduce(link, event)
        if next != link { link = next }
        if was != isOpen { onOpenChange?() }
    }

    // MARK: The picture

    /// Drawn and sent only while the link is up and a program exists; stopped the moment either is gone.
    private func syncRenderer() {
        let wanted = HopRules.feedsPicture(link: link) && program != nil && peer != nil
        if !wanted { stopRenderer(); return }
        guard renderer == nil, let program, let peer else { return }
        let made = ProjectorRenderer(program: program)
        made.onFrame = { [weak peer] buffer, time in peer?.send(buffer, at: time) }
        made.start()
        renderer = made
        log("sending the Projector picture")
    }

    private func stopRenderer() {
        renderer?.stop()
        renderer = nil
    }
}

//
//  LabNewbieFloat.swift
//
//  While Newbie works on This Mac Lab is hidden (R54); what stays is here: a small card with the thought, Pause and
//  Stop, and the ring where it is about to click, on the captured screen. Both are Lab's windows, so the helper leaves
//  them out of the picture. Neither ever takes the keyboard or brings Lab forward, and the card gets out of the way of
//  every click of Newbie's.
//
import AppKit
import Combine
import SwiftUI

@MainActor
protocol LabNewbiePanels: AnyObject {
    func show(machineID: String)
    /// Gets the card away from a point about to be clicked (global, from the top left).
    func avoid(_ point: CGPoint)
    /// On while one of Newbie's own clicks is on its way: the card lets it through.
    func setClickThrough(_ on: Bool)
    var windowNumbers: Set<Int> { get }
    /// The card's frame, global from the top left; empty when there is none.
    var cardFrame: CGRect { get }
    func close()
}

/// Where the card sits: a corner of the screen's free part, clear of the point and its label.
enum LabNewbieFloatPlacement {
    /// `point` and the result are global, from the top left, like `screen`.
    static func place(previous: LabNewbieLayout.Corner, point: CGPoint?, card: CGSize,
                      screen: LabDesktopScreen) -> (corner: LabNewbieLayout.Corner, frame: CGRect) {
        let area = screen.visible
        let local = point.map { CGPoint(x: $0.x - area.minX, y: $0.y - area.minY) }
        let corner = LabNewbieLayout.stripCorner(previous: previous, point: local, strip: card, in: area.size, top: LabNewbieLayout.margin)
        let rect = LabNewbieLayout.stripRect(corner, strip: card, in: area.size, top: LabNewbieLayout.margin)
        return (corner, rect.offsetBy(dx: area.minX, dy: area.minY))
    }
}

private final class LabFloatPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        // Stays when Lab hides itself.
        canHide = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .aqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// The ring's panel covers the whole screen, menu bar included.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A press counts at once, though Lab is not in front.
private final class LabFloatHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The card's content.
struct LabNewbieFloatCard: View {
    let state: LabNewbieViewState
    let actions: LabNewbieActions
    var body: some View { LabNewbieStrip(state: state, actions: actions).padding(18).labBase() }
}

@MainActor
final class LabNewbieFloat: LabNewbiePanels {
    private let desktop: LabNewbieDesktop
    private var card: LabFloatPanel?
    private var ring: LabFloatPanel?
    private var watch: AnyCancellable?
    private var corner = LabNewbieLayout.Corner.topRight
    private var point: CGPoint?
    private var id = ""

    init(desktop: LabNewbieDesktop) { self.desktop = desktop }

    var windowNumbers: Set<Int> { Set([card, ring].compactMap { $0?.windowNumber }) }

    var cardFrame: CGRect { card.map { flipped($0.frame) } ?? .zero }

    func show(machineID: String) {
        guard card == nil else { return }
        id = machineID
        let card = LabFloatPanel(), ring = LabFloatPanel()
        ring.ignoresMouseEvents = true
        self.card = card; self.ring = ring
        watch = LabNewbie.shared.$states.map { $0[machineID] ?? LabNewbieViewState() }.removeDuplicates()
            .sink { [weak self] state in MainActor.assumeIsolated { self?.draw(state) } }
        card.orderFrontRegardless()
        ring.orderFrontRegardless()
    }

    func avoid(_ point: CGPoint) {
        self.point = point
        place()
    }

    func setClickThrough(_ on: Bool) { card?.ignoresMouseEvents = on }

    func close() {
        watch = nil
        card?.orderOut(nil); ring?.orderOut(nil)
        card = nil; ring = nil
        point = nil
    }

    private func draw(_ state: LabNewbieViewState) {
        guard let card, let ring else { return }
        let content = LabNewbieFloatCard(state: state, actions: LabNewbie.shared.actions(on: id))
        if let host = card.contentView as? LabFloatHost<LabNewbieFloatCard> { host.rootView = content }
        else { card.contentView = LabFloatHost(rootView: content) }
        let display = desktop.screen.display
        if let mark = state.mark {
            point = CGPoint(x: display.minX + mark.point.x * display.width, y: display.minY + mark.point.y * display.height)
        }
        ring.setFrame(flipped(display), display: false)
        let aim = state.mark.map { AnyView(LabNewbieAimLayer(aim: $0, size: display.size).ignoresSafeArea()) } ?? AnyView(EmptyView())
        if let host = ring.contentView as? NSHostingView<AnyView> { host.rootView = aim }
        else { ring.contentView = NSHostingView(rootView: aim) }
        place()
    }

    private func place() {
        guard let card, let host = card.contentView else { return }
        let placed = LabNewbieFloatPlacement.place(previous: corner, point: point, card: host.fittingSize, screen: desktop.screen)
        corner = placed.corner
        card.setFrame(flipped(placed.frame), display: true)
    }

    /// Between AppKit's coordinates (from the bottom of the primary screen) and CoreGraphics' (from its top).
    private func flipped(_ r: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? desktop.screen.display.height
        return CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
    }
}

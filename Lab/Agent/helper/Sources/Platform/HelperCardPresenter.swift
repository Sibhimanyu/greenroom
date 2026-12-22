//
//  HelperCardPresenter.swift
//
//  Puts the tester-screen card on the overlay panel: Glass behind it (`GreenroomGlassAppKit.makeBacking`, compiled in
//  place from App/UI/Glass.swift: NSGlassEffectView on macOS 26, the HUD NSVisualEffectView before), the SwiftUI content
//  from `HelperCardViews` inside, centred on the display. It adds views to the overlay's own canvas, never a window of
//  its own: the overlay panel is the one window the screen capture leaves out, so anything on it is left out too.
//
//  Motion (docs/specs/lab-ux.md): a card enters with a 200 ms fade and a rise from 98 % scale, and leaves with a 150 ms
//  fade; a card of another kind crossfades over the old one; the same kind updates in place; a wrong code shakes the card
//  once. Reduce Motion: fades only, no scale, no shake.
//
//  Needs a window server. Untested by the build (the pure rules and the content are tested and rendered off-screen).
//
import AppKit
import SwiftUI

final class CardPresenter {
    private final class Slot {
        var card: TesterCard
        let wrapper = NSView()
        let hosting: NSHostingView<TesterCardView>
        init(card: TesterCard, hosting: NSHostingView<TesterCardView>) { self.card = card; self.hosting = hosting }
    }

    private unowned let container: NSView
    private let displaySize: () -> CGSize
    private var slot: Slot?
    private var leaving = 0
    /// Called when the last card has finished leaving, so the panel can go.
    var onIdle: (() -> Void)?

    init(container: NSView, displaySize: @escaping () -> CGSize) {
        self.container = container
        self.displaySize = displaySize
    }

    var isIdle: Bool { slot == nil && leaving == 0 }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func present(_ card: TesterCard?) {
        guard let card else {
            if let old = slot { slot = nil; leave(old) }
            return
        }
        if let current = slot, current.card.kind == card.kind { update(current, to: card); return }
        let new = makeSlot(card)
        if let old = slot { leave(old) }          // a newer card crossfades over the older one
        slot = new
        container.addSubview(new.wrapper)
        place(new)
        enter(new)
    }

    /// The display changed: keep the card in the middle.
    func relayout() { if let slot { place(slot) } }

    // MARK: Building

    private func makeSlot(_ card: TesterCard) -> Slot {
        let hosting = NSHostingView(rootView: TesterCardView(card: card, width: CardRules.width(display: displaySize())))
        let backing = GreenroomGlassAppKit.makeBacking(cornerRadius: CardRules.cornerRadius, content: hosting)
        let slot = Slot(card: card, hosting: hosting)
        let wrapper = slot.wrapper
        wrapper.wantsLayer = true
        wrapper.appearance = NSAppearance(named: .darkAqua)      // dark glass, white text, whatever the system is
        backing.translatesAutoresizingMaskIntoConstraints = true
        backing.autoresizingMask = [.width, .height]
        wrapper.addSubview(backing)
        return slot
    }

    private func size(of slot: Slot) -> CGSize {
        let fit = slot.hosting.fittingSize
        let width = CardRules.width(display: displaySize())
        return CGSize(width: width, height: fit.height > 0 ? fit.height : 200)
    }

    private func place(_ slot: Slot) {
        slot.wrapper.frame = CardRules.frame(display: displaySize(), size: size(of: slot))
    }

    private func update(_ slot: Slot, to card: TesterCard) {
        let old = slot.card
        slot.card = card
        slot.hosting.rootView = TesterCardView(card: card, width: CardRules.width(display: displaySize()))
        place(slot)
        if case .pairing(let before) = old, case .pairing(let after) = card, after.shakes != before.shakes { shake(slot) }
    }

    // MARK: Motion

    private func enter(_ slot: Slot) {
        let view = slot.wrapper
        view.alphaValue = 0
        let scale = CardRules.enterScale(reduceMotion: reduceMotion)
        if scale != 1, let layer = view.layer {
            // Scale about the card's middle whatever the layer's anchor point is.
            let b = layer.bounds, a = layer.anchorPoint
            let dx = b.midX - a.x * b.width, dy = b.midY - a.y * b.height
            var t = CATransform3DMakeTranslation(dx, dy, 0)
            t = CATransform3DScale(t, scale, scale, 1)
            t = CATransform3DTranslate(t, -dx, -dy, 0)
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = t
            grow.toValue = CATransform3DIdentity
            grow.duration = CardRules.Motion.enterDuration
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "enter")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = CardRules.Motion.enterDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 1
        }
    }

    private func leave(_ slot: Slot) {
        leaving += 1
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = CardRules.Motion.leaveDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            slot.wrapper.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            slot.wrapper.removeFromSuperview()
            guard let self else { return }
            self.leaving -= 1
            if self.isIdle { self.onIdle?() }
        })
    }

    private func shake(_ slot: Slot) {
        let offsets = CardRules.shakeOffsets(reduceMotion: reduceMotion)
        guard !offsets.isEmpty, let layer = slot.wrapper.layer else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = offsets
        a.duration = CardRules.Motion.shakeDuration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(a, forKey: "shake")
    }
}

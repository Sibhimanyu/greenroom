//
//  HelperStatusItem.swift
//
//  The tester's menu bar item (CR35): a symbol, a word, and a menu of one disabled line. No button, no Quit, and it
//  cannot be dragged off. Showing it, and opening its menu, never brings this app to the front.
//
//  Needs a window server: untested by the build.
//
import AppKit

@MainActor
final class HelperStatusItem {
    private var item: NSStatusItem?
    private var line = NSMenuItem()

    func show(_ indicator: TesterIndicator?) {
        guard let indicator else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = item ?? make()
        self.item = item
        let button = item.button
        button?.image = IndicatorArt.image(indicator)
        button?.imagePosition = .imageLeading
        button?.title = IndicatorRules.title(indicator)
        button?.setAccessibilityLabel(IndicatorRules.accessibilityLabel(indicator))
        line.title = IndicatorRules.line(indicator)
    }

    private func make() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        line = NSMenuItem()     // the one before may still be in its old menu
        line.isEnabled = false
        menu.addItem(line)
        item.menu = menu
        return item
    }

    /// A click on the item, or in its open menu, is not something the tester did to what they test.
    func isOn(_ point: CGPoint) -> Bool {
        guard let item else { return false }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        if RealActivityProbe.windows().contains(where: { $0.pid == getpid() && $0.layer == menuLevel && $0.bounds.contains(point) }) { return true }
        guard let frame = item.button?.window?.frame, let primary = NSScreen.screens.first?.frame.height else { return false }
        let flipped = { (r: CGRect) in CGRect(x: r.minX, y: primary - r.maxY, width: r.width, height: r.height) }
        return IndicatorRules.isOnItem(point, item: flipped(frame), screens: NSScreen.screens.map { flipped($0.frame) })
    }
}

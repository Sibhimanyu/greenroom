//
//  NotchStatusController+Reads.swift
//  Greenroom
//
//  What others read of the island: the screens\u{2019} measures, and the debug tour\u{2019}s view of it.
//

import AppKit

extension NotchStatusController {
    // MARK: Reads

    static func notchRect(of screen: NSScreen?) -> CGRect? {
        guard let screen else { return nil }
        return NotchGeometry.notchRect(screenFrame: screen.frame,
                                       safeAreaTop: screen.safeAreaInsets.top,
                                       leftArea: screen.auxiliaryTopLeftArea,
                                       rightArea: screen.auxiliaryTopRightArea)
    }

    /// For the debug tour.
    var debugPanel: NSPanel? { panel }
    var debugNotch: CGRect? { model.notch }
    var debugContent: IslandContent { queue.content }
    var debugFailureOpen: Bool { model.failureOpen }
    func debugSetFailureOpen(_ open: Bool) { model.failureOpen = open }
}

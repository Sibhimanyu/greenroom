//
//  MeetingSidePanelWindow.swift
//  Greenroom
//
//  The window half of the side-panel surface (MeetingSidePanelSurface is the view half): one place that
//  gives a window that hosts a Meeting side panel its appearance, its backdrop and its "show to everyone"
//  eye, so a popped-out panel and the Bar's floating Chat and Participants windows are set up identically
//  and differ only in what they hold (SidePanelSurfaceRules).
//
import AppKit
import SwiftUI

@MainActor
enum MeetingSidePanelWindow {

    /// Dark appearance, the frost under the content with the solid sheet over it while the class sees the
    /// window, and the eye. Call after the window has its content view.
    @discardableResult
    static func install(in window: NSWindow) -> WindowShareController {
        window.appearance = NSAppearance(named: .darkAqua)
        WindowFrost.install(in: window, solid: MeetingTheme.windowNS)
        return WindowShareController.attach(to: window, dark: true)
    }

    /// A SwiftUI panel as an AppKit view on the shared surface. Nothing is painted behind it.
    static func hosting<V: View>(_ view: V) -> FirstMouseHostingView<some View> {
        FirstMouseHostingView(rootView: view.meetingSidePanelSurface())
    }
}

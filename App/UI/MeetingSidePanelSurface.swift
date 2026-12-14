//
//  MeetingSidePanelSurface.swift
//  Greenroom
//
//  The one surface every Meeting side panel draws on (Chat, Participants, Studio, Notes), whichever host
//  it is in: the Meeting window's column, a popped-out window, the Bar's floating window. The rules are
//  SidePanelSurfaceRules; DESIGN.md 2026-12-14 records why.
//
//  The surface paints nothing. It makes the panel dark and green-tinted, and the window's own backdrop
//  (WindowFrost: frost while only you see the window, a solid sheet while the class does) shows through,
//  as behind the top bar and the toolbar. A panel's inner controls use `MeetingTheme.raised` and
//  `MeetingTheme.hover`, which are white at low opacity.
//
import SwiftUI

struct MeetingSidePanelSurface<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.colorScheme, .dark)
            .tint(Brand.green)
    }
}

extension View {
    /// Puts a side panel's view on the shared surface.
    func meetingSidePanelSurface() -> some View { MeetingSidePanelSurface { self } }
}

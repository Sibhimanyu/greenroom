//
//  HomePreviewRules.swift
//  Greenroom
//
//  When Home's preview card may run the camera, screen capture and cutout.
//  Pure (Foundation only), so it is tested alone. HomeView feeds it facts.
//
import Foundation

enum HomePreviewRules {
    /// How long the window must stay unseen before the preview lets go (seconds).
    /// A brief occlusion (a window dragged across, Mission Control) must not
    /// thrash the camera; coming back is acted on at once.
    static let stopDelay: TimeInterval = 0.5

    /// The preview runs only while Home is showing with its card open, no
    /// session is running, and the person can actually see the window.
    static func shouldRun(homeShown: Bool, previewShown: Bool, sessionRunning: Bool, windowSeen: Bool) -> Bool {
        homeShown && previewShown && !sessionRunning && windowSeen
    }

    /// Whether the person can see the window: on screen, not minimised, not
    /// fully covered, on the active Space, and the app not hidden.
    static func windowSeen(isVisible: Bool, isMiniaturized: Bool, occlusionVisible: Bool,
                           onActiveSpace: Bool, appHidden: Bool) -> Bool {
        isVisible && !isMiniaturized && occlusionVisible && onActiveSpace && !appHidden
    }
}

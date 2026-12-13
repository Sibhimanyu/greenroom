//
//  LayoutCamera.swift
//  Greenroom
//
//  What is left of the camera piece (R54): there is no camera bubble, so no spot, size or shape is saved.
//  The share target keeps its saved key here; the old bubble keys are listed only so they can be removed
//  (`MeetingSetupStore.dropOldBubbleKeys`). The camera LOOK (background, mirror) is global too.
//
//  Pure, and compiled by the test target as it is.
//
import Foundation

enum LayoutCamera {
    /// The old bubble's saved placement and shape: never read, removed once on launch.
    static let oldBubbleKeys = ["webcamShape", "bubbleWidthFraction", "bubbleRightInset", "bubbleBottomInset",
                                "cutoutHeightFraction", "cutoutRightInset", "backgroundRemoval"]
    static let shareDefaultsKey = "shareTarget"

    /// Today's global share target. One app is no longer offered; it reads as the whole screen.
    static func globalShare(from defaults: UserDefaults) -> ShareTarget {
        var s = defaults.data(forKey: shareDefaultsKey).flatMap { try? JSONDecoder().decode(ShareTarget.self, from: $0) } ?? ShareTarget()
        if s.kind == .app { s.kind = .display }
        return s
    }
}

/// The camera look. One setting for the whole app.
enum CameraLookRules {
    static let sameInEveryLayout = "Same in every workspace"

    /// Mirror my camera: flips your own view of the camera, like a mirror. The meeting's picture and
    /// Greenroom's recordings are never flipped.
    static let mirrorTitle = "Mirror my camera"
    static let mirrorHelp = "Flips your camera on your screen only. The meeting and Greenroom\u{2019}s recordings always see you the right way round."
    static let stageMirrors = false
    static let recordingsMirror = false
}

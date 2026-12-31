//
//  ShareTargetModel.swift
//  Greenroom
//
//  The saved shape of a share target: what to share, nothing resolved. Split from
//  ShareTarget.swift so a layout can save one and the test target can compile it
//  without the window lookups.
//
import CoreGraphics
import Foundation

struct ShareTarget: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case display, app, window
        /// A white 16:9 page the user draws on (Whiteboard, phase 5 of the
        /// Recorditor port). It is the "screen" of the picture, so the camera
        /// composites over it with the user's own shape and position, but
        /// nothing is captured from the Mac.
        case whiteboard
        /// Stage mode's slides (docs/specs/stage-mode.md S2): the screen slot shows the presenter's picture from
        /// `PresentationFeed`, letterboxed. Nothing is captured from the Mac. Offered only in Stage mode.
        case presentation
        /// No shared content: the camera fills the frame on the backdrop.
        /// For a talking-head recording, or a meeting where the screen is
        /// shared some other way. The compositor lets the screen go and
        /// draws the camera alone - see `StageLayout.showsContent`.
        case nothing
        var id: String { rawValue }
        /// What the pickers offer. One app is gone (owner, 2026-11-16): one
        /// window says the same thing more simply. `.app` stays so a saved
        /// choice still decodes; it is read back as the whole screen.
        static var pickable: [Kind] { allCases.filter { $0 != .app && $0 != .presentation } }

        var label: String {
            switch self {
            case .display: return "Whole screen"
            case .app: return "One app"
            case .window: return "One window"
            case .whiteboard: return "Whiteboard"
            case .presentation: return "Presentation"
            case .nothing: return "Nothing"
            }
        }

        /// A picture comes from ScreenCaptureKit (a display, an app or a
        /// window). The whiteboard has content but captures nothing.
        var capturesScreen: Bool { ShareSurfaceRules.plan(kind: self).capturesScreen }

    }

    var kind: Kind = .display
    /// Share off (R18): nothing shared, the camera fills the picture.
    var sharesNothing: Bool { kind == .nothing }
    /// What was shared before share went off, so turning it back on restores it (R18.2). Only
    /// meaningful while `kind == .nothing`; `SharePopoutRules.settingShared` is the one writer.
    var kindBeforeOff: Kind?
    /// The app for `.app` and `.window`.
    var appBundleID: String = ""
    /// Kept so a saved app that is not running can still be named.
    var appName: String = ""
    /// `.window` only. Empty means the app's front window.
    var windowTitle: String = ""
    /// `.window` only: when the app opens a full-screen window (a slide show),
    /// the capture moves to it, and back when it ends. Phase 6 of the
    /// Recorditor port; see `SlideShowFollow`. On unless turned off.
    var followsSlideShow: Bool = true

    /// S8: what was shared before Presentation was picked. In memory only. `.presentation` is never written to saved
    /// settings (an older build sharing the same defaults would not know it): `encode` writes this kind instead, so the
    /// user's saved window or app choice survives. Set by `LayoutRefineRules.applying(.presentation, ...)`.
    var kindBeforePresentation: Kind?

    /// A room's window share: this window and no other, ever. 0 is none chosen, which shares nothing. In memory only;
    /// nil everywhere outside a room, where the app and title decide as before.
    var onlyWindowID: CGWindowID?

    private enum CodingKeys: String, CodingKey {
        case kind, appBundleID, appName, windowTitle, followsSlideShow, kindBeforeOff
    }

    init() {}

    /// Older saved targets have no `followsSlideShow`; they get the default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .display
        appBundleID = try c.decodeIfPresent(String.self, forKey: .appBundleID) ?? ""
        appName = try c.decodeIfPresent(String.self, forKey: .appName) ?? ""
        windowTitle = try c.decodeIfPresent(String.self, forKey: .windowTitle) ?? ""
        followsSlideShow = try c.decodeIfPresent(Bool.self, forKey: .followsSlideShow) ?? true
        kindBeforeOff = try c.decodeIfPresent(Kind.self, forKey: .kindBeforeOff)
    }

    /// `.presentation` (as the kind, or as the kind to come back to) is saved as what was shared before it.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let stand: Kind = {
            guard let before = kindBeforePresentation, before != .presentation, before != .nothing else { return .display }
            return before
        }()
        try c.encode(kind == .presentation ? stand : kind, forKey: .kind)
        try c.encode(appBundleID, forKey: .appBundleID)
        try c.encode(appName, forKey: .appName)
        try c.encode(windowTitle, forKey: .windowTitle)
        try c.encode(followsSlideShow, forKey: .followsSlideShow)
        try c.encodeIfPresent(kindBeforeOff == .presentation ? stand : kindBeforeOff, forKey: .kindBeforeOff)
    }
}

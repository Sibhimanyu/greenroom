//
//  MeetingSetupStore.swift
//  Greenroom
//
//  Where the Meeting setup's three saved values live (layouts-builder R50): the camera state, the
//  camera piece and the share are app-wide settings, not part of any workspace. A workspace only
//  tiles windows, so picking one, starting a meeting with one or applying one never changes what is
//  shared or where the camera sits. Foundation only; compiled by the test target as it is.
//
//  Keys: the camera piece and the share keep the keys the app has always used for them
//  (`LayoutCamera.Key`, `LayoutCamera.shareDefaultsKey`); the camera state has one of its own.
//
import Foundation

enum MeetingSetupStore {
    static let cameraStateKey = "meetingSetup.cameraState"
    /// Set once the values an older build kept inside workspaces have been taken out of the library file.
    static let migratedKey = "meetingSetup.leftWorkspaces"

    /// The saved values. A missing key reads as the fallback (the app's own value).
    static func load(from defaults: UserDefaults, fallback: MeetingSetup.Values) -> MeetingSetup.Values {
        let state = defaults.string(forKey: cameraStateKey).flatMap(CameraState.init(raw:)) ?? fallback.cameraState
        var share = fallback.share
        if let data = defaults.data(forKey: LayoutCamera.shareDefaultsKey),
           let saved = try? JSONDecoder().decode(ShareTarget.self, from: data) { share = saved }
        if share.kind == .app { share.kind = .display }   // One app is no longer offered: it reads as the whole screen.
        let hasPiece = LayoutCamera.defaultsKeys.contains { defaults.object(forKey: $0) != nil }
        return MeetingSetup.Values(cameraState: state.simplified,
                                   cameraPiece: hasPiece ? .global(from: defaults) : fallback.cameraPiece,
                                   share: share)
    }

    /// Writes the named settings.
    static func save(_ values: MeetingSetup.Values, settings: Set<MeetingSetup.Setting>, to defaults: UserDefaults) {
        if settings.contains(.cameraState) { defaults.set(values.cameraState.raw, forKey: cameraStateKey) }
        if settings.contains(.cameraPiece) {
            let c = values.cameraPiece
            defaults.set(c.shape.rawValue, forKey: LayoutCamera.Key.shapeKey)
            defaults.set(c.widthFraction, forKey: LayoutCamera.Key.widthKey)
            defaults.set(c.rightInset, forKey: LayoutCamera.Key.rightInsetKey)
            defaults.set(c.bottomInset, forKey: LayoutCamera.Key.bottomInsetKey)
            defaults.set(c.cutoutHeightFraction, forKey: LayoutCamera.Key.cutoutHeightKey)
            defaults.set(c.cutoutRightInset, forKey: LayoutCamera.Key.cutoutRightInsetKey)
        }
        if settings.contains(.share), let data = try? JSONEncoder().encode(values.share) {
            defaults.set(data, forKey: LayoutCamera.shareDefaultsKey)
        }
    }

    // MARK: Leaving the workspaces

    /// One time: an older library file saved a camera piece, a share and a camera state inside every workspace.
    /// The one the app was using (the active workspace's; at every launch that is Leave my windows alone)
    /// becomes the app-wide value, so day one looks the same; the rest are dropped when the library is next
    /// saved (`LayoutTemplate` no longer reads them). Reads the raw file, since the model no longer has the
    /// fields. A file with no library or no such values just sets the flag. Returns whether it wrote anything.
    @discardableResult
    static func migrateFromWorkspaces(defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: migratedKey) else { return false }
        defer { defaults.set(true, forKey: migratedKey) }
        guard let data = defaults.data(forKey: LayoutLibrary.defaultsKey),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let templates = root["templates"] as? [[String: Any]] else { return false }
        let activeID = root["activeID"] as? String
        let source = templates.first { ($0["id"] as? String) == activeID && activeID != nil }
            ?? templates.first { ($0["starter"] as? String) == LayoutLibrary.leaveAlone }
        guard let source else { return false }
        var wrote = false
        func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            guard let object = source[key], JSONSerialization.isValidJSONObject(["v": object]),
                  let data = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }
        var values = load(from: defaults, fallback: MeetingSetup.Values(
            cameraState: .everyoneAndMe, cameraPiece: LayoutCamera(), share: ShareTarget()))
        var settings: Set<MeetingSetup.Setting> = []
        // The workspace's own values are the ones that were in use; the old app-wide keys are from before
        // workspaces carried them, so they lose.
        if let camera = decode(LayoutCamera.self, "camera") { values.cameraPiece = camera; settings.insert(.cameraPiece) }
        if let share = decode(ShareTarget.self, "share") { values.share = share; settings.insert(.share) }
        if let raw = source["cameraState"] as? String, let state = CameraState(raw: raw) {
            values.cameraState = state; settings.insert(.cameraState)
        }
        if !settings.isEmpty { save(values, settings: settings, to: defaults); wrote = true }
        return wrote
    }
}

extension LayoutCamera {
    /// The Home or bubble drag's box, taken onto this piece: only the numbers of the shape that was
    /// dragged change (Cutout's two, or the bubble's three), clamped to the ranges the bubble allows.
    /// The shape stays. Nothing else comes from the box, so a drag never saves a working copy (R6.2).
    func placing(_ box: PresenceBox) -> LayoutCamera {
        func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(max(v, r.lowerBound), r.upperBound) }
        var next = self
        if box.isCutout {
            next.cutoutHeightFraction = clamp(box.cutoutHeightFraction, PresenceGeometry.cutoutHeights)
            next.cutoutRightInset = clamp(box.cutoutRightInset, 0...0.95)
        } else {
            next.widthFraction = clamp(box.widthFraction, PresenceGeometry.widthFractions)
            next.rightInset = clamp(box.rightInset, PresenceGeometry.insets)
            next.bottomInset = clamp(box.bottomInset, PresenceGeometry.insets)
        }
        return next
    }
}

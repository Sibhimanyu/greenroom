//
//  SettingsDefaultsBridge.swift
//  Greenroom
//
//  The settings that live only in UserDefaults (no published property on the
//  coordinator): the meeting window's choices, the camera mirror, and every saved
//  setting declared `home: .defaults` (the invite-copy, notes and meeting-views toggles). Reads them into a SettingsTransfer
//  and applies a SettingsTransfer back. The defaults are injected so a test never
//  touches the real ones. docs/specs/settings-transfer.md R5.
//
import Foundation

struct SettingsDefaultsBridge {
    var defaults: UserDefaults = .standard

    /// Fills the fields this bridge owns with this Mac's effective values (the
    /// default where nothing is saved), so a file says what the exporter sees,
    /// not just what it has changed.
    func read(into transfer: inout SettingsTransfer) {
        for setting in SavedSettings.all where setting.home == .defaults { setting.exportStored?(defaults, &transfer) }
        transfer.mirrorSelfView = CameraLook.load(from: defaults).mirror
        let prefs = MeetingViewPrefs(defaults: defaults)
        transfer.meetingWindowView = prefs.view.rawValue
        transfer.meetingWindowShareLayout = prefs.shareLayout.rawValue
        transfer.meetingWindowShareSplit = prefs.splitFraction
        transfer.meetingWindowHideSelfView = prefs.hideSelfView
        transfer.meetingWindowHideVideoOff = prefs.hideNoVideo
    }

    /// Writes the fields the file carries; the rest stay as this Mac has them.
    /// Values are expected to have been through `SettingsImportRules.sanitized`.
    func apply(_ transfer: SettingsTransfer) {
        for setting in SavedSettings.all where setting.home == .defaults { setting.importStored?(transfer, defaults) }
        if let v = transfer.mirrorSelfView { defaults.set(v, forKey: CameraLook.mirrorKey) }   // the Look's key; the coordinator re-reads the Look after an import
        let prefs = MeetingViewPrefs(defaults: defaults)
        if let raw = transfer.meetingWindowView, let v = MeetingViewMode(rawValue: raw) { prefs.view = v }
        if let raw = transfer.meetingWindowShareLayout, let v = MeetingShareLayout(rawValue: raw) { prefs.shareLayout = v }
        if let v = transfer.meetingWindowShareSplit { prefs.splitFraction = v }
        if let v = transfer.meetingWindowHideSelfView { prefs.hideSelfView = v }
        if let v = transfer.meetingWindowHideVideoOff { prefs.hideNoVideo = v }
    }
}

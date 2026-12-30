//
//  RoomSystemSettings.swift
//  Greenroom Rooms
//
//  The places outside the app that a line's button goes to. Test-compiled.
//

import AppKit

enum RoomSystemSettings {
    static func displays() { open("x-apple.systempreferences:com.apple.Displays-Settings.extension") }

    static func speechRecognition() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
    }

    /// The Trash in Finder. Nothing here empties it.
    static func trash() {
        if let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first {
            NSWorkspace.shared.open(trash)
        }
    }

    private static func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}

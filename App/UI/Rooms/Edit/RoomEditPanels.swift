//
//  RoomEditPanels.swift
//  Greenroom Rooms
//
//  The editor's file panels.
//

import AppKit
import UniformTypeIdentifiers

@MainActor enum RoomEditPanels {
    static func open(_ types: [UTType], _ folder: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func save(_ name: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }
}

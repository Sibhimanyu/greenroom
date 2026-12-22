//
//  GreenroomLabApp.swift
//
//  Greenroom Lab: the host app of the UX-testing sibling of Greenroom (docs/specs/lab.md).
//  Its own bundle id, defaults domain, Keychain services and folders (LabIdentity).
//  The Session menu and ⌘N are `LabCommands`.
//
import SwiftUI

@main
struct GreenroomLabApp: App {
    @StateObject private var model = LabModel()

    var body: some Scene {
        WindowGroup {
            LabRootView(model: model)
                .tint(Brand.green)
                .onAppear { FieldFocusRelease.install() }
        }
        .defaultSize(width: 1200, height: 760)
        .commands { LabCommands(model: model) }
    }
}

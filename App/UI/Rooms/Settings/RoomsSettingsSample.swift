//
//  RoomsSettingsSample.swift
//  Greenroom Rooms
//
//  The Settings page on made-up values, for Rooms Sample and the renders.
//

import SwiftUI

extension RoomsSettingsValues {
    static var sample: RoomsSettingsValues {
        var v = RoomsSettingsValues()
        v.account = .signedIn(name: "Maya Rao", email: "maya@example.com")
        v.guestsConnected = true
        v.picture = .camera
        v.cameraName = "MacBook Pro"
        v.micName = "AirPods Pro"
        v.cameras = [.init(id: "mac", name: "MacBook Pro", isChosen: true), .init(id: "phone", name: "iPhone nearby")]
        v.mics = [.init(id: "", name: "Same as the Mac"), .init(id: "pods", name: "AirPods Pro", isChosen: true),
                  .init(id: "mac", name: "MacBook Pro")]
        v.backgrounds = [.init(id: "normal", name: "None", isChosen: true), .init(id: "blur", name: "Blur"),
                         .init(id: "bg-terracotta", name: "Terracotta wall"), .init(id: "own", name: "Choose a picture\u{2026}")]
        v.spaceLine = "10 GB left, about 3 hours of recording"
        v.copiesToCloud = false
        v.keys = .of(Dictionary(uniqueKeysWithValues: RoomKey.allCases.map { ($0, RoomShortcutRules.usual($0)) }))
        v.version = "Version 1.0"
        return v
    }
}

struct RoomsSettingsSample: View {
    var values: RoomsSettingsValues = .sample
    var picker: RoomsSettingsView.Picker? = nil
    var dialog: RoomsSettingsView.Dialog? = nil
    @StateObject private var meter = RoomsSettingsMeter()

    var body: some View {
        RoomsSettingsView(values: values, actions: RoomsSettingsActions(), meter: meter,
                          picker: picker, dialog: dialog) {
            // Cropped toward the person, as the mockup's picture is.
            AnyView(GeometryReader { space in
                RoomsPhotoFill(index: 3).frame(width: max(space.size.width, space.size.height * 1.5), height: space.size.height)
                    .frame(width: space.size.width, height: space.size.height, alignment: .trailing)
                    .clipped()
            })
        }
        .onAppear { meter.level = 0.8 }
    }
}

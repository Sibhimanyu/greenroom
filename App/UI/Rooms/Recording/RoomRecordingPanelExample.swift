//
//  RoomRecordingPanelExample.swift
//  Greenroom Rooms
//
//  The Recording panel drawn small from sample values, in whatever box it is given, tall or wide (day 28: what
//  "My screen"\u{2019}s editor shows for that part). A picture: it takes no press and no key, and VoiceOver passes it by.
//

import SwiftUI

struct RoomRecordingPanelExample: View {
    /// The widths it is laid out at before it is scaled to its box.
    static let tallWidth: CGFloat = 368
    static let wideWidth: CGFloat = 1200

    var body: some View {
        GeometryReader { space in
            let size = space.size
            if size.width > 0, size.height > 0 {
                let natural = size.width > size.height ? Self.wideWidth : Self.tallWidth
                let scale = size.width / natural
                if let model = Self.model {
                    RoomRecordingPanel(model: model, actions: RoomActions(), example: true) { slide }
                        .frame(width: natural, height: size.height / scale)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .clipped()
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Before a recording, a few layouts and one chosen. Made up: nothing of the open room.
    private static var model: RoomModel? {
        guard var model = SampleRoomStore(state: "room-remote-people").current else { return nil }
        model.knocks = []
        model.waiting = []
        var view = RoomRecordingView(mode: .screenAndSpeaker, screen: true,
                                     people: [.init(id: 1, name: "Priya Nair"), .init(id: 2, name: "Arun Das")])
        view.next.people = view.people.map { .init(id: $0.id, name: $0.name) }
        model.separate = view
        model.layoutPanel = nil
        return model
    }

    /// A slide with a small camera.
    private var slide: some View {
        GeometryReader { space in
            let w = space.size.width, h = space.size.height
            ZStack(alignment: .bottomTrailing) {
                Brand.act
                VStack(alignment: .leading, spacing: h * 0.07) {
                    Capsule().fill(Brand.onAct).frame(width: w * 0.5, height: h * 0.08)
                    ForEach([0.66, 0.5, 0.58], id: \.self) { part in
                        Capsule().fill(Brand.onAct.opacity(0.3)).frame(width: w * part, height: h * 0.04)
                    }
                }
                .padding(.leading, w * 0.08)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                RoomTint.sage.color.frame(width: w * 0.24, height: h * 0.24)
                    .clipShape(RoundedRectangle(cornerRadius: h * 0.03, style: .continuous))
                    .padding(w * 0.03)
            }
        }
    }
}

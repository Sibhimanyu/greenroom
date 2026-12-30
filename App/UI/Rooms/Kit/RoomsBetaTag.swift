//
//  RoomsBetaTag.swift
//  Greenroom Rooms
//
//  "Beta": on what works but is not tested enough yet. On its button and on its page.
//

import SwiftUI

struct RoomsBetaTag: View {
    var body: some View {
        Text("Beta").font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Brand.honey, in: Capsule())
    }
}

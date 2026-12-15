//
//  UnavailableNote.swift
//  Greenroom
//
//  The words a faded button gives when it is pressed: what is missing, in the one popover style (DESIGN.md "A faded
//  button says what is missing"). Kept apart from the modifier so it can be drawn on its own (the off-screen render).
//
import SwiftUI

struct UnavailableNote: View {
    let reason: String

    var body: some View {
        Text(reason)
            .font(.callout)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 230, alignment: .leading)
            .padding(6)
    }
}

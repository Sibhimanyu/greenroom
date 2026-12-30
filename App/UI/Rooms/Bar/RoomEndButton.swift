//
//  RoomEndButton.swift
//  Greenroom Rooms
//
//  End, the last thing on the room\u{2019}s toolbar, the sharing bar and the drawing tools: the word in the red of a
//  destructive press, filled only under the pointer so that it does not pull the eye from Record. It asks first
//  (`actions.askToClose`), where it was pressed.
//

import SwiftUI

struct RoomEndButton: View {
    /// Where the word has no room it gives way to an icon; the button never goes.
    var asIcon = false
    var height: CGFloat = 36
    var tipsBelow = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Group {
                if asIcon { RoomsIcon(RoomsSymbol.close) } else { Text(RoomEndRules.button).font(.rooms(.body, .semibold)).fixedSize() }
            }
            .foregroundStyle(over ? Brand.onAct : Brand.red)
            .frame(width: CGFloat(asIcon ? RoomPillRules.endIcon : RoomPillRules.endWord), height: height)
            .background(over ? Brand.red : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(RoomsAsDrawnStyle())
        .onHover { over = $0 }
        .accessibilityLabel(RoomEndRules.sentence)
        .roomsTip(RoomEndRules.sentence, above: !tipsBelow, key: .end)
    }
}

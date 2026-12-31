//
//  RoomBar.swift
//  Greenroom Rooms
//
//  The controls a bar can hold. RoomControls.swift draws them; the menus behind them are in BarMenus.swift.
//

import SwiftUI

/// What the bar holds, left to right.
enum RoomBarControl: CaseIterable, Identifiable {
    case mic, camera, share, divider, audienceScreen, questions, gap, clip, pause, record, unfold
    var id: Self { self }

    static func list(recording: Bool, folded: Bool) -> [RoomBarControl] {
        allCases.filter {
            switch $0 {
            case .clip, .pause: return recording
            case .unfold: return folded
            default: return true
            }
        }
    }
}

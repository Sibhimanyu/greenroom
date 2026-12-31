//
//  RoomLiveLayout.swift
//  Greenroom Rooms
//
//  Where the screens stand on the live page: one large, two side by side, three or four in a grid, always 16:9, with
//  room under each for its name. Pure.
//

import CoreGraphics

enum RoomLiveLayout {
    /// A screen\u{2019}s name and line under it, and what a stand or a laptop\u{2019}s foot takes.
    static let caption: CGFloat = 66
    static let gap: CGFloat = 48
    static let side: CGFloat = 40
    static let rowGap: CGFloat = 20
    /// Over the top row, for the green ring of a screen that changed.
    static let ring: CGFloat = 12

    static func cards(_ screens: [RoomLiveScreen], in stage: CGSize) -> [RoomLiveScreen: CGRect] {
        guard !screens.isEmpty, stage.width > 100, stage.height > 100 else { return [:] }
        let share: CGFloat = screens.count == 1 ? 0.52 : screens.count == 2 ? 0.41 : 0.36
        func width(_ rows: [[RoomLiveScreen]]) -> CGFloat {
            let columns = CGFloat(rows.map(\.count).max()!), n = CGFloat(rows.count)
            let across = min(stage.width * share, (stage.width - 2 * side - (columns - 1) * gap) / columns)
            let down = ((stage.height - ring - n * caption - (n - 1) * rowGap) / n) * 16 / 9
            return max(40, min(across, down).rounded(.down))
        }
        // Three or four: a grid, unless the window is so low that one row shows them much larger. A small gain is not
        // worth every screen changing places as the next one comes.
        let top = (screens.count + 1) / 2
        var rows = screens.count <= 2 ? [screens] : [Array(screens.prefix(top)), Array(screens.dropFirst(top))]
        if rows.count > 1 && width([screens]) > 1.4 * width(rows) { rows = [screens] }
        let wide = width(rows), height = (wide * 9 / 16).rounded(), n = CGFloat(rows.count)
        let tall = n * (height + caption) + (n - 1) * rowGap
        var y = ring + max(0, ((stage.height - ring - tall) / 2).rounded(.down))
        var out: [RoomLiveScreen: CGRect] = [:]
        for row in rows {
            let across = CGFloat(row.count) * wide + CGFloat(row.count - 1) * gap
            var x = ((stage.width - across) / 2).rounded()
            for screen in row {
                out[screen] = CGRect(x: x, y: y, width: wide, height: height)
                x += wide + gap
            }
            y += height + caption + rowGap
        }
        return out
    }
}

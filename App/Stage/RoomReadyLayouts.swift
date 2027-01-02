//
//  RoomReadyLayouts.swift
//  Greenroom Rooms
//
//  The one list of ready-made layouts (plans/rooms/briefs/jan-2-one-list-of-layouts.md): each one\u{2019}s title and its
//  places, from `RoomStageLook`\u{2019}s geometry. The copy somebody makes, the button\u{2019}s drawing and the way a copy
//  behaves are read from here; `RoomAuto` says who is in them.
//
//  Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

struct RoomReadyPlace: Equatable {
    var role: RoomLayoutRole
    /// In the program\u{2019}s own picture.
    var rect: CGRect
    /// How many people it holds; nil: as a part of that role does.
    var most: Int? = nil
    var shape = LayerShape.rounded
}

enum RoomReadyLayouts {
    /// A button is 40 points high: how many of the small tiles it draws.
    static let drawnSmallMost = 4

    static func title(_ mode: RoomRecordingMode) -> String? {
        switch mode {
        case .activeSpeaker: return "Active speaker"
        case .screenAndSpeaker: return "Screen + speaker"
        case .sideBySide: return "Side by side"
        case .everyone: return "Gallery"
        case .screenOnly: return "Screen only"
        case .justMe: return "Just me"
        case .screenAndMe: return "Screen + me"
        case .meCorner: return "Me in the corner"
        case .auto, .audience, .person, .own: return nil
        }
    }

    private static var whole: CGRect { CGRect(origin: .zero, size: DirectorRules.programSize) }

    /// The places of `mode` with `others` besides you, back to front. `small`: false where nobody is in the small ones,
    /// so the large ones take the room. Auto and a layout that follows something have the usual start for a copy.
    static func places(_ mode: RoomRecordingMode, screen: Bool, others: Int, small: Bool = true) -> [RoomReadyPlace] {
        typealias L = RoomStageLook
        func place(_ role: RoomLayoutRole, _ rect: CGRect, _ most: Int? = nil) -> RoomReadyPlace {
            RoomReadyPlace(role: role, rect: rect, most: most)
        }
        let me = RoomReadyPlace(role: .me, rect: whole, most: 1, shape: .rectangle)
        func withScreen(_ people: [RoomLayoutRole]) -> [RoomReadyPlace] {
            [place(.screen, L.screenArea)] + zip(people, L.column(people.count)).map { place($0, $1) }
        }
        switch mode {
        case .auto, .own, .audience:
            if screen { return withScreen(others > 0 ? [.talking, .me] : [.me]) }
            let two = L.grid(2)
            return others > 0 ? [place(.talking, two[0]), place(.me, two[1])] : [RoomReadyPlace(role: .me, rect: whole, shape: .rectangle)]
        case .activeSpeaker:
            guard others > 0 else { return [me] }
            let large = place(.talking, L.large(beside: small), 1)
            return small ? [large, place(.everyone, L.columnArea, RoomAuto.sideSlots)] : [large]
        case .sideBySide:
            guard others > 0 else { return [me] }
            let two = L.pairPlaces(under: small)
            let large = [place(.talking, two[0], 1), place(.next, two[1], 1)]
            return small ? large + [place(.everyone, L.underArea, RoomAuto.underSlots)] : large
        case .screenAndSpeaker:
            return small ? [place(.screen, L.screenArea), place(.talking, L.column(1)[0], 1)] : [place(.screen, L.inside)]
        case .everyone: return [place(.everyone, L.inside, RoomAuto.everyoneSlots)]
        case .screenOnly: return [place(.screen, L.inside)]
        case .justMe: return [me]
        case .screenAndMe: return [place(.screen, L.screenArea), place(.me, L.column(1)[0])]
        case .meCorner: return [place(.screen, L.inside), place(.me, cornerPlace)]
        case .person: return [place(.talking, L.grid(1)[0])]
        }
    }

    /// You, small, in the screen\u{2019}s bottom right corner.
    private static var cornerPlace: CGRect {
        let inside = RoomStageLook.inside, width: CGFloat = 384, height: CGFloat = 216
        return CGRect(x: inside.maxX - RoomStageLook.gap - width, y: inside.maxY - RoomStageLook.gap - height,
                      width: width, height: height)
    }

    /// A ready-made layout drawn as parts of its own, as a copy of it is. The same ids every time: new ones each tick
    /// would move the boxes again and again.
    static func layout(_ mode: RoomRecordingMode) -> RoomOwnLayout {
        var parts = self.parts(of: mode, screen: true, others: 1)
        for index in parts.indices { parts[index].id = parts[index].role }
        return RoomOwnLayout(id: "ready", name: title(mode) ?? "", parts: parts)
    }

    /// What "Make a copy" starts from.
    static func parts(of mode: RoomRecordingMode, screen: Bool, others: Int) -> [RoomLayoutPart] {
        places(mode, screen: screen, others: others).map {
            var part = RoomLayoutPart(role: $0.role, rect: RoomStageLook.unit($0.rect), shape: $0.shape)
            part.most = $0.most
            return part
        }
    }

    /// The button\u{2019}s picture: every place in shares of the picture, the small ones as their single tiles.
    static func drawing(_ mode: RoomRecordingMode) -> [(role: RoomLayoutRole, rect: CGRect)] {
        places(mode, screen: true, others: RoomAuto.everyoneSlots).flatMap { place -> [(role: RoomLayoutRole, rect: CGRect)] in
            let tiles = (place.most ?? 1) > 1 ? drawnTiles(place.most ?? 1, in: place.rect) : [place.rect]
            let size = DirectorRules.programSize
            return tiles.map { (place.role, CGRect(x: $0.minX / size.width, y: $0.minY / size.height,
                                                   width: $0.width / size.width, height: $0.height / size.height)) }
        }
    }

    /// The single tiles of a part that holds `most`, in `area`, as a button draws them.
    static func drawnTiles(_ most: Int, in area: CGRect) -> [CGRect] {
        // The gallery is its own picture: all of it is drawn.
        let inside = RoomStageLook.inside
        let all = abs(area.width - inside.width) < 1 && abs(area.height - inside.height) < 1
        return RoomStageLook.grid(all ? most : min(most, drawnSmallMost), in: area)
    }

    // MARK: A copy behaves as what it is a copy of

    /// The ready-made layout `layout` is a copy of: its people parts are that one\u{2019}s, and say how many they hold. Nil
    /// for every layout kept before parts said so, and for one whose people were changed.
    static func follows(_ layout: RoomOwnLayout) -> RoomRecordingMode? {
        let people = layout.parts.filter { [.talking, .next, .everyone, .me, .second].contains($0.known) }
        guard !people.isEmpty, people.allSatisfy({ $0.most != nil }) else { return nil }
        let roles = Set(people.compactMap(\.known))
        if roles == [.talking, .next, .everyone] || roles == [.talking, .next] { return .sideBySide }
        if roles == [.talking, .everyone] { return layout.hasScreen ? nil : .activeSpeaker }
        if roles == [.talking] { return layout.hasScreen ? .screenAndSpeaker : nil }
        if roles == [.everyone] { return (people[0].most ?? 0) >= RoomAuto.everyoneSlots ? .everyone : nil }
        return nil
    }

    /// `ready`, the picture of the layout `layout` is a copy of, in the copy\u{2019}s parts.
    static func fill(_ layout: RoomOwnLayout, with ready: RoomShowing, screen: Bool) -> RoomShowing {
        var out = RoomShowing(kind: .own, layout: layout)
        func put(_ role: RoomLayoutRole, _ ids: [UInt32]) {
            guard let part = layout.parts.first(where: { $0.known == role }) else { return }
            let held = Array(ids.prefix(part.most ?? ids.count))
            guard !held.isEmpty else { return }
            out.placed[part.id] = held
            out.main += held
        }
        for part in layout.parts where (part.known == .screen && screen) || (part.known == .picture && part.picture != nil) {
            out.placed[part.id] = []
        }
        switch ready.kind {
        case .full:
            // You alone: the whole picture is you, unless the layout holds something else too.
            if layout.parts.allSatisfy({ [.talking, .next, .everyone, .screen].contains($0.known) }) { return ready }
            put(.talking, ready.main)
        case .screen: put(.talking, ready.side)
        case .large:
            put(.talking, ready.main)
            put(.everyone, ready.side)
        case .pair:
            put(.talking, Array(ready.main.prefix(1)))
            put(.next, Array(ready.main.dropFirst()))
            put(.everyone, ready.side)
        case .grid:
            put(.everyone, ready.main)
            out.more = ready.more
        case .own: return ready
        }
        return out.placed.isEmpty && layout.parts.allSatisfy({ $0.known?.isPanel != true }) ? ready : out
    }

    /// Where the parts of a copy go while its small places have nobody: where the ready-made layout puts them then.
    /// Only the parts still standing where the copy put them move.
    static func closedUp(_ layout: RoomOwnLayout, placed: [String: [UInt32]]) -> [String: UnitRect] {
        guard let mode = follows(layout) else { return [:] }
        let emptied: RoomLayoutRole
        switch mode {
        case .screenAndSpeaker: emptied = .talking
        case .activeSpeaker, .sideBySide: emptied = .everyone
        default: return [:]
        }
        guard !layout.parts.contains(where: { $0.known == emptied && placed[$0.id] != nil }) else { return [:] }
        let open = places(mode, screen: true, others: 1), closed = places(mode, screen: true, others: 1, small: false)
        func same(_ a: UnitRect, _ b: UnitRect) -> Bool {
            abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 && abs(a.w - b.w) < 0.001 && abs(a.h - b.h) < 0.001
        }
        var out: [String: UnitRect] = [:]
        for part in layout.parts {
            guard let role = part.known, let was = open.first(where: { $0.role == role }),
                  let now = closed.first(where: { $0.role == role }), same(part.rect, RoomStageLook.unit(was.rect)) else { continue }
            out[part.id] = RoomStageLook.unit(now.rect)
        }
        return out
    }
}

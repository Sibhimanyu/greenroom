// The Faces window at the size its own rules give it: 1 to 6 and 9 faces, as they open, dragged wide and dragged tall,
// only who is talking, camera off, and the smallest. Sample drawings only.
import AppKit
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)

    @MainActor func drawing(_ wide: Bool, _ size: CGSize) -> CGImage {
        ImageRenderer(content: SampleCamera(wide: wide).frame(width: size.width, height: size.height)).cgImage!
    }
    let names = ["Maya Iyer", "Ravi Kumar", "Omar Haddad", "Priya Nair", "Asha Rao", "Kiran Das", "Leo Martin",
                 "Sara Ali", "Ben Okafor"]
    let tints: [RoomTint] = [.honey, .terracotta, .oat, .wheat, .sage, .honey, .oat, .terracotta, .wheat]
    func people(_ count: Int, off: Set<Int> = []) -> [RoomPeopleScreenPerson] {
        (0..<count).map {
            RoomPeopleScreenPerson(id: "\($0)", name: names[$0], hasCamera: !off.contains($0), isTalking: $0 == 0,
                                   tint: tints[$0], isMuted: $0 == 2)
        }
    }
    let landscape = drawing(true, CGSize(width: 640, height: 360))
    let portrait = drawing(false, CGSize(width: 360, height: 640))

    @MainActor func window(_ title: String, _ count: Int, tall: Set<Int> = [], off: Set<Int> = [],
                           kept: RoomFacesKept = RoomFacesKept(), drag: (RoomWindowResizeRules.Side, CGSize)? = nil,
                           pill: RoomSeenState? = .onlyYou) -> AnyView {
        var kept = kept
        let shown = people(kept.one == true ? 1 : min(count, RoomFacesRules.most), off: off)
        var pictures: [String: CGImage] = [:]
        for (i, person) in shown.enumerated() where person.hasCamera { pictures[person.id] = tall.contains(i) ? portrait : landscape }
        let aspects = shown.map { person in
            RoomFacesRules.aspect(pictures[person.id].map { CGSize(width: $0.width, height: $0.height) })
        }
        if let drag {
            let was = RoomFacesRules.frame(kept, screen: screen, aspects: aspects)
            let now = RoomWindowResizeRules.frame(was, side: drag.0, by: drag.1, smallest: RoomFacesRules.smallest)
            RoomFacesRules.dragged(from: was, to: now, screen: screen, aspects: aspects, in: &kept)
        }
        let size = RoomFacesRules.frame(kept, screen: screen, aspects: aspects).size
        let across = RoomFacesRules.arrange(kept, screen: screen.size, aspects: aspects).across
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            Text("\(title)  \(Int(size.width))×\(Int(size.height))").font(.system(size: 12, weight: .semibold))
            FacesWindowPage(people: shown, pictures: RoomLivePictures(pictures), onlyTalking: kept.one == true, across: across,
                            more: kept.one == true ? 0 : count - shown.count)
                .environment(\.roomsSeen, pill.map { RoomsSeen(look: RoomSeenLook(pill: $0, glass: false, out: false),
                                                               press: {}, placed: { _ in }) })
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        })
    }
    @MainActor func sheet(_ name: String, _ size: CGSize, _ rows: [[AnyView]]) {
        let view = VStack(alignment: .leading, spacing: 20) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: 20) { ForEach(rows[row].indices, id: \.self) { rows[row][$0] } }
            }
        }
        .padding(20).frame(width: size.width, height: size.height, alignment: .topLeading).background(Color.gray)
        RoomsRender.write(AnyView(view), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }

    sheet("opens", CGSize(width: 2120, height: 1240), [
        [window("1, wide camera", 1), window("1, tall camera", 1, tall: [0]), window("2", 2), window("3", 3),
         window("3, all tall", 3, tall: [0, 1, 2])],
        [window("4", 4), window("5", 5), window("6, mixed, one off", 6, tall: [1], off: [4]), window("9", 9)],
    ])
    // Dragged wide by the bottom right corner, then dragged tall.
    let wide: (RoomWindowResizeRules.Side, CGSize) = ([.right, .bottom], CGSize(width: 900, height: 0))
    let long: (RoomWindowResizeRules.Side, CGSize) = ([.left, .bottom], CGSize(width: -40, height: -700))
    sheet("dragged-wide", CGSize(width: 2900, height: 1500), [
        [window("1", 1, drag: (.right, CGSize(width: 200, height: 0))), window("2", 2, drag: wide),
         window("3", 3, drag: wide), window("4", 4, drag: wide)],
        [window("5", 5, drag: wide), window("6", 6, drag: wide), window("9", 9, drag: wide)],
    ])
    sheet("dragged-tall", CGSize(width: 2200, height: 1000), [
        [window("1 tall camera", 1, tall: [0], drag: long), window("2", 2, drag: long), window("3", 3, drag: long),
         window("4", 4, drag: long), window("5", 5, drag: long), window("6", 6, drag: long), window("9", 9, drag: long)],
    ])
    let small = RoomFacesKept(face: 1)
    let talking = RoomFacesKept(one: true)
    sheet("small", CGSize(width: 2160, height: 1000), [
        [window("smallest 1", 1, kept: small), window("smallest 4, +5", 9, kept: RoomFacesKept(face: 1, run: "column")),
         window("smallest, +3, shown", 9, kept: RoomFacesKept(face: 1, run: "column"), pill: .everyone),
         window("smallest, +3, still showing", 9, kept: RoomFacesKept(face: 1, run: "column"), pill: .stillShowing),
         window("smallest, +3, no pill", 9, kept: RoomFacesKept(face: 1, run: "column"), pill: nil),
         window("only talking", 4, kept: talking), window("only talking, off", 1, off: [0], kept: talking)],
    ])
}

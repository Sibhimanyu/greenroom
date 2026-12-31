// The Gallery window with 1, 2, 5, 12, 30 and 49 people, small and filling a display, paged, and shown to everyone.
// Drawn people only.
import AppKit
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])

    @MainActor func drawing(_ wide: Bool) -> CGImage {
        ImageRenderer(content: SampleCamera(wide: wide).frame(width: 640, height: 360)).cgImage!
    }
    let drawings = [drawing(false), drawing(true)]
    let names = ["Maya Iyer", "Ravi Kumar", "Omar Haddad", "Priya Nair", "Sam Lee", "Ana Cruz", "Noor Ali"]
    let tints: [RoomTint] = [.honey, .terracotta, .oat, .wheat]

    @MainActor func draw(_ file: String, _ count: Int, _ window: CGSize, number: Int = 0,
                         pill: RoomSeenState? = nil, filled: Bool = false) {
        let area = CGSize(width: window.width - 24, height: window.height - 58 - 12)
        let everyone = (0..<count).map { i in
            RoomPeopleScreenPerson(id: "\(i)", name: i == count - 1 ? "You" : "\(names[i % names.count])",
                                   hasCamera: i % 4 != 3, isTalking: i == 1 || count == 1, tint: tints[i % 4],
                                   isMuted: i % 5 == 2, isYou: i == count - 1)
        }
        let (perPage, pages) = RoomGalleryRules.paged(count, in: area)
        let shown = RoomGalleryRules.page(everyone, number, of: perPage)
        var pictures: [String: CGImage] = [:]
        for (i, person) in shown.enumerated() where person.hasCamera { pictures[person.id] = drawings[i % 2] }
        let page = GalleryWindowPage(model: RoomModel(room: SavedRoom(name: "Tuesday room")), people: shown,
                                     pictures: RoomLivePictures(pictures), page: number, pages: pages, perPage: perPage, filled: filled)
            .environment(\.roomsSeen, pill.map { RoomsSeen(look: RoomSeenLook(pill: $0, glass: false, out: false),
                                                           press: {}, placed: { _ in }) })
        RoomsRender.write(AnyView(page), size: window, dark: false, to: out.appendingPathComponent(file))
    }

    for count in [1, 2, 5, 12, 30, 49] {
        draw("gallery-\(count).png", count, RoomGalleryRules.size)
        draw("gallery-\(count)-full.png", count, CGSize(width: 1440, height: 875), filled: true)
    }
    draw("gallery-49-smallest.png", 49, RoomGalleryRules.smallest)
    draw("gallery-30-page2.png", 30, RoomGalleryRules.size, number: 1, pill: .onlyYou)
    draw("gallery-5-tall.png", 5, CGSize(width: 320, height: 760), pill: .everyone)
}

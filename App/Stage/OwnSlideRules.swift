//
//  OwnSlideRules.swift
//  Greenroom
//
//  The host's own slides in the Stage console (docs/specs/stage-mode.md S15): which files are slides, what each card is
//  called, which one is on air and in which look, and what removing one does. Foundation and CoreGraphics only; the tests
//  compile this file as it is. The store is `OwnSlides`; the picture reaches the program through `PresentationFeed`.
//
import CoreGraphics
import Foundation

enum OwnSlideRules {

    /// A tall picture (a phone screenshot) is put on a 16:9 black canvas, so a question or join card over it is drawn at the
    /// screen's size and not at the narrow picture's. Nil: wide enough as it is (4:3 and wider).
    static func canvas(for size: CGSize) -> CGSize? {
        guard size.width > 0, size.height > 0, size.width / size.height < 4.0 / 3 - 0.01 else { return nil }
        return CGSize(width: (size.height * 16 / 9).rounded(), height: size.height)
    }

    /// One saved slide: its card's name and the file (inside the store's folder) holding its picture.
    struct Item: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var file: String
    }

    /// The screen source when it is one of the host's own slides (S15.8). Nil (kept outside) means the presenter's screen.
    /// Layouts are another choice altogether: a slide never changes the layout and a layout never changes the slide.
    struct OnAir: Equatable {
        var id: String
    }

    /// The id of the first card of the screen row: whatever the presenter is sharing. Also the co-host wire's `slideId`.
    static let presenterID = "presenter"
    static let presenterTitle = "Presenter\u{2019}s screen"

    // MARK: Files

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif"]
    static let pdfExtension = "pdf"

    static func accepts(fileExtension: String) -> Bool {
        let e = fileExtension.lowercased()
        return imageExtensions.contains(e) || e == pdfExtension
    }

    static func isPDF(fileExtension: String) -> Bool { fileExtension.lowercased() == pdfExtension }

    /// "Intro.png" becomes "Intro"; a name with nothing in it becomes "Slide".
    static func baseName(fileName: String) -> String {
        let name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = (name as NSString).deletingPathExtension
        // ".png" has no name of its own (it reads as a hidden file, so the extension would stay).
        return (stem.isEmpty || stem == name && name.hasPrefix(".")) ? "Slide" : stem
    }

    /// One page keeps the name; a PDF of several pages is "Intro \u{00B7} 1", "Intro \u{00B7} 2", ...
    static func names(base: String, pages: Int) -> [String] {
        guard pages > 1 else { return [base] }
        return (1...pages).map { "\(base) \u{00B7} \($0)" }
    }

    /// A PDF page drawn at most this big, whole (the program is 1920 x 1080).
    static let drawBox = CGSize(width: 1920, height: 1080)

    /// The pixel size of a page that fits inside `box`, keeping its shape; a page with no size is the box's shape.
    static func fitSize(page: CGSize, in box: CGSize = drawBox) -> CGSize {
        guard page.width > 0, page.height > 0 else { return box }
        let scale = min(box.width / page.width, box.height / page.height)
        return CGSize(width: max((page.width * scale).rounded(), 1), height: max((page.height * scale).rounded(), 1))
    }

    // MARK: Cards

    struct Card: Equatable, Identifiable {
        var id: String
        var title: String
        /// This is the screen source (lit in the console and the co-host page; the room screen shows it too).
        var onAir: Bool
        /// The presenter's screen card: first in the row, never removed.
        var isPresenter: Bool = false
        /// Hot switch (stage-webrtc S28): the presenter slot this card is (1 to 4), nil for the single presenter's card and for slides.
        var slot: Int? = nil
        /// A presenter who is connected but not the one feeding the recording and the room (its card says "Standby · not in the recording").
        var standby: Bool = false
        /// The presenter's own name (a person), for the crew snapshot; nil on slides and when the presenter has none yet.
        var person: String? = nil
    }

    /// The screen row: the presenter's screen first, then the host's own slides. Exactly one is `onAir`.
    static func cards(_ items: [Item], onAir: OnAir?) -> [Card] {
        cards(items, onAir: onAir, presenters: [], presenterOnAir: nil)
    }

    /// The same with several presenters let in (the room screen is drawn by this Mac): one card per presenter, in slot order, each
    /// named by its person and with a live picture; the one on air is lit while the presenter is the screen source, and the others
    /// say they stand by. With fewer than two presenters it is the single "Presenter's screen" card, as ever.
    static func cards(_ items: [Item], onAir: OnAir?, presenters: [HotSwitchRules.Tile], presenterOnAir: Int?) -> [Card] {
        let live = onAir.flatMap { current in items.contains { $0.id == current.id } ? current : nil }
        let own = items.enumerated().map { index, item in
            Card(id: item.id, title: displayTitle(item.name, position: index + 1), onAir: live?.id == item.id)
        }
        guard presenters.count >= 2 else {
            let who = presenters.first.map(\.title).flatMap { $0.isEmpty ? nil : $0 }
            return [Card(id: presenterID, title: presenterTitle, onAir: live == nil, isPresenter: true, person: who)] + own
        }
        let cards = presenters.map { t in
            Card(id: HotSwitchRules.role(slot: t.slot), title: t.title, onAir: live == nil && t.onAir, isPresenter: true, slot: t.slot, standby: !t.onAir, person: t.title)
        }
        return cards + own
    }

    /// Whether a card id is one of the presenter cards (`presenter`, `presenter2` ...).
    static func isPresenterCard(_ id: String) -> Bool { HotSwitchRules.slot(role: id) != nil }

    /// A clean card name: a random hash prefix ("32210dd9f484-IMG_1586") and any extension are dropped; a name that then
    /// means nothing ("", hex or digits only, "Slide") is "Slide 3" by its place in the row.
    static func displayTitle(_ name: String, position: Int) -> String {
        var t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dot = t.lastIndex(of: "."), accepts(fileExtension: String(t[t.index(after: dot)...])) { t = String(t[..<dot]) }
        if let dash = t.firstIndex(where: { $0 == "-" || $0 == "_" }), dash != t.startIndex {
            let head = t[..<dash]
            if head.count >= 8, head.allSatisfy(\.isHexDigit), t.index(after: dash) < t.endIndex { t = String(t[t.index(after: dash)...]) }
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let meaningless = t.isEmpty || t.lowercased() == "slide" || (t.count >= 8 && t.allSatisfy(\.isHexDigit)) || t.allSatisfy(\.isNumber)
        return meaningless ? "Slide \(position)" : t
    }

    // MARK: Choosing

    /// Pressing the presenter's card makes the presenter's screen the source; pressing a slide makes that slide the source.
    /// Nothing here knows about layouts.
    static func picking(_ id: String, current: OnAir?) -> OnAir? {
        if isPresenterCard(id) { return nil }
        if let current, current.id == id { return current }
        return OnAir(id: id)
    }

    /// Removing a slide: it leaves the list, and if it was the source the screen goes back to the presenter's.
    static func removing(_ id: String, from items: [Item], onAir: OnAir?) -> (items: [Item], onAir: OnAir?) {
        (items.filter { $0.id != id }, onAir?.id == id ? nil : onAir)
    }

    /// A slide whose file is gone is dropped from the list when it loads.
    static func keeping(_ items: [Item], existing: Set<String>) -> [Item] {
        items.filter { existing.contains($0.file) }
    }

    // MARK: Words

    static let addTitle = "Add slide"
    static let addHelp = "Adds your own pictures or a PDF (one slide per page). Drop them on this row too."
    static let removeTitle = "Remove"
    static func cardHelp(_ title: String) -> String { "Shows \u{201C}\(title)\u{201D} on the screen, in the recording and in the room." }
    static let presenterHelp = "Shows whatever the presenter is sharing on the screen."
    static let rowTitle = "Screen"
    static let layoutsRowTitle = "Layout"
}

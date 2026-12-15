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

    /// One saved slide: its card's name and the file (inside the store's folder) holding its picture.
    struct Item: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var file: String
    }

    /// The slide on air and its look. Nil (kept outside) means the presenter's slides or a layout card is on air.
    struct OnAir: Equatable {
        var id: String
        /// False: the slide fills the picture. True: the slide with the host's camera in the corner.
        var withCamera: Bool
    }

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
        var onAir: Bool
        /// The slide is on air with the host's camera in the corner.
        var withCamera: Bool
    }

    static func cards(_ items: [Item], onAir: OnAir?) -> [Card] {
        items.map { item in
            let live = onAir?.id == item.id
            return Card(id: item.id, title: item.name, onAir: live, withCamera: live && onAir?.withCamera == true)
        }
    }

    /// The layout cards are lit only while no own slide is on air.
    static func layoutSelected(_ selected: Bool, onAir: OnAir?) -> Bool { selected && onAir == nil }

    // MARK: Choosing

    /// Pressing a card puts that slide on air full; pressing the one already on air changes nothing (its look stays).
    static func picking(_ id: String, current: OnAir?) -> OnAir {
        if let current, current.id == id { return current }
        return OnAir(id: id, withCamera: false)
    }

    /// The small camera option on the on-air card: full <-> with my camera.
    static func togglingCamera(_ current: OnAir?) -> OnAir? {
        guard var next = current else { return nil }
        next.withCamera.toggle()
        return next
    }

    /// Whether the program draws the slide alone (no camera piece).
    static func drawsAlone(_ onAir: OnAir?) -> Bool { onAir.map { !$0.withCamera } ?? false }

    /// What the program draws while an own slide is (or is not) on air (S15.4).
    enum Look: Equatable {
        /// No own slide: the usual layouts.
        case off
        /// The slide alone.
        case alone
        /// The slide with the camera in the corner: always that look, whatever layout was picked last.
        case withCamera
    }

    static func look(_ onAir: OnAir?) -> Look {
        guard let onAir else { return .off }
        return onAir.withCamera ? .withCamera : .alone
    }

    /// Removing a slide: it leaves the list, and if it was on air the program goes back to the layouts.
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
    static let fullTitle = "Show full"
    static let withCameraTitle = "Show with my camera"
    static let removeTitle = "Remove"
    static let cameraOptionHelp = "Adds or takes away your camera in the corner while this slide is up."
    static func cardHelp(_ title: String) -> String { "Puts \u{201C}\(title)\u{201D} on air for everyone." }
}

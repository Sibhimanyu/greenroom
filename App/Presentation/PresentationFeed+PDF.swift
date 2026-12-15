//
//  PresentationFeed+PDF.swift
//  Greenroom
//
//  S3.1: the presenter uploads a PDF, the Mac draws each page itself (sharp, no streaming) and shows the same slide the
//  presenter's page shows. Drawn at 1920 wide for the screen slot, on a white page; every drawn page is kept so turning
//  back is instant. Safe from any thread: one lock guards the deck (PDFKit documents are not thread-safe).
//
import AppKit
import CoreImage
import Foundation
import PDFKit

/// The loaded deck and its drawn pages. Private to this file; `PresentationFeed` is the only way in.
private final class PresentationDeck: @unchecked Sendable {
    static let shared = PresentationDeck()
    private let lock = NSLock()
    private var document: PDFDocument?
    private var slideImages: [Int: CGImage] = [:]
    private var pngs: [String: Data] = [:]
    private(set) var current = 0

    var count: Int { lock.lock(); defer { lock.unlock() }; return document?.pageCount ?? 0 }

    func load(_ doc: PDFDocument) {
        lock.lock(); defer { lock.unlock() }
        document = doc; slideImages = [:]; pngs = [:]; current = 0
    }

    /// The slide drawn at the screen slot's width (cached), with the clamped index it is for.
    func screenSlide(_ index: Int) -> (index: Int, count: Int, image: CGImage)? {
        lock.lock(); defer { lock.unlock() }
        guard let doc = document, let i = PresentationRules.clampedSlide(index, count: doc.pageCount) else { return nil }
        current = i
        if let hit = slideImages[i] { return (i, doc.pageCount, hit) }
        guard let drawn = Self.draw(doc, page: i, width: PresentationRules.screenSlotWidth) else { return nil }
        slideImages[i] = drawn
        return (i, doc.pageCount, drawn)
    }

    func png(_ index: Int, width: Int) -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard let doc = document, let i = PresentationRules.clampedSlide(index, count: doc.pageCount) else { return nil }
        let w = PresentationRules.requestedWidth(width)
        let key = "\(i)@\(w)"
        if let hit = pngs[key] { return hit }
        guard let image = (w == PresentationRules.screenSlotWidth ? slideImages[i] : nil) ?? Self.draw(doc, page: i, width: w) else { return nil }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        if let data { pngs[key] = data }
        return data
    }

    /// One page on white, `width` pixels wide, the page's own shape.
    private static func draw(_ doc: PDFDocument, page index: Int, width: Int) -> CGImage? {
        guard let page = doc.page(at: index) else { return nil }
        let box = page.bounds(for: .cropBox)
        let size = PresentationRules.drawSize(page: box.size, width: width)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        // The page's own thumbnail applies its rotation and crop; it is laid over the white.
        let thumb = page.thumbnail(of: size, for: .cropBox)
        if let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        }
        return ctx.makeImage()
    }
}

extension PresentationFeed {
    /// How many slides the loaded deck has (0 before one is loaded).
    var slideCount: Int { PresentationDeck.shared.count }

    /// Loads a PDF the presenter uploaded and shows its first slide. False when the file is not a readable PDF with
    /// at least one page (the old deck, if any, stays).
    @discardableResult
    func loadPDF(at url: URL) -> Bool {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return false }
        PresentationDeck.shared.load(doc)
        goTo(slide: 0)
        return true
    }

    /// Shows slide `slide` (0-based; clamped into the deck). Nothing happens before a deck is loaded.
    func goTo(slide: Int) {
        guard let shown = PresentationDeck.shared.screenSlide(slide) else { return }
        // `current` in the status is the 1-based number the person reads.
        setSlideImage(CIImage(cgImage: shown.image), current: shown.index + 1, count: shown.count)
    }

    /// A slide as a PNG at most `maxPixelWidth` wide, for the presenter's page; nil when there is no such slide.
    func slidePNG(index: Int, maxPixelWidth: Int) -> Data? {
        PresentationDeck.shared.png(index, width: maxPixelWidth)
    }
}

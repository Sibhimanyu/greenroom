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
/// S8: two copies of the document, each behind its own lock. The screen copy draws the slide the meeting sees (`goTo`);
/// the picture copy draws the presenter page's PNGs. A slow prefetch therefore never holds a turn, and the encoding to
/// PNG happens outside both locks. Each cache keeps about a dozen pictures, least recently used out.
private final class PresentationDeck: @unchecked Sendable {
    static let shared = PresentationDeck()

    private let screenLock = NSLock()
    private var screenDoc: PDFDocument?
    private var slideImages = LRUCache<Int, CGImage>(capacity: PresentationRules.maxCachedSlides)
    private var currentIndex = 0

    private let drawLock = NSLock()
    private var pictureDoc: PDFDocument?

    private let cacheLock = NSLock()
    private var pngs = LRUCache<String, Data>(capacity: PresentationRules.maxCachedSlides)
    private var generation = 0
    private var pages = 0

    var count: Int { cacheLock.lock(); defer { cacheLock.unlock() }; return pages }

    func load(_ screen: PDFDocument, picture: PDFDocument) {
        cacheLock.lock(); generation += 1; pngs.removeAll(); pages = screen.pageCount; cacheLock.unlock()
        screenLock.lock(); screenDoc = screen; slideImages.removeAll(); currentIndex = 0; screenLock.unlock()
        drawLock.lock(); pictureDoc = picture; drawLock.unlock()
    }

    func clear() {
        cacheLock.lock(); generation += 1; pngs.removeAll(); pages = 0; cacheLock.unlock()
        screenLock.lock(); screenDoc = nil; slideImages.removeAll(); currentIndex = 0; screenLock.unlock()
        drawLock.lock(); pictureDoc = nil; drawLock.unlock()
    }

    /// The slide drawn at the screen slot's width (cached), with the clamped index it is for.
    func screenSlide(_ index: Int) -> (index: Int, count: Int, image: CGImage)? {
        screenLock.lock(); defer { screenLock.unlock() }
        guard let doc = screenDoc, let i = PresentationRules.clampedSlide(index, count: doc.pageCount) else { return nil }
        currentIndex = i
        if let hit = slideImages.value(for: i) { return (i, doc.pageCount, hit) }
        guard let drawn = Self.draw(doc, page: i, width: PresentationRules.screenSlotWidth) else { return nil }
        slideImages.set(drawn, for: i)
        return (i, doc.pageCount, drawn)
    }

    func png(_ index: Int, width: Int) -> Data? {
        let w = PresentationRules.widthBucket(PresentationRules.requestedWidth(width))
        cacheLock.lock(); let gen = generation, total = pages; cacheLock.unlock()
        guard let i = PresentationRules.clampedSlide(index, count: total) else { return nil }
        let key = "\(i)@\(w)"
        cacheLock.lock(); let hit = pngs.value(for: key); cacheLock.unlock()
        if let hit { return hit }
        drawLock.lock()
        let image = pictureDoc.flatMap { Self.draw($0, page: i, width: w) }
        drawLock.unlock()
        guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        cacheLock.lock()
        if gen == generation { pngs.set(data, for: key) }   // a deck loaded meanwhile keeps its own cache clean
        cacheLock.unlock()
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
        guard let doc = PDFDocument(url: url), doc.pageCount > 0, let second = PDFDocument(url: url) else { return false }
        PresentationDeck.shared.load(doc, picture: second)
        goTo(slide: 0)
        return true
    }

    /// S8: forgets the deck and everything drawn from it (Stop in the console, Stage mode left). The slide on the screen goes with it (the calm "stopped" card), or the last page would stay up with nothing behind it.
    func clearDeck() { forgetDeck(); if isShowingDeckSlide { presenterStopped() } }

    /// The deck alone, for a caller that clears the picture itself.
    func forgetDeck() { PresentationDeck.shared.clear() }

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

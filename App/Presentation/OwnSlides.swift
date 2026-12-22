//
//  OwnSlides.swift
//  Greenroom
//
//  The host's own slides for Stage mode (docs/specs/stage-mode.md S15): pictures and PDFs added from the console, kept in
//  Application Support/Greenroom/OwnSlides (a copy of each picture, one PNG per PDF page, and `index.json`), so they do not
//  depend on the presenter's laptop and need no network. Each is decoded ONCE (when added or loaded) to a CGImage and a
//  CIImage, so putting one on air only hands the compositor a ready picture (`PresentationFeed.setOwnSlide`). The decisions
//  (names, which is on air, remove) are `OwnSlideRules`; the coordinator (`CoordinatorController+OwnSlides`) ties the
//  slide on air to the program.
//
import AppKit
import CoreImage
import Foundation
import ImageIO
import PDFKit

@MainActor
final class OwnSlides: ObservableObject {
    static let shared = OwnSlides()

    @Published private(set) var items: [OwnSlideRules.Item] = []
    @Published private(set) var onAir: OwnSlideRules.OnAir?
    /// Small pictures for the cards.
    private(set) var thumbnails: [String: CGImage] = [:]
    private var pictures: [String: CIImage] = [:]
    private var loaded = false

    nonisolated private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Greenroom", isDirectory: true).appendingPathComponent("OwnSlides", isDirectory: true)
    }
    nonisolated private static var indexURL: URL { folder.appendingPathComponent("index.json") }

    var onAirImage: CIImage? { onAir.flatMap { pictures[$0.id] } }

    // MARK: Loading

    /// Reads the index and decodes every slide once. Safe to call again.
    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        Task.detached(priority: .utility) {
            let saved = (try? JSONDecoder().decode([OwnSlideRules.Item].self, from: Data(contentsOf: Self.indexURL))) ?? []
            let existing = Set(((try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []))
            let kept = OwnSlideRules.keeping(saved, existing: existing)
            var decoded: [(OwnSlideRules.Item, CGImage, CGImage)] = []
            for item in kept {
                if let big = Self.decode(Self.folder.appendingPathComponent(item.file), maxPixel: 1920),
                   let small = Self.downscaled(big, maxPixel: 360) { decoded.append((item, big, small)) }
            }
            await MainActor.run { [decoded] in
                // Slides added while this ran keep their place after the saved ones.
                let added = self.items
                self.items = decoded.map(\.0) + added
                for (item, big, small) in decoded { self.pictures[item.id] = CIImage(cgImage: big); self.thumbnails[item.id] = small }
            }
        }
    }

    // MARK: Adding

    /// Copies the files in (a PDF becomes one PNG per page) and lists them. Anything that is not a picture or a PDF is
    /// ignored. Decoding happens off the main thread.
    func add(_ urls: [URL]) {
        let wanted = urls.filter { OwnSlideRules.accepts(fileExtension: $0.pathExtension) }
        guard !wanted.isEmpty else { return }
        loadIfNeeded()
        Task.detached(priority: .userInitiated) {
            var made: [(OwnSlideRules.Item, CGImage, CGImage)] = []
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            for url in wanted {
                let base = OwnSlideRules.baseName(fileName: url.lastPathComponent)
                if OwnSlideRules.isPDF(fileExtension: url.pathExtension) {
                    guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { continue }
                    let names = OwnSlideRules.names(base: base, pages: doc.pageCount)
                    for index in 0..<doc.pageCount {
                        guard let page = Self.drawPage(doc, index),
                              let png = NSBitmapImageRep(cgImage: page).representation(using: .png, properties: [:]),
                              let small = Self.downscaled(page, maxPixel: 360) else { continue }
                        let id = UUID().uuidString, file = id + ".png"
                        guard (try? png.write(to: Self.folder.appendingPathComponent(file))) != nil else { continue }
                        made.append((.init(id: id, name: names[index], file: file), page, small))
                    }
                } else {
                    let id = UUID().uuidString, file = id + "." + url.pathExtension.lowercased()
                    let dest = Self.folder.appendingPathComponent(file)
                    guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { continue }
                    guard let big = Self.decode(dest, maxPixel: 1920), let small = Self.downscaled(big, maxPixel: 360) else {
                        try? FileManager.default.removeItem(at: dest); continue
                    }
                    made.append((.init(id: id, name: base, file: file), big, small))
                }
            }
            await MainActor.run { [made] in
                guard !made.isEmpty else { return }
                for (item, big, small) in made {
                    self.items.append(item)
                    self.pictures[item.id] = CIImage(cgImage: big)
                    self.thumbnails[item.id] = small
                }
                self.save()
            }
        }
    }

    // MARK: On air and removing

    /// The screen source: a slide's id, or `OwnSlideRules.presenterID` for the presenter's screen.
    func pick(_ id: String) {
        guard OwnSlideRules.isPresenterCard(id) || items.contains(where: { $0.id == id }) else { return }
        onAir = OwnSlideRules.picking(id, current: onAir)
    }

    func clearOnAir() { if onAir != nil { onAir = nil } }

    func remove(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let result = OwnSlideRules.removing(id, from: items, onAir: onAir)
        items = result.items; onAir = result.onAir
        pictures[id] = nil; thumbnails[id] = nil
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(item.file))
        save()
    }

    private func save() {
        let snapshot = items
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: Self.indexURL, options: .atomic) }
        }
    }

    // MARK: Decoding (off the main thread)

    /// The picture upright (its EXIF turn applied), at most `maxPixel` on its long side, fully decoded now.
    nonisolated private static func decode(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated private static func downscaled(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let scale = min(1, Double(maxPixel) / Double(max(image.width, image.height)))
        let w = max(Int((Double(image.width) * scale).rounded()), 1), h = max(Int((Double(image.height) * scale).rounded()), 1)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// One PDF page on white, fitted inside 1920 x 1080 with its own shape.
    nonisolated private static func drawPage(_ doc: PDFDocument, _ index: Int) -> CGImage? {
        guard let page = doc.page(at: index) else { return nil }
        let size = OwnSlideRules.fitSize(page: page.bounds(for: .cropBox).size)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        if let cg = page.thumbnail(of: size, for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        }
        return ctx.makeImage()
    }
}

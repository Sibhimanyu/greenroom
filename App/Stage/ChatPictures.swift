//
//  ChatPictures.swift
//  Greenroom
//
//  Makes the small picture a chat message shows on the recording (docs/specs/studio-recording.md, R149.5, R149.8). The
//  files come from strangers, so they are only ever read through ImageIO's thumbnailer, with a pixel limit, and never on
//  the main thread or a render queue: callers decode on a background queue, once. Foundation, CoreGraphics and ImageIO;
//  the tests compile this file as it is.
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ChatPictures {
    /// The long side of the kept picture.
    static let keptSide = 1280
    /// The tallest the decoded picture is held at (twice the tallest it draws).
    static let drawnHeight = 520
    /// A picture claiming more pixels than this is not opened.
    static let pixelLimit = 100_000_000
    /// Where pictures are made, one at a time.
    static let queue = DispatchQueue(label: "greenroom.chat.pictures", qos: .utility)

    /// The picture at `url` as the message `id` shows it; nil when it cannot be read or is too large. An animated picture
    /// gives its first frame.
    static func make(from url: URL, id: String) -> OverlayPicture? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              sizeAllowed(source), let kept = thumbnail(source, side: keptSide) else { return nil }
        let png = hasAlpha(kept)
        guard let data = encoded(kept, png: png) else { return nil }
        return picture(name: OverlayRules.pictureFileName(id: id, png: png), data: data)
    }

    /// A kept picture read back from a take's chat folder.
    static func load(_ url: URL) -> OverlayPicture? {
        guard OverlayRules.isPictureFileName(url.lastPathComponent),
              let data = try? Data(contentsOf: url) else { return nil }
        return picture(name: url.lastPathComponent, data: data)
    }

    private static func picture(name: String, data: Data) -> OverlayPicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              sizeAllowed(source), let size = pixelSize(source) else { return nil }
        // Kept pictures are at most `keptSide`; one from a shared take is held to the same.
        let k = min(1, Double(keptSide) / Double(max(size.width, size.height)))
        let pixels = CGSize(width: (Double(size.width) * k).rounded(), height: (Double(size.height) * k).rounded())
        let drawn = min(1, Double(drawnHeight) / Double(pixels.height))
        guard let image = thumbnail(source, side: max(1, Int((Double(max(pixels.width, pixels.height)) * drawn).rounded()))) else { return nil }
        return OverlayPicture(name: name, pixels: pixels, image: image, data: data)
    }

    private static func pixelSize(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        // Sideways pictures (orientations 5 to 8) are upright in the thumbnail.
        let turned = (p[kCGImagePropertyOrientation] as? Int).map { $0 >= 5 } ?? false
        return turned ? (h, w) : (w, h)
    }

    private static func sizeAllowed(_ source: CGImageSource) -> Bool {
        guard let size = pixelSize(source) else { return false }
        return size.width <= pixelLimit / size.height
    }

    private static func thumbnail(_ source: CGImageSource, side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                                        kCGImageSourceShouldCacheImmediately: true,
                                                        kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    private static func encoded(_ image: CGImage, png: Bool) -> Data? {
        let data = NSMutableData()
        let type = (png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let out = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }
}

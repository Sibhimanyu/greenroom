//
//  TakeLookCopy.swift
//  Greenroom
//
//  A take keeps a copy of the background picture it was made with, in its layers folder, so editing it later does not use
//  whatever picture is chosen by then. A take without one (an older take) finds the picture by its key, as before.
//

import CoreImage
import Foundation
import ImageIO

enum TakeLookCopy {
    /// `look-<key>.<ext>`: the key as the take's timeline records it.
    private static func name(_ key: String) -> String { "look-" + key.replacingOccurrences(of: "/", with: "-") }

    static func url(_ key: String, in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == name(key) }
    }

    /// Copies `source` into the take. Once per key: the first copy is the picture the take was made with.
    static func keep(_ key: String, from source: URL?, in folder: URL) {
        guard !key.isEmpty, let source, url(key, in: folder) == nil else { return }
        let ext = source.pathExtension.isEmpty ? "img" : source.pathExtension
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent("\(name(key)).\(ext)"))
    }

    /// Read as the live picture is (`CameraBackgroundLibrary.image`): upright, no wider than the stage.
    static func image(_ key: String, in folder: URL) -> CIImage? {
        guard !key.isEmpty, let file = url(key, in: folder), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let made = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1920] as CFDictionary) else { return nil }
        return CIImage(cgImage: made)
    }
}

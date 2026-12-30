//
//  SaveSheetRules.swift
//
//  The Save sheet as pure rules (Foundation only, Tests/SaveSheetRulesTests.swift,
//  docs/specs/editor-redesign.md R51 to R54): the "For" choice and what it means for the
//  codec and the size, the size the file will be, the encoder's bitrate and the size
//  estimate that comes from it, and the words. `ExportOptionsSheet` draws it;
//  `FastExportEngine` uses the same size and bitrate, so the estimate is not a guess about
//  a different encoder.
//
import Foundation

/// R51: what the video is being saved for. Each is a codec and a size limit.
enum SaveFor: String, CaseIterable, Identifiable, Equatable {
    case sharing, bestQuality, smallFile

    var id: String { rawValue }
    static let defaultChoice: SaveFor = .sharing

    var title: String {
        switch self {
        case .sharing: "Sharing"
        case .bestQuality: "Best quality"
        case .smallFile: "Small file"
        }
    }

    /// The shorter side of the picture is brought down to this (never up); nil keeps the recorded size.
    var maxHeight: Int? {
        switch self {
        case .sharing: 1080
        case .bestQuality: nil
        case .smallFile: 720
        }
    }

    var hevc: Bool { self == .smallFile }

    /// R52: what it gives, then the size in plain words ("1.1 GB", nil while it is being worked out).
    func line(estimate: String?) -> String {
        let what: String
        switch self {
        case .sharing: what = "Sharing: up to 1080p, plays everywhere."
        case .bestQuality: what = "Best quality: the size it was recorded at."
        case .smallFile: what = "Small file: up to 720p, easiest to keep and send."
        }
        guard let estimate else { return what }
        return "\(what) About \(estimate)."
    }

    /// Which choice a format and size amount to; nil when they were set by hand under "Format and size".
    static func matching(hevc: Bool, mov: Bool, maxHeight: Int?) -> SaveFor? {
        guard !mov else { return nil }
        return allCases.first { $0.hevc == hevc && $0.maxHeight == maxHeight }
    }
}

enum SaveSizing {
    /// Bits per pixel per second the recorder's encoder aims for (H.264), with a floor so small pictures stay clean.
    static let bitsPerPixel = 0.8
    static let h264Floor = 3_000_000
    /// HEVC holds the same picture in about 60% of the bits.
    static let hevcShare = 0.6
    static let hevcFloor = 1_500_000
    static let audioBitrate = 128_000

    /// R53: the size of the saved picture: the source with its shorter side limited to `maxHeight`, never grown,
    /// both sides even (the encoders want that).
    static func outputSize(width: Double, height: Double, maxHeight: Int?) -> (width: Int, height: Int) {
        var w = width, h = height
        if let maxHeight, min(w, h) > Double(maxHeight) {
            let scale = Double(maxHeight) / min(w, h)
            w *= scale
            h *= scale
        }
        func even(_ value: Double) -> Int { max(2, Int(value.rounded()) / 2 * 2) }
        return (even(w), even(h))
    }

    /// R53: the encoder's average bitrate for a picture of this size.
    static func bitrate(width: Int, height: Int, hevc: Bool) -> Int {
        let pixels = Double(width) * Double(height)
        if hevc { return max(hevcFloor, Int(pixels * bitsPerPixel * hevcShare)) }
        return max(h264Floor, Int(pixels * bitsPerPixel))
    }

    /// R54: the file's size: the encoder's bitrate and the audio's, over the length.
    static func estimatedBytes(width: Double, height: Double, hevc: Bool, seconds: Double, hasAudio: Bool,
                               maxHeight: Int? = nil) -> Int64 {
        guard seconds > 0 else { return 0 }
        let size = outputSize(width: width, height: height, maxHeight: maxHeight)
        let bits = bitrate(width: size.width, height: size.height, hevc: hevc) + (hasAudio ? audioBitrate : 0)
        return Int64(Double(bits) * seconds / 8)
    }
}

enum SaveWords {
    /// "1.1 GB", "480 MB".
    static func size(bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

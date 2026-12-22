//
//  LabSessionDetails.swift
//
//  What the Sessions browse grid draws that needs the recordings opened: the first screen of each device (the mosaic) and
//  the session's length (its takes added up). Read in the background, once per session, and kept in memory. The words
//  around them are `LabSessionBrowseRules`.
//
import AVFoundation
import AppKit
import Foundation

struct LabSessionDetail {
    /// The first screens, one per device (up to four), small.
    var images: [CGImage] = []
    var seconds: Int?
}

enum LabSessionDetailLoader {
    static let thumbnailWidth = 360

    static func load(folder: URL, file: LabSessionFile, takes: [String]) async -> LabSessionDetail {
        var detail = LabSessionDetail()
        let folderNames = LabTakeFiles.folderNames(for: file.devices.map(\.name))
        var total = 0.0
        for (index, take) in takes.enumerated() {
            let contents = LabTakeLoader.load(takeName: take, in: folder, deviceFolders: folderNames)
            var longest = 0.0
            for device in contents.devices {
                guard let url = device.screenFile else { continue }
                let asset = AVURLAsset(url: url)
                if let d = try? await asset.load(.duration), d.isNumeric { longest = max(longest, d.seconds) }
                if index == 0, detail.images.count < 4, let image = await firstFrame(of: asset) { detail.images.append(image) }
            }
            total += longest
        }
        detail.seconds = total > 0 ? Int(total.rounded()) : nil
        return detail
    }

    private static func firstFrame(of asset: AVURLAsset) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailWidth, height: thumbnailWidth)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        return try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
    }
}

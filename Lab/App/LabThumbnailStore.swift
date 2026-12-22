//
//  LabThumbnailStore.swift
//
//  The last picture of each device's screen, kept small on disk so the Devices page can show a tile for a laptop that is
//  not connected right now (dimmed) and a recent one for a laptop that is. The control room offers pictures as they
//  arrive; one every ten seconds is kept. Files: ~/Library/Application Support/Greenroom Lab/thumbnails/<device id>.jpg.
//
import AppKit
import CoreImage
import Foundation

final class LabThumbnailStore: @unchecked Sendable {
    static let shared = LabThumbnailStore()

    private let directory: URL
    private let lock = NSLock()
    private var lastSaved: [String: Double] = [:]
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private let queue = DispatchQueue(label: "greenroom.lab.thumbnails", qos: .utility)
    static let secondsBetween = 10.0
    static let width: CGFloat = 480

    init(directory: URL = LabIdentity.supportDirectory().appendingPathComponent("thumbnails", isDirectory: true)) {
        self.directory = directory
    }

    func url(for deviceID: String) -> URL { directory.appendingPathComponent(deviceID + ".jpg") }

    /// Any queue. Keeps the picture when the last one kept is old enough.
    func offer(_ buffer: CVPixelBuffer, device: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock()
        if let last = lastSaved[device], now - last < Self.secondsBetween { lock.unlock(); return }
        lastSaved[device] = now
        lock.unlock()
        let image = CIImage(cvPixelBuffer: buffer)
        queue.async { [self] in
            let scale = Self.width / max(1, image.extent.width)
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let data = context.jpegRepresentation(of: small, colorSpace: space, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7]) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: url(for: device), options: .atomic)
        }
    }

    func image(for deviceID: String) -> CGImage? {
        guard let data = try? Data(contentsOf: url(for: deviceID)),
              let rep = NSBitmapImageRep(data: data) else { return nil }
        return rep.cgImage
    }

    func remove(_ deviceID: String) { try? FileManager.default.removeItem(at: url(for: deviceID)) }
}

//
//  QRCodeImage.swift
//  Greenroom
//
//  Phone over wifi (R39.3): the QR code, drawn crisp. CoreImage makes the modules; they are redrawn at a whole
//  number of pixels each, with a quiet zone, black on white (a QR code has to stay high-contrast in dark mode,
//  so these two are not theme colours).
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum QRCodeImage {
    static func make(_ text: String, minimumPixels: Int = 540) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let modules = Int(out.extent.width)
        guard modules > 0, let small = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(out, from: out.extent) else { return nil }
        let quiet = 4
        let scale = max(1, Int((Double(minimumPixels) / Double(modules + quiet * 2)).rounded(.up)))
        let side = (modules + quiet * 2) * scale
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.interpolationQuality = .none
        ctx.draw(small, in: CGRect(x: quiet * scale, y: quiet * scale, width: modules * scale, height: modules * scale))
        guard let image = ctx.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: side, height: side))
    }

    /// The same picture as PNG bytes (for the presenter page's join card and the Mac's own drawing of it).
    static func pngData(_ text: String, minimumPixels: Int = 360) -> Data? {
        guard let image = make(text, minimumPixels: minimumPixels), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}

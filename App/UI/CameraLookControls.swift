//
//  CameraLookControls.swift
//  Greenroom
//
//  The camera look's controls (R49.3, R54): the background (Normal / Blur / Image) with its pictures, and
//  Mirror. One setting for the whole app (GLOSSARY.md, "Camera look"); there is no shape, size or spot.
//
import ImageIO
import SwiftUI

/// The look's bindings, as plain values so the group renders off screen with sample data.
struct CameraLookModel {
    var background: Binding<CameraBackground>
    var backgroundImage: Binding<String>
    var mirror: Binding<Bool>
    var chooseImage: () -> Void
}

/// Normal, Blur or Image behind you; with Image, the pictures to pick from.
///
/// The picture row is its own `Collapsible`, so it folds away unless Image is
/// chosen (the house rule: dependent controls hide, they are not greyed).
struct CameraBackgroundControl: View {
    @Binding var mode: CameraBackground
    @Binding var image: String
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GreenroomSegmented("Background", selection: $mode.animatedCollapse(),
                               options: [CameraBackground.normal, .blur, .image]) { option in
                switch option {
                case .normal: Text("None")
                case .blur: Text("Blur")
                case .image: Text("Image")
                }
            }
            .help("None shows your room. Blur softens everything but you. Image puts a picture behind you.")

            Collapsible(hidden: mode != .image) {
                BackgroundImageRow(selection: $image, choose: choose)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
            }
        }
    }
}

/// The bundled pictures offered here, then the user's own, then Choose.
private struct BackgroundImageRow: View {
    @Binding var selection: String
    let choose: () -> Void

    private var hasCustom: Bool { CameraBackgroundLibrary.customFileURL != nil && CameraBackgroundLibrary.isCustom(selection) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(CameraBackgroundPreset.offered) { preset in
                BackgroundThumb(url: preset.url, title: preset.label,
                                selected: CameraBackgroundPreset.shown(selection) == preset.rawValue) {
                    selection = preset.rawValue
                }
            }
            if hasCustom {
                BackgroundThumb(url: CameraBackgroundLibrary.customFileURL, title: "Yours", selected: true) {}
            }
            Button(action: choose) {
                VStack(spacing: 4) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color.secondary)
                    Text("Choose\u{2026}")
                        .font(.caption2)
                        .foregroundStyle(.primary)
                }
                .frame(width: 64, height: 40)
            }
            .greenroomTile(role: .choice(selected: false))
            .help("Use a picture of your own")
            .accessibilityLabel("Choose your own background picture")
            Spacer(minLength: 0)
        }
    }
}

/// One background picture as a small tile, on the shared choice tile (ring and checkmark) when picked.
struct BackgroundThumb: View {
    let url: URL?
    let title: String
    let selected: Bool
    /// R68.4: Home's row is narrower (the pop-out is 330 pt wide).
    var size = CGSize(width: 64, height: 40)
    var radius: CGFloat = 10
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let url, let picture = Self.thumbnail(url) {
                    Image(nsImage: picture).resizable().scaledToFill()
                } else {
                    // R68.4: a picture whose file is gone shows as missing; the drawing falls back as CameraEffects does.
                    Color.secondary.opacity(0.2)
                        .overlay { Image(systemName: "photo").font(.system(size: 12)).foregroundStyle(.tertiary) }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .greenroomTile(role: .choice(selected: selected))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Small copies, kept: a full-size JPEG is not decoded again on every
    /// redraw of the page. Keyed by file and modified time, so a new picture
    /// of the user's own replaces the old one.
    private static let cache = NSCache<NSString, NSImage>()
    private static func thumbnail(_ url: URL) -> NSImage? {
        let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(stamp)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160,
              ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(image, forKey: key)
        return image
    }
}



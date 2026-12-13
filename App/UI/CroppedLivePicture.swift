//
//  CroppedLivePicture.swift
//  Greenroom
//
//  The live Stage picture cropped to a unit rect of the canvas, for Home's preview card.
//
import SwiftUI

/// The live composite cropped to `crop` (a unit rect of the canvas), filling
/// its frame. Observes the frame feed and nothing else.
struct CroppedLivePicture: View {
    @ObservedObject var feed: ShapePreviewFeed
    let crop: CGRect

    var body: some View {
        GeometryReader { geo in
            if let frame = feed.frame {
                let canvas = PreviewFrameRules.canvasRect(frame: CGRect(origin: .zero, size: geo.size), crop: crop)
                Image(nsImage: frame)
                    .resizable()
                    .frame(width: canvas.width, height: canvas.height)
                    .offset(x: canvas.minX, y: canvas.minY)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
            }
        }
    }
}

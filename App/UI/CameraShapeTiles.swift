//
//  CameraShapeTiles.swift
//
//  The camera's shape as one row of choice tiles (Rounded, Circle, Square, Cutout, Presenter), shared by
//  Home's Camera pop-out (its Look part, R18.5) and the camera inspector in Layouts (R33). The tile is HomeTileChoiceRow's, so
//  both places look and answer the keys the same way. The caller says what a pick does.
//
import SwiftUI

struct CameraShapeTiles: View {
    let selected: WebcamShape
    var autofocus = false
    /// Layouts' inspector has room for the default; Home's 330pt panel asks for five across.
    var tileWidth: CGFloat = HomeTileMetrics.tileWidth(count: 4)
    let pick: (WebcamShape) -> Void

    /// The tile's glyph for a shape (also Home's Look dock tile).
    static func symbol(for shape: WebcamShape) -> String {
        switch shape {
        case .square: return "square"
        case .circle: return "circle"
        case .roundedRectangle: return "app"
        case .cutout, .presenterLarge: return "person.crop.rectangle"
        }
    }

    var body: some View {
        HomeTileChoiceRow(
            choices: WebcamShape.allCases.map {
                HomeTileChoice(id: $0.id, title: $0.label, symbol: Self.symbol(for: $0), selected: selected == $0)
            },
            tileWidth: tileWidth,
            autofocus: autofocus
        ) { pick(WebcamShape.allCases[$0]) }
    }
}

/// The Look part of Home's one Camera panel (R18.5): the shape, then the background (or, for Cutout and
/// Presenter, their removal). With share off the shape and removal fold away and Background stays (R18.6);
/// the values are the caller's, so they come back as they were. Plain values and bindings, so it renders off
/// screen. What shows is `CameraLookPanelRules.sections`.
struct HomeCameraLookSection: View {
    let sharing: Bool
    let shape: WebcamShape
    let pickShape: (WebcamShape) -> Void
    let look: CameraLookModel

    var body: some View {
        let sections = CameraLookPanelRules.sections(sharing: sharing, shape: shape)
        HomeTileSection(title: "Look") {
            Collapsible(hidden: !sections.contains(.shape)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Shape").font(.system(size: 11)).foregroundStyle(.secondary)
                    CameraShapeTiles(selected: shape, tileWidth: HomeTileMetrics.tileWidth(count: WebcamShape.allCases.count),
                                     pick: pickShape)
                }
            }
            Collapsible(hidden: !sections.contains(.background)) {
                CameraBackgroundControl(mode: look.background.animatedCollapse(), image: look.backgroundImage,
                                        choose: look.chooseImage)
            }
            Collapsible(hidden: !sections.contains(.removal)) {
                GreenroomSegmented("Background", selection: look.removal,
                                   options: [BackgroundRemoval.automatic, .greenScreen]) { option in
                    switch option {
                    case .automatic: Label("Remove automatically", systemImage: "wand.and.stars")
                    case .greenScreen: Label("Green screen", systemImage: "rectangle.fill")
                    }
                }
                .help("Automatic finds you in the camera and removes the rest. Green screen keys out a real green backdrop instead.")
            }
        }
    }
}

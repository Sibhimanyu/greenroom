//
//  RoomLayoutCanvas.swift
//  Greenroom Rooms
//
//  The editor's canvas: the recorded picture, large, with everything done on it. With the room open the picture is
//  the engine's own draft; else each part is a named sample tile. Over it: the chosen part's outline and corners and
//  the guides a drag holds, and "Original shape" while the part is in its picture's own. What can be done with the
//  part is in the rows under the canvas (`RoomLayoutEditorPage`).
//

import AppKit
import SwiftUI

struct RoomLayoutCanvas: View {
    @ObservedObject var editor: RoomLayoutEditorModel
    /// The engine's picture of the draft; nil draws sample tiles.
    var live: (() -> AnyView)? = nil
    /// A press on the canvas ends the typing of the name.
    var pressed: () -> Void = {}

    /// The video's own square corners, barely softened.
    static let corner: CGFloat = 4

    @State private var holding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The last few points of the magnet\u{2019}s catch and let go.
    private var ease: Animation? { reduceMotion ? nil : .easeOut(duration: 0.12) }

    private var editing: RoomLayoutEditing { editor.editing }
    private var ground: RoomGround { RoomGround(word: editing.draft.ground) }

    var body: some View {
        GeometryReader { space in
            let size = space.size
            ZStack(alignment: .topLeading) {
                ground.color ?? Brand.stageDark
                if let live { live().allowsHitTesting(false) } else { samples(size) }
                if !editing.hasParts {
                    // On its own backing: the engine's empty picture is light, the sample one dark.
                    Text(editor.request.nothingYet).font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Brand.surface, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                guides(size)
            }
            .contentShape(Rectangle())
            .gesture(drag(size))
            .clipShape(RoundedRectangle(cornerRadius: Self.corner))
            // Where the video ends, over the picture: plain on a light, a dark and an empty one.
            .overlay(RoundedRectangle(cornerRadius: Self.corner).strokeBorder(Brand.ink.opacity(0.35), lineWidth: 1.5)
                .allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(editor.request.forMine ? RoomDisplaysRules.privateHeading : editor.request.heading)
            // Over the clip: the corners of a part as large as the picture stay whole.
            .overlay(alignment: .topLeading) { outline(size) }
            .overlay(alignment: .topLeading) { accessibleParts(size) }
            .overlay(alignment: .topLeading) { shapeLabel(size) }
            .onChange(of: editing.catches) {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        .aspectRatio(editor.request.canvasShape, contentMode: .fit)
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !holding {
                    holding = true
                    pressed()
                    editor.refresh()
                    if NSApp.currentEvent?.clickCount == 2 {
                        editor.editing.pressAgain(value.startLocation, in: size, own: editor.shape(of:),
                                                  canvasShape: editor.request.canvasShape)
                    } else {
                        editor.editing.press(value.startLocation, in: size)
                    }
                }
                let held = NSEvent.modifierFlags
                editor.editing.drag(by: value.translation, in: size, snap: !held.contains(.option),
                                    own: editor.ownShape, keep: held.contains(.shift))
            }
            .onEnded { _ in
                holding = false
                editor.editing.release()
            }
    }

    // MARK: Sample tiles

    private func samples(_ size: CGSize) -> some View {
        ForEach(editing.draft.parts.filter { $0.known != nil }) { part in
            let frame = RoomLayoutEditing.frame(part.rect, in: size)
            RoomLayoutSample(part: RoomLayoutEditing.onProgram(part, shape: editor.request.canvasShape), picture: editor.pictures.first { RoomPictureRules.key($0.id) == part.picture },
                             mine: editor.request.forMine)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
        }
        .animation(ease, value: editing.turns)
        .id(reduceMotion ? editor.tidies : 0)
        .transition(.opacity)
        .accessibilityHidden(true)
    }

    // MARK: The chosen part

    @ViewBuilder private func outline(_ size: CGSize) -> some View {
        if let part = editing.part {
            let frame = RoomLayoutEditing.frame(part.rect, in: size)
            ZStack(alignment: .topLeading) {
                Rectangle().strokeBorder(Brand.act, lineWidth: 2)
                    // The green line is lost on a dark ground: its light edge is wider there.
                    .background(Rectangle().strokeBorder(Brand.surface.opacity(ground.isDark ? 1 : 0.8),
                                                         lineWidth: ground.isDark ? 2 : 1).padding(ground.isDark ? -2 : -1))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                ForEach(Array(RoomLayoutCorner.allCases.enumerated()), id: \.offset) { _, corner in
                    Circle().fill(Brand.surface)
                        .overlay(Circle().strokeBorder(Brand.act, lineWidth: 2))
                        .frame(width: 12, height: 12)
                        .position(corner.point(of: frame))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(ease, value: editing.turns)
        }
    }

    /// Just outside the corner that is dragged, so it covers nothing of the part, and never off the picture.
    @ViewBuilder private func shapeLabel(_ size: CGSize) -> some View {
        if let part = editing.part, editing.atOwnShape(editor.ownShape, canvasShape: editor.request.canvasShape) {
            let corner = editing.drag?.corner ?? .bottomRight
            let point = corner.point(of: RoomLayoutEditing.frame(part.rect, in: size))
            let left = corner == .topLeft || corner == .bottomLeft, top = corner == .topLeft || corner == .topRight
            Text("Original shape")
                .font(.rooms(.small)).foregroundStyle(Brand.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Brand.surface.opacity(0.94), in: Capsule())
                .position(x: min(max(point.x + (left ? 58 : -58), 58), size.width - 58),
                          y: min(max(point.y + (top ? -18 : 18), 14), size.height - 14))
                .allowsHitTesting(false)
        }
    }

    private func guides(_ size: CGSize) -> some View {
        let lines = Path { path in
            for x in editing.guidesX {
                path.move(to: CGPoint(x: x * size.width, y: 0))
                path.addLine(to: CGPoint(x: x * size.width, y: size.height))
            }
            for y in editing.guidesY {
                path.move(to: CGPoint(x: 0, y: y * size.height))
                path.addLine(to: CGPoint(x: size.width, y: y * size.height))
            }
        }
        return ZStack {
            // On a colour of the layout's own, amber needs a light line under it.
            if ground != .sand { lines.stroke(Brand.surface, lineWidth: 3) }
            lines.stroke(Brand.net, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A press that chooses the part and then changes it.
    private func act(_ id: String, _ change: @escaping (inout RoomLayoutEditing) -> Void) -> () -> Void {
        { editor.editing.choose(id); change(&editor.editing) }
    }

    /// VoiceOver: each part says its name and where it is, and can be sized, moved, ordered and removed.
    private func accessibleParts(_ size: CGSize) -> some View {
        ForEach(editing.draft.parts.filter { $0.known != nil }) { part in
            let frame = RoomLayoutEditing.frame(part.rect, in: size)
            let at = editing.draft.parts.firstIndex { $0.id == part.id } ?? 0
            Color.clear
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(part.known?.title ?? "")
                .accessibilityValue(RoomLayoutWords.place(part.rect))
                .accessibilityAddTraits(editing.chosen == part.id ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { editor.editing.choose(part.id) }
                .accessibilityActions {
                    Button("Bigger", action: act(part.id) { $0.scale(bigger: true) })
                    Button("Smaller", action: act(part.id) { $0.scale(bigger: false) })
                    Button("Move left", action: act(part.id) { $0.nudge(dx: -1, dy: 0) })
                    Button("Move right", action: act(part.id) { $0.nudge(dx: 1, dy: 0) })
                    Button("Move up", action: act(part.id) { $0.nudge(dx: 0, dy: -1) })
                    Button("Move down", action: act(part.id) { $0.nudge(dx: 0, dy: 1) })
                    if at < editing.draft.parts.count - 1 { Button("Bring up", action: act(part.id) { $0.order(1) }) }
                    if at > 0 { Button("Send down", action: act(part.id) { $0.order(-1) }) }
                    Button("Remove", action: act(part.id) { $0.remove() })
                }
        }
    }
}

/// What stands in for a part with no room open: its own name on a tile of its shape.
struct RoomLayoutSample: View {
    let part: RoomLayoutPart
    var picture: RoomPictureItem? = nil
    /// On "My screen" the screen part is the recording.
    var mine = false
    /// An example of what the part will show, drawn by the engine (set by the app); nil keeps the named tile.
    static var example: ((RoomLayoutPart) -> CGImage?)?

    private var tint: Color {
        switch part.known {
        case .screen: return Brand.paper
        case .me: return RoomTint.wheat.color
        case .second: return RoomTint.oat.color
        case .talking: return RoomTint.terracotta.color
        case .next: return RoomTint.honey.color
        default: return part.known?.isPanel == true ? Brand.surface : RoomTint.sage.color
        }
    }

    var body: some View {
        if mine && part.known == .screen {
            // The label has a strip of its own, so nothing of the panel is under it.
            VStack(spacing: 0) {
                RoomRecordingPanelExample()
                Text("Example recording panel")
                    .font(.rooms(.small, .semibold)).foregroundStyle(Brand.paper)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Brand.tagScrim, in: Capsule())
                    .padding(4)
            }
            .background(Brand.quiet)
            .clipShape(RoundedRectangle(cornerRadius: part.drawnShape == .rounded ? 8 : 0))
        } else if part.known == .picture {
            // Its picture, whole or filled as set; never an empty coloured box.
            RoomsPartPicture(url: picture?.url, whole: part.whole)
                .clipShape(part.drawnShape == .circle ? AnyShape(Circle())
                    : AnyShape(RoundedRectangle(cornerRadius: part.drawnShape == .rounded ? 12 : 0)))
        } else if let art = Self.example?(part) {
            Image(decorative: art, scale: 1).resizable()
        } else {
            named
        }
    }

    private var named: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height)
            let round = part.drawnShape == .circle
            let corner: CGFloat = part.drawnShape == .rounded ? min(14, side * 0.12) : 0
            ZStack {
                if part.drawnShape == .cutout {
                    VStack(spacing: side * 0.03) {
                        Circle().frame(width: side * 0.34, height: side * 0.34)
                        UnevenRoundedRectangle(topLeadingRadius: side * 0.4, topTrailingRadius: side * 0.4)
                            .frame(width: side * 0.8, height: side * 0.5)
                    }
                    .foregroundStyle(tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                } else {
                    (round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner))).fill(tint)
                }
                Text(part.known?.title ?? "")
                    .font(.rooms(.small, .semibold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Brand.surface.opacity(0.92), in: Capsule())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: part.known == .screen ? .topLeading : .bottom)
            }
        }
    }
}

//
//  LabTileView.swift
//
//  One tester in the control room (docs/specs/lab-ux.md, "A tile"; DESIGN.md "Panel composition"). A tile is ONE column:
//  header (status dot, tester label, device name, speaking bars), the picture (the screen with the camera inset on it),
//  and under the picture the controls drawn Zoom-style (glyph over an 11 pt caption). The picture keeps its screen's aspect;
//  the column is exactly as wide as the picture. A problem covers the picture in amber with what to do; take control draws a
//  green ring and a banner; calibration dims the picture with its progress. `LabGridRules.place` gives the sizes.
//
import AppKit
import SwiftUI

struct LabTileView: View {
    @ObservedObject var tile: LabTile
    @ObservedObject var model: LabControlRoomModel
    /// The column's size: the picture's width, and header + picture + controls tall.
    let placement: LabGridRules.Placement
    let focused: Bool
    /// Gives this laptop back; nil in off-screen renders.
    var close: (() -> Void)?
    @State private var showingLevels = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGSize = .zero

    private var picture: CGSize { placement.picture.size }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(width: picture.width, height: LabGridRules.headerHeight)
            pictureView.frame(width: picture.width, height: picture.height)
            controls.frame(width: picture.width, height: LabGridRules.controlsHeight)
            caption.frame(width: picture.width, height: LabGridRules.captionHeight, alignment: .top)
        }
        .frame(width: picture.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tile.label), \(tile.device.name)")
    }

    // MARK: Header

    private var header: some View {
        let dot = LabTileStateRules.dot(link: tile.link, problem: tile.problem)
        return HStack(spacing: 7) {
            LabStatusDot(kind: dot == .connected ? .connected : dot == .waiting ? .ready : .problem, size: 7)
                .accessibilityHidden(true)
            Text(tile.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text(tile.device.name).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            LabSpeakingBars(speaking: tile.speaking, reduceMotion: reduceMotion)
            Spacer(minLength: 4)
            if tile.talking { badge("mic.fill", "Talking") }
            if tile.inControl { badge("cursorarrow.click", "In control") }
            else if tile.controlPending { badge("cursorarrow.click", "Asking\u{2026}") }
            Button { model.focused = focused ? nil : tile.id } label: {
                Image(systemName: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 11))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(focused ? "Back to all testers (Esc)" : "Show \(tile.label) full size")
            .accessibilityLabel(focused ? "Back to all testers" : "Show \(tile.label) full size")
            if let close {
                let why = model.removeBlockReason(for: tile)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .unavailable(because: why)
                    .help(why ?? "Close \(tile.device.name)")
                    .accessibilityLabel("Close \(tile.device.name)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(LabTileStateRules.dotWords(dot) + (tile.speaking ? ", speaking" : ""))
    }

    private func badge(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.text)
    }

    // MARK: Picture

    private var pictureView: some View {
        let overlay = LabTileStateRules.overlay(link: tile.link, hasScreen: tile.hasScreen, problem: tile.problem,
                                                takeRunning: model.state.isRunning, wasConnected: tile.wasConnected)
        let reference = LabMarkRules.referenceSize(aspect: tile.screenAspect)
        let rect = CGRect(origin: .zero, size: picture)
        return ZStack(alignment: .topLeading) {
            Color.black
            if tile.hasScreen || tile.stillImage != nil {
                screen.frame(width: picture.width, height: picture.height)
                camera(in: rect)
                PenLayer(tile: tile, annotation: tile.annotation, reference: reference).frame(width: picture.width, height: picture.height)
                if tile.inControl {
                    LabControlCapture(tile: tile, model: model).frame(width: picture.width, height: picture.height)
                    Rectangle().strokeBorder(Brand.green, lineWidth: 3).allowsHitTesting(false)
                } else if !tile.drawing && !focused {
                    Color.clear.contentShape(Rectangle()).onTapGesture { model.focused = tile.id }
                }
            }
            if let overlay { problemView(overlay) }
            gazeOverlay
            if tile.inControl { banner }
            if tile.drawing { drawBar }
        }
        .frame(width: picture.width, height: picture.height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5))
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: tile.inControl)
    }

    @ViewBuilder private var screen: some View {
        if let image = tile.stillImage {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
        } else {
            LabPictureView(port: tile.screenPort)
        }
    }

    @ViewBuilder private func camera(in picture: CGRect) -> some View {
        if (tile.hasCamera || tile.stillCamera != nil) && !tile.cameraHidden {
            let r = LabCameraInsetRules.rect(in: picture, cameraAspect: tile.cameraAspect, corner: tile.cameraCorner)
            Group {
                if let image = tile.stillCamera { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                else { LabPictureView(port: tile.cameraPort, gravity: .resizeAspectFill) }
            }
            .frame(width: r.width, height: r.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.75), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
            .offset(x: r.minX + dragOffset.width, y: r.minY + dragOffset.height)
            .gesture(DragGesture()
                .onChanged { dragOffset = $0.translation }
                .onEnded { value in
                    let end = CGPoint(x: r.midX + value.translation.width, y: r.midY + value.translation.height)
                    dragOffset = .zero
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        tile.cameraCorner = LabCameraInsetRules.nearestCorner(to: end, in: picture)
                    }
                })
            .onTapGesture(count: 2) { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { tile.cameraHidden = true } }
            .help("Drag to a corner. Double-click to hide.")
            .accessibilityLabel("\(tile.label)\u{2019}s camera")
            .accessibilityHint("Drag to move it to another corner. Double-click to hide it.")
        }
    }

    private func problemView(_ o: LabTileStateRules.Overlay) -> some View {
        ZStack {
            if o.dimsPicture { Color.black.opacity(0.6) }
            VStack(spacing: 6) {
                Image(systemName: o.symbol).font(.system(size: 20)).foregroundStyle(o.isAmber ? Color.labAmber : Color.white.opacity(0.7))
                Text(o.text).font(.system(size: 12.5)).multilineTextAlignment(.center)
                    .foregroundStyle(o.isAmber ? Color(nsColor: NSColor(srgbRed: 0xF0 / 255, green: 0xB2 / 255, blue: 0x4A / 255, alpha: 1)) : Color.white.opacity(0.75))
                    .padding(.horizontal, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }

    @ViewBuilder private var gazeOverlay: some View {
        if case let .calibrating(step, total) = tile.gaze {
            ZStack {
                Color.black.opacity(0.55)
                VStack(spacing: 6) {
                    ProgressView(value: Double(step), total: Double(total)).progressViewStyle(.linear).frame(width: 140).tint(.white)
                    Text(LabGazeTileRules.progressWords(step: step, total: total)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var banner: some View {
        HStack(spacing: 6) {
            Label("You are controlling \(tile.label)\u{2019}s screen. Esc gives it back.", systemImage: "cursorarrow.click")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Brand.buttonFill))
                .allowsHitTesting(false)
            Button { model.requestFullScreen() } label: { Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.65)))
                .help("Fill your display with \(tile.label)\u{2019}s screen (\u{2303}\u{2318}F)")
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8)
    }

    private var drawBar: some View {
        AnnotationToolbarView(model: tile.annotation,
                              onWhiteboard: { tile.annotation.say("The whiteboard is Greenroom\u{2019}s; in the lab you draw over the tester\u{2019}s own screen.") },
                              onDone: { model.closeDrawing(on: tile) })
            .tint(Brand.green)
            .scaleEffect(min(1, picture.width / 580), anchor: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 6)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 4) {
            LabControlCell(symbol: tile.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", caption: tile.muted ? "Muted" : "Listen",
                           on: !tile.muted, reason: model.reason(.listen, for: tile),
                           help: tile.muted ? "Listen to \(tile.label) (M)" : "Mute \(tile.label) in this room. It is still recorded. (M)",
                           hint: "Turns \(tile.label)\u{2019}s sound on or off in this room") {
                model.setMuted(!tile.muted, on: tile)
            }
            talkCell
            LabControlCell(symbol: "pencil.tip.crop.circle", caption: "Draw", on: tile.drawing, reason: model.reason(.draw, for: tile),
                           help: "Draw on \(tile.label)\u{2019}s screen (D)", hint: "Opens the pen tools over this screen") {
                model.setDrawing(!tile.drawing, on: tile)
            }
            LabControlCell(symbol: "cursorarrow.click", caption: tile.inControl ? "Release" : "Control", on: tile.inControl || tile.controlPending,
                           reason: model.reason(.control, for: tile),
                           help: tile.inControl ? "Give control back" : "Take control of \(tile.label)\u{2019}s computer (\u{21E7}\u{2318}C)",
                           hint: "Lets you use \(tile.label)\u{2019}s mouse and keyboard") {
                model.toggleControl(on: tile)
            }
            moreMenu
        }
        .frame(maxWidth: .infinity)
    }

    private var talkCell: some View {
        let reason = model.reason(.talkFocused, for: tile)
        return LabControlCell(symbol: "mic.fill", caption: "Talk", on: tile.talking, reason: reason,
                              help: "Hold to talk to \(tile.label)" + (focused ? " (Space)" : ""),
                              hint: "Press and hold to speak to \(tile.label)", action: nil)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if reason == nil { model.beginTalk(to: tile.id) } }
                .onEnded { _ in model.endTalk() })
    }

    private var moreMenu: some View {
        let gaze = model.gazeBlockReason(for: tile)
        return Menu {
            Button { model.calibrateGaze(on: tile) } label: { Text("Calibrate Gaze (Experimental)") }
                .disabled(gaze != nil).help(gaze ?? "Nine dots on this screen; the camera becomes a gaze heatmap later")
            let levelsWhy = LabLevelRules.blockReason(name: tile.device.name, connected: tile.isConnected, levels: tile.levels)
            Button("Volume and Brightness\u{2026}") { showingLevels = true }
                .disabled(levelsWhy != nil).help(levelsWhy ?? "Set the sound and screen of this laptop")
            Button("Identify") { model.identify(tile) }
            Button(tile.cameraHidden ? "Show Camera" : "Hide Camera") { model.toggleCameraHidden(on: tile) }
                .disabled(!(tile.hasCamera || tile.stillCamera != nil))
            Divider()
            Text(tile.device.name)
        } label: {
            LabControlGlyph(symbol: "ellipsis.circle", caption: "More", on: false)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("More: volume and brightness, calibrate gaze, identify, hide camera")
        .accessibilityLabel("More for \(tile.label)")
        .popover(isPresented: $showingLevels, arrowEdge: .bottom) { LabLevelsView(tile: tile, model: model) }
    }

    // MARK: Caption under the controls

    @ViewBuilder private var caption: some View {
        if let notice = model.permissionNotice(for: tile) {
            // Something needed is off on the device: nothing else under the controls matters until it is on.
            LabSetupNotice(notice: notice, deviceName: tile.device.name, reason: model.showSetupBlockReason(for: tile)) {
                model.showSetup(on: tile)
            }
        } else if model.hasMarks(tile) {
            HStack(spacing: 6) {
                Text("Marks are on \(tile.label)\u{2019}s screen").font(.system(size: 11)).foregroundStyle(.secondary)
                Button("Clear") { model.clearMarks(on: tile) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.link)
            }
        } else if let c = LabGazeTileRules.caption(tile.gaze, label: tile.label) {
            Text(c.text).font(.system(size: 11)).foregroundStyle(c.isAmber ? Color.labAmberText : Color.secondary).lineLimit(1)
        } else {
            // Update is offered on Devices; here the button says why it waits.
            LabUpdateRow(display: model.updateDisplay(for: tile), deviceName: tile.device.name, compact: true)
        }
    }
}

/// Glyph over a caption: DESIGN.md's control cell (caption + 10 pt each side, 60 pt at least).
struct LabControlGlyph: View {
    let symbol: String
    let caption: String
    let on: Bool

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 17, weight: .regular)).frame(height: 22)
                .foregroundStyle(on ? Brand.text : Color.primary)
            Text(caption).font(.system(size: 11)).foregroundStyle(on ? Brand.text : Color.secondary).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10).frame(minWidth: 60).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Color.primary.opacity(0.08) : .clear))
        .contentShape(Rectangle())
    }
}

/// One control: the cell as a button that says why it is faded. `action` nil: the caller attaches its own gesture (hold to talk).
struct LabControlCell: View {
    let symbol: String
    let caption: String
    let on: Bool
    let reason: String?
    let help: String
    let hint: String
    var action: (() -> Void)?

    var body: some View {
        Group {
            if let action {
                Button(action: action) { LabControlGlyph(symbol: symbol, caption: caption, on: on) }.buttonStyle(.plain)
            } else {
                LabControlGlyph(symbol: symbol, caption: caption, on: on)
            }
        }
        .unavailable(because: reason)
        .help(reason ?? help)
        .accessibilityLabel(help.replacingOccurrences(of: #" \(.*\)$"#, with: "", options: .regularExpression))
        .accessibilityHint(hint)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityAddTraits(.isButton)
    }
}

struct LabSpeakingBars: View {
    let speaking: Bool
    let reduceMotion: Bool

    var body: some View {
        if speaking {
          TimelineView(.periodic(from: .now, by: 0.18)) { context in
            let phase = speaking && !reduceMotion ? Int(context.date.timeIntervalSinceReferenceDate / 0.18) : 0
            let heights = LabTileSpeechRules.barHeights(speaking: speaking, phase: phase)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(speaking ? Brand.green : Color.secondary.opacity(0.35)).frame(width: 2.5, height: heights[i])
                }
            }
            .frame(width: 12, height: 14)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: phase)
          }
          .accessibilityHidden(true)
        }
    }
}

/// The pen canvas over the picture, only taking the mouse while a drawing tool is picked.
private struct PenLayer: View {
    let tile: LabTile
    @ObservedObject var annotation: ScreenAnnotationModel
    let reference: CGSize

    var body: some View {
        let live = tile.drawing && annotation.tool != .pointer
        LabAnnotationCanvas(tile: tile, reference: reference, active: live).allowsHitTesting(live)
    }
}

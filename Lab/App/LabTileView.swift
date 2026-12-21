//
//  LabTileView.swift
//
//  One device in the control room (docs/specs/lab.md R24): the tester's screen with their camera in a corner, and under
//  it the controls for that device: audio level and mute, talk (hold to talk), pen tools, network profile, take control.
//  The same view is the grid tile and the focused (full size) view; `focused` only changes sizes and which hints show.
//
//  Look: DESIGN.md. System fonts, the 4-point scale, `sm` 6 and `md` 10 radii, Greenroom's glass for the floating pen
//  bar (`AnnotationToolbarView` draws its own), `Brand.green` for the level and the active states, never a hardcoded green.
//
import SwiftUI

struct LabTileView: View {
    @ObservedObject var tile: LabTile
    @ObservedObject var model: LabControlRoomModel
    let focused: Bool
    @State private var editingProfile = false

    var body: some View {
        VStack(spacing: 0) {
            header
            picture
            controls
        }
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text(tile.device.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            LabLinkChip(link: tile.link)
            if tile.talking {
                Label("Talking", systemImage: "mic.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.text)
            }
            if tile.inControl {
                Label("In control", systemImage: "cursorarrow.click").font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary)
            } else if tile.controlPending {
                Label("Asking\u{2026}", systemImage: "cursorarrow.click").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { model.focused = focused ? nil : tile.id } label: {
                Image(systemName: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(focused ? "Back to all devices" : "Show \(tile.device.name) full size")
            .accessibilityLabel(focused ? "Back to all devices" : "Show \(tile.device.name) full size")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    // MARK: Picture

    private var picture: some View {
        GeometryReader { proxy in
            let screen = LabGeometryRules.fit(aspect: tile.screenAspect, in: proxy.size)
            let reference = LabMarkRules.referenceSize(aspect: tile.screenAspect)
            ZStack(alignment: .topLeading) {
                Color.black
                if tile.hasScreen {
                    LabPictureView(port: tile.screenPort)
                        .frame(width: screen.width, height: screen.height)
                        .offset(x: screen.minX, y: screen.minY)
                    if tile.hasCamera {
                        let cam = LabGeometryRules.cameraRect(in: screen, cameraAspect: tile.cameraAspect)
                        LabPictureView(port: tile.cameraPort, gravity: .resizeAspectFill)
                            .frame(width: cam.width, height: cam.height)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 1))
                            .offset(x: cam.minX, y: cam.minY)
                            .allowsHitTesting(false)
                    }
                    PenLayer(tile: tile, annotation: tile.annotation, reference: reference)
                        .frame(width: screen.width, height: screen.height)
                        .offset(x: screen.minX, y: screen.minY)
                    if tile.inControl {
                        LabControlCapture(tile: tile, model: model)
                            .frame(width: screen.width, height: screen.height)
                            .offset(x: screen.minX, y: screen.minY)
                        Rectangle().strokeBorder(Brand.green, lineWidth: 3)
                            .frame(width: screen.width, height: screen.height)
                            .offset(x: screen.minX, y: screen.minY)
                            .allowsHitTesting(false)
                    } else if !tile.drawing {
                        // A click on the picture focuses the tile, unless it is already focused.
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { if !focused { model.focused = tile.id } }
                    }
                    if tile.inControl {
                        Label("You are controlling \(tile.device.name). Esc gives it back.", systemImage: "cursorarrow.click")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Brand.buttonFill))
                            .frame(maxWidth: .infinity, alignment: .bottom).frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 8)
                            .allowsHitTesting(false)
                    }
                    if tile.drawing {
                        AnnotationToolbarView(model: tile.annotation,
                                              onWhiteboard: { tile.annotation.say("The whiteboard is Greenroom\u{2019}s; in the lab you draw over the tester\u{2019}s own screen.") },
                                              onDone: { model.finishDrawing(on: tile) })
                            .tint(Brand.green)
                            .scaleEffect(min(1, proxy.size.width / 580), anchor: .top)
                            .frame(maxWidth: .infinity, alignment: .top)
                            .padding(.top, 4)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: tile.link == .connected ? "display" : "display.trianglebadge.exclamationmark")
                            .font(.system(size: 22)).foregroundStyle(.secondary)
                        Text(tile.problem ?? placeholder).font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).padding(.horizontal, 16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(focused ? nil : 16.0 / 9.0, contentMode: .fit)
        .frame(minHeight: focused ? 240 : nil)
    }

    private var placeholder: String {
        switch tile.link {
        case .connected: return "Waiting for the screen\u{2026}"
        case .ready: return "Paired and found, but not connected."
        case .notConnected: return "Not found on the lab network."
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 8) {
            Button { model.setMuted(!tile.muted, on: tile) } label: {
                Image(systemName: tile.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 18)
            }
            .buttonStyle(.plain).foregroundStyle(tile.muted ? .secondary : Brand.text)
            .help(tile.muted ? "Listen to \(tile.device.name)" : "Mute \(tile.device.name) in this room (it is still recorded)")
            .accessibilityLabel(tile.muted ? "Listen to \(tile.device.name)" : "Mute \(tile.device.name)")
            LevelMeter(level: tile.level).frame(width: focused ? 120 : 64, height: 6)

            Spacer(minLength: 4)

            talkButton
            toggle("pencil.tip.crop.circle", on: tile.drawing, help: "Draw on \(tile.device.name)\u{2019}s screen",
                   reason: tile.hasScreen ? nil : "There is no picture to draw on yet.") {
                model.setDrawing(!tile.drawing, on: tile)
            }
            networkMenu
            toggle("cursorarrow.click", on: tile.inControl || tile.controlPending, help: tile.inControl ? "Give control back" : "Take control of \(tile.device.name)",
                   reason: tile.isConnected ? (tile.hasScreen ? nil : "There is no picture to control yet.") : "\(tile.device.name) is not connected.") {
                model.setControl(!(tile.inControl || tile.controlPending), on: tile)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var talkButton: some View {
        let reason: String? = tile.isConnected ? nil : "\(tile.device.name) is not connected."
        return Label("Talk", systemImage: "mic.fill")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(tile.talking ? Color.white : Color.primary)
            .background(Capsule().fill(tile.talking ? Brand.buttonFill : Color.primary.opacity(0.08)))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if reason == nil { model.beginTalk(to: tile.id) } }
                .onEnded { _ in model.endTalk() })
            .opacity(reason == nil ? 1 : 0.45)
            .help(reason ?? "Hold to talk to \(tile.device.name)")
            .accessibilityLabel("Hold to talk to \(tile.device.name)")
            .accessibilityAddTraits(.isButton)
    }

    private var networkMenu: some View {
        Menu {
            ForEach(LabNetworkPreset.allCases) { preset in
                Button { model.setProfile(preset, on: tile) } label: {
                    if tile.choice == .preset(preset) { Label("\(preset.title) \u{00B7} \(preset.summary)", systemImage: "checkmark") }
                    else { Text("\(preset.title) \u{00B7} \(preset.summary)") }
                }
            }
            Divider()
            Button { editingProfile = true } label: {
                if case .custom(let c) = tile.choice { Label("Custom: \(c.cleanName)\u{2026}", systemImage: "checkmark") } else { Text("Custom\u{2026}") }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "network")
                Text(tile.applying ? "Applying\u{2026}" : tile.choice.title).font(.system(size: 12)).lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Network for \(tile.device.name): \(tile.choice.title). \(tile.confirmed.map { "In effect: \($0.summary)" } ?? "Not confirmed by the device yet.")")
        .sheet(isPresented: $editingProfile) {
            LabCustomProfileSheet(start: { if case .custom(let c) = tile.choice { return c } else { return .starting } }(), deviceName: tile.device.name) { profile in
                editingProfile = false
                if let profile { model.setProfile(.custom(profile), on: tile) }
            }
        }
    }

    private func toggle(_ symbol: String, on: Bool, help: String, reason: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(width: 28, height: 24)
                .background(Capsule().fill(on ? Brand.buttonFill : Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .unavailable(because: reason)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The pen canvas over the picture, only taking the mouse while a drawing tool is picked.
private struct PenLayer: View {
    let tile: LabTile
    @ObservedObject var annotation: ScreenAnnotationModel
    let reference: CGSize

    var body: some View {
        let live = tile.drawing && annotation.tool != .pointer
        // Marks stay visible after drawing is paused or closed (until Done), so the canvas is always there.
        LabAnnotationCanvas(tile: tile, reference: reference, active: live)
            .allowsHitTesting(live)
    }
}

struct LevelMeter: View {
    let level: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(Brand.green).frame(width: max(0, g.size.width * level))
            }
        }
        .accessibilityElement().accessibilityLabel("Level").accessibilityValue("\(Int(level * 100)) percent")
    }
}

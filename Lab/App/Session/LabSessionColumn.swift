//
//  LabSessionColumn.swift
//
//  CR44: with several laptops, a narrow column of them; and the chips beside the shown one's name, on its picture.
//
import SwiftUI

struct LabSessionColumn: View {
    @ObservedObject var fleet: LabControlRoomModel
    let laptops: [LabSessionSwitch]
    /// The lab's word on a laptop that records itself: "04:12", "Starting…"; nil when it does not.
    var lab: (String) -> String? = { _ in nil }
    @Binding var chosen: String
    static let width: CGFloat = 132

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                ForEach(laptops) { laptop in
                    if let tile = fleet.tile(laptop.id) {
                        LabSessionColumnRow(fleet: fleet, tile: tile, name: laptop.name, chosen: chosen == laptop.id, lab: lab(laptop.id)) { chosen = laptop.id }
                    } else {
                        row(laptop.name, dot: .waiting, words: "Connecting", chosen: chosen == laptop.id, picture: nil) { chosen = laptop.id }
                    }
                }
            }
        }
        .frame(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Laptops in this session")
    }

    private func row(_ name: String, dot: LabSessionDot, words: String, chosen: Bool, picture: AnyView?, press: @escaping () -> Void) -> some View {
        LabSessionColumnCard(name: name, dot: dot, words: words, chosen: chosen, picture: picture, press: press)
    }
}

private struct LabSessionColumnRow: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    let name: String
    let chosen: Bool
    var lab: String?
    let press: () -> Void

    var body: some View {
        let state = LabSessionRailRules.state(connected: tile.isConnected, wasConnected: tile.wasConnected, silent: tile.silentSeconds != nil,
                                              recorded: tile.recorded || lab != nil, clock: lab ?? LabConsoleRules.clock(ms: fleet.clockMs))
        LabSessionColumnCard(name: name, dot: state.dot, words: state.words, chosen: chosen,
                             picture: tile.hasScreen ? AnyView(LabPictureView(port: tile.screenPort, gravity: .resizeAspect)) : nil, press: press)
    }
}

private struct LabSessionColumnCard: View {
    let name: String
    let dot: LabSessionDot
    let words: String
    let chosen: Bool
    let picture: AnyView?
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            VStack(spacing: 6) {
                Group {
                    if let picture { picture.allowsHitTesting(false) }
                    else { Image(systemName: "laptopcomputer").foregroundStyle(LabColor.onAct.opacity(0.6)) }
                }
                .frame(maxWidth: .infinity).frame(height: 70)
                .background(LabColor.stageDark)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(name).font(.lab(.caption, .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    Text(words).font(.lab(.caption)).foregroundStyle(LabColor.muted).monospacedDigit().lineLimit(1).fixedSize()
                }
            }
            .padding(8)
            .background(chosen ? LabColor.surface : LabColor.quiet, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(chosen ? LabColor.act : .clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel([name, dot == .recording ? "recording \(words)" : dot == .ready ? "ready" : words].joined(separator: ", "))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var color: Color {
        switch dot {
        case .ready: return LabColor.live
        case .recording: return LabColor.timeDot
        case .lost, .waiting: return LabColor.muted
        }
    }
}

/// A chip on the dark card above the picture; with `action`, it can be pressed.
struct LabStageChip: View {
    enum Look { case plain, warn, red }
    var text: String
    var look: Look = .plain
    var button: String? = nil
    var help: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        if let action, button == nil {
            Button(action: action) { chip }.buttonStyle(.plain).help(help ?? text).accessibilityLabel(help.map { "\(text). \($0)" } ?? text)
        } else {
            chip.help(help ?? text)
        }
    }

    private var chip: some View {
        HStack(spacing: 8) {
            if look == .red { Circle().fill(LabColor.red).frame(width: 8, height: 8).accessibilityHidden(true) }
            Text(text).font(.lab(.small, .semibold)).lineLimit(1).monospacedDigit()
                .foregroundStyle(look == .red ? LabColor.red : look == .warn ? LabColor.amber : LabColor.ink)
            if let button, let action { Button(button, action: action).buttonStyle(.labPill(.quiet, .mini)) }
        }
        .padding(.leading, 12).padding(.trailing, button == nil ? 12 : 4)
        .frame(height: 32)
        .background(look == .red ? LabColor.redSoft : LabColor.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }
}

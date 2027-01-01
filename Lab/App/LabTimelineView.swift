//
//  LabTimelineView.swift
//
//  The player's lanes, and the keys the player takes.
//
import SwiftUI

extension LabMomentGroup {
    var color: Color {
        switch self {
        case .note: return LabColor.liveText
        case .tag: return LabColor.muted   // each tag has its own (`LabTimelineItem.color`)
        case .control: return LabColor.trackControl
        case .talk: return LabColor.trackTalk
        case .problem: return LabColor.amber
        case .other: return LabColor.muted
        case .trouble: return LabColor.muted
        case .section: return LabColor.act
        }
    }
}

extension LabTimelineItem {
    var color: Color { mark?.tag.color ?? group.color }
}

/// Sections, Marks and Voices under one playhead. Press or drag anywhere to move; a press on a section goes to where it
/// began, and on a mark to just before it. The numbers are `LabLaneRules.swift`.
struct LabTimelineView: View {
    @ObservedObject var player: LabPlayerModel

    private static let labelWidth: CGFloat = 72
    private static let laneHeight: CGFloat = 24
    private static let spacing: CGFloat = 6

    /// A lane with nothing in it is not drawn.
    private var titles: [String] { (player.sectionSpans.isEmpty ? [] : ["Sections"]) + ["Marks"] + (player.voiceBars.isEmpty ? [] : ["Voices"]) }
    private var height: CGFloat { CGFloat(titles.count) * Self.laneHeight + CGFloat(titles.count - 1) * Self.spacing }

    /// What the Marks lane shows: the moments, without speech (it has its own lane) and the section starts (theirs too).
    private var marks: [LabTimelineItem] { player.timelineItems.filter { $0.group != .section } }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                ForEach(titles, id: \.self) { Text($0).font(.lab(.caption)).foregroundStyle(LabColor.muted).frame(height: Self.laneHeight) }
            }
            .frame(width: Self.labelWidth, alignment: .leading)
            .accessibilityHidden(true)
            GeometryReader { g in track(width: g.size.width) }
        }
        .frame(height: height)
    }

    private func x(_ ms: Int, _ width: CGFloat) -> CGFloat { width * LabLaneRules.fraction(ms: ms, totalMs: player.totalMs) }

    private func ms(at x: CGFloat, _ width: CGFloat) -> Int { LabLaneRules.ms(atFraction: Double(x / max(1, width)), totalMs: player.totalMs) }

    private func track(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: Self.spacing) {
                ForEach(titles, id: \.self) { title in
                    ZStack(alignment: .leading) {
                        switch title {
                        case "Sections": sections(width)
                        case "Marks": markDots(width)
                        default: voices(width)
                        }
                    }
                    .frame(width: width, height: Self.laneHeight, alignment: .leading)
                }
            }
            // The playhead, over every lane.
            Rectangle().fill(LabColor.red).frame(width: 2, height: height + 6)
                .offset(x: min(width - 2, x(player.currentMs, width)), y: -3)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { player.seek(toMs: ms(at: $0.location.x, width)) }
            .onEnded { value in
                guard abs(value.translation.width) < 3 else { return }
                let at = ms(at: value.startLocation.x, width)
                let lane = Int(value.startLocation.y / (Self.laneHeight + Self.spacing))
                guard titles.indices.contains(lane) else { return }
                if titles[lane] == "Sections", let span = player.sectionSpans.first(where: { at >= Int($0.from * 1000) && at < Int($0.to * 1000) }) {
                    player.seek(toMs: Int((span.from * 1000).rounded()))
                } else if titles[lane] == "Marks", let item = marks.min(by: { abs($0.ms - at) < abs($1.ms - at) }), abs(x(item.ms, width) - value.startLocation.x) < 8 {
                    player.jump(to: item)
                }
            })
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue(player.timeLabel)
        .accessibilityAdjustableAction { player.skip(seconds: $0 == .increment ? 5 : -5) }
    }

    @ViewBuilder private func sections(_ width: CGFloat) -> some View {
        ForEach(player.sectionSpans, id: \.from) { span in
            let from = Int(span.from * 1000), to = Int(span.to * 1000)
            let now = player.currentMs >= from && player.currentMs < to
            let wide = max(2, x(to, width) - x(from, width) - 2)
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            let words = span.name == LabSectionRun.defaultName(span.n) ? span.name : "\(span.n). \(span.name)"
            Text(words).font(.lab(.caption, .semibold)).lineLimit(1)
                .padding(.horizontal, min(8, wide / 4))
                .frame(width: wide, height: Self.laneHeight, alignment: .leading)
                .background(LabColor.surface, in: shape)
                .overlay { if now { shape.strokeBorder(LabColor.act, lineWidth: 2) } }
                .clipShape(shape)
                .offset(x: x(from, width))
                .help(words + "  " + ChatLogRules.clock(ms: from) + " to " + ChatLogRules.clock(ms: to))
        }
    }

    @ViewBuilder private func markDots(_ width: CGFloat) -> some View {
        Rectangle().fill(LabColor.quietDeep).frame(width: width, height: 2)
        ForEach(marks) { item in
            let suggested = item.group == .trouble
            Circle().fill(suggested ? LabColor.surface : item.color)
                .overlay(Circle().strokeBorder(LabColor.ink, lineWidth: suggested ? 1 : 1.5))
                .frame(width: 12, height: 12)
                .offset(x: min(width - 12, max(0, x(item.ms, width) - 6)))
                .help(ChatLogRules.clock(ms: item.ms) + "  " + item.text + (suggested ? " (suggested)" : ""))
        }
    }

    @ViewBuilder private func voices(_ width: CGFloat) -> some View {
        Color.clear.frame(width: width)
        ForEach(player.voiceBars) { b in
            RoundedRectangle(cornerRadius: 4).fill(LabColor.controlLine)
                .frame(width: max(3, x(b.endMs, width) - x(b.startMs, width)), height: 8).offset(x: x(b.startMs, width))
        }
    }
}

/// The watch page's keys, while its window is the one typed into and no text field has the cursor.
struct LabKeyCatcher: NSViewRepresentable {
    let handle: (LabSeekRules.Key) -> Bool

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) { view.handle = handle }

    final class CatcherView: NSView {
        var handle: ((LabSeekRules.Key) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true ? nil : event }
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText), !LabMenus.shared.isOpen(in: window),
                  let key = LabSeekRules.key(code: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
                                             shift: event.modifierFlags.contains(.shift),
                                             commandOrControlOrOption: !event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                                             commandOnly: event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command)
            else { return false }
            return handle?(key) ?? false
        }
    }
}

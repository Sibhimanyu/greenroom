//
//  LabTimelineView.swift
//
//  The watch page's timeline: a ruler over lanes that share one playhead. Moments are ticks coloured by what they are
//  about, the tester's clicks show where they clicked over and over, speech (and the Mac's sound and your pointer, when
//  there are any) are bars. Press or drag anywhere to move, hover to see what is there.
//  The numbers are `LabLaneRules.swift`.
//
import SwiftUI

extension LabMomentGroup {
    var color: Color {
        switch self {
        case .note: return Brand.text
        case .tag: return Color.secondary   // each tag has its own (`LabTimelineItem.color`)
        case .control: return Color(nsColor: .systemBlue)
        case .talk: return Color(nsColor: .systemPurple)
        case .problem: return Color.labAmber
        case .other: return Color.secondary
        case .trouble: return Color.secondary
        }
    }
}

extension LabTimelineItem {
    var color: Color { mark?.tag.color ?? group.color }
}

struct LabTimelineView: View {
    @ObservedObject var player: LabPlayerModel
    @State private var hover: CGPoint?

    private enum Lane: String { case moments = "Moments", clicks = "Clicks", speech = "Speech", sound = "Mac sound", pointer = "Pointer" }

    private static let labelWidth: CGFloat = 64
    private static let gap: CGFloat = 8
    private static let rulerHeight: CGFloat = 20
    private static let laneHeight: CGFloat = 22
    private static let spacing: CGFloat = 4

    private var lanes: [Lane] {
        var out: [Lane] = [.moments]
        if !player.testerClicks.isEmpty { out.append(.clicks) }
        out.append(.speech)
        if !player.soundSpans.isEmpty { out.append(.sound) }
        if !player.observerPointer.isEmpty { out.append(.pointer) }
        return out
    }

    private var height: CGFloat { Self.rulerHeight + CGFloat(lanes.count) * (Self.laneHeight + Self.spacing) }

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            VStack(alignment: .trailing, spacing: Self.spacing) {
                Color.clear.frame(height: Self.rulerHeight)
                ForEach(lanes, id: \.self) { lane in
                    Text(lane == .sound ? LabPlatformCopy.soundLane(player.selectedFamily) : lane.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        .frame(height: Self.laneHeight)
                }
            }
            .frame(width: Self.labelWidth, alignment: .trailing)
            .accessibilityHidden(true)
            GeometryReader { g in track(width: g.size.width) }
        }
        .frame(height: height)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quinary))
    }

    private func x(_ ms: Int, _ width: CGFloat) -> CGFloat { width * LabLaneRules.fraction(ms: ms, totalMs: player.totalMs) }

    private func ms(at x: CGFloat, _ width: CGFloat) -> Int { LabLaneRules.ms(atFraction: Double(x / max(1, width)), totalMs: player.totalMs) }

    private func track(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: Self.spacing) {
                ruler(width)
                ForEach(lanes, id: \.self) { lane in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06))
                        marks(lane, width)
                    }
                    .frame(width: width, height: Self.laneHeight)
                }
            }
            // The playhead, over every lane.
            Rectangle().fill(Color.primary).frame(width: 1.5, height: height - 16)
                .offset(x: min(width - 1.5, x(player.currentMs, width)), y: 16)
            Circle().fill(Color.primary).frame(width: 7, height: 7).offset(x: x(player.currentMs, width) - 2.75, y: 12)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek(toMs: ms(at: $0.location.x, width)) })
        .onContinuousHover { phase in
            if case .active(let p) = phase { hover = p } else { hover = nil }
        }
        .overlay(alignment: .topLeading) { tip(width) }
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue(player.timeLabel)
        .accessibilityAdjustableAction { player.skip(seconds: $0 == .increment ? 5 : -5) }
    }

    private func ruler(_ width: CGFloat) -> some View {
        let step = LabSeekRules.rulerStepSeconds(totalMs: player.totalMs, maxLabels: max(3, Int(width / 72)))
        let marks = Array(stride(from: 0, through: player.totalMs / 1000, by: step))
        return ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.self) { s in
                Text(ChatLogRules.clock(ms: s * 1000)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .fixedSize().offset(x: x(s * 1000, width))
                    .opacity(x(s * 1000, width) > width - 30 ? 0 : 1)
            }
        }
        .frame(width: width, height: Self.rulerHeight, alignment: .topLeading)
    }

    @ViewBuilder private func marks(_ lane: Lane, _ width: CGFloat) -> some View {
        switch lane {
        case .moments:
            ForEach(player.timelineItems) { item in
                if item.group == .trouble {
                    // Hollow: a suggestion, not something that was logged.
                    Capsule().strokeBorder(Color.primary.opacity(0.65), lineWidth: 1).frame(width: 6, height: 18)
                        .offset(x: min(width - 6, max(0, x(item.ms, width) - 3)))
                } else {
                    let big = item.group == .note || item.group == .tag || item.group == .problem
                    Capsule().fill(item.color).frame(width: big ? 4 : 2.5, height: big ? 18 : 12)
                        .offset(x: min(width - 4, max(0, x(item.ms, width) - (big ? 2 : 1.25))))
                }
            }
        case .clicks:
            // One path, not a view per click: a long take has thousands.
            Canvas { context, size in
                for t in player.testerClicks {
                    context.fill(Path(CGRect(x: x(t, size.width), y: 5, width: 1.5, height: size.height - 10)), with: .color(.primary.opacity(0.45)))
                }
            }
        case .speech:
            ForEach(player.speechBars) { b in
                Capsule().fill(b.source == .tester ? AnyShapeStyle(Brand.green) : AnyShapeStyle(Color.secondary.opacity(0.8)))
                    .frame(width: max(2, x(b.endMs, width) - x(b.startMs, width)), height: 6).offset(x: x(b.startMs, width), y: b.source == .tester ? -4 : 4)
            }
        case .sound: spans(player.soundSpans, width, AnyShapeStyle(Color.secondary.opacity(0.7)))
        case .pointer: spans(player.observerPointerSpans, width, AnyShapeStyle(Brand.green.opacity(0.8)))
        }
    }

    private func spans(_ list: [(start: Int, end: Int)], _ width: CGFloat, _ style: AnyShapeStyle) -> some View {
        ForEach(list, id: \.start) { span in
            Capsule().fill(style).frame(width: max(2, x(span.end, width) - x(span.start, width)), height: 6).offset(x: x(span.start, width))
        }
    }

    /// What is under the pointer: the lane's thing there, else just the time.
    @ViewBuilder private func tip(_ width: CGFloat) -> some View {
        if let hover {
            let row = Int((hover.y - Self.rulerHeight - Self.spacing) / (Self.laneHeight + Self.spacing))
            let lane = hover.y > Self.rulerHeight && lanes.indices.contains(row) ? lanes[row] : nil
            let at = ms(at: hover.x, width)
            Text(words(lane, at: at, width: width)).font(.system(size: 11)).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .greenroomGlass(in: Capsule())
                .fixedSize()
                .offset(x: min(max(0, hover.x - 30), max(0, width - 220)), y: (lane == nil ? 0 : CGFloat(row) * (Self.laneHeight + Self.spacing) + Self.rulerHeight) - 24)
                .allowsHitTesting(false)
        }
    }

    private func words(_ lane: Lane?, at: Int, width: CGFloat) -> String {
        let time = ChatLogRules.clock(ms: at)
        let slack = Int(Double(player.totalMs) * 6 / Double(max(1, width)))
        switch lane {
        case .moments:
            if let item = player.timelineItems.min(by: { abs($0.ms - at) < abs($1.ms - at) }), abs(item.ms - at) <= slack {
                return ChatLogRules.clock(ms: item.ms) + "  " + item.text + (item.group == .trouble ? " (suggested)" : "")
            }
        case .clicks:
            let n = player.testerClicks.filter { abs($0 - at) <= 5000 }.count
            if n > 0 { return "\(time)  \(n) click\(n == 1 ? "" : "s") within 5 s" }
        case .speech:
            if let bar = LabLaneRules.bar(player.speechBars, atMs: at) { return time + "  " + LabLaneRules.barDetail(bar) }
        default: break
        }
        return time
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
            guard let window, event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText),
                  let key = LabSeekRules.key(code: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
                                             shift: event.modifierFlags.contains(.shift),
                                             commandOrControlOrOption: !event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                                             commandOnly: event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command)
            else { return false }
            return handle?(key) ?? false
        }
    }
}

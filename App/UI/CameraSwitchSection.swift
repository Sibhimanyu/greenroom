//
//  CameraSwitchSection.swift
//  Greenroom
//
//  Settings -> Devices -> Camera: the "switch to the camera you are facing" controls (R42.1 folded the camera cards
//  into the one camera list in `DevicesCameraSection`; what is left here is the toggle, the angle gauge, the delay and
//  the transition).
//
import SwiftUI

/// What the gauge shows.
struct CameraReading {
    var degrees: Double?
    var threshold: Double
    var status: String
    /// Which camera it is looking through, or nil when none.
    var source: String?

    var isFacing: Bool { (degrees ?? .infinity) <= threshold }
}

// MARK: - Drawing

struct FacingSwitchContent<LiveDetail: View>: View {
    @Binding var enabled: Bool
    @Binding var dwell: Double
    @Binding var transition: CameraTransition
    let reading: CameraReading
    /// R43.1: "Switches between A and B." under the switch, only while it is on.
    var note: String?
    @ViewBuilder let liveDetail: () -> LiveDetail

    var body: some View {
        Toggle("Switch to the camera you\u{2019}re facing", isOn: $enabled.animatedCollapse())
            .help("For two monitors: put a camera on each, and everyone sees whichever one you face instead of the side of your head.")

        // Off: nothing to aim or tune. The gauge, the delay and the transition only exist for the cut.
        Collapsible(hidden: !enabled) {
            VStack(alignment: .leading, spacing: 6) {
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 24) {
                    angleReading.frame(width: 300, alignment: .leading)
                    switchSettings.frame(width: 320, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 16) {
                    angleReading
                    switchSettings
                }
            }
            .padding(.vertical, 4)
            }
        }
    }

    private var angleReading: some View {
        HStack(alignment: .center, spacing: 16) {
            AngleGauge(reading: reading)
            VStack(alignment: .leading, spacing: 4) {
                Text(reading.degrees.map { "\(Int($0.rounded()))°" } ?? "—")
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(reading.isFacing ? AnyShapeStyle(Brand.text) : AnyShapeStyle(.primary))
                Text(reading.status).font(.callout.weight(.medium))
                if let source = reading.source {
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
                liveDetail()
            }
            Spacer(minLength: 0)
        }
        .help("The angle this camera reads you at. Inside the green you are facing it. Move the camera and watch the needle.")
    }

    private var switchSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Switch after").font(.callout)
                    Spacer()
                    Text(String(format: "%.1f s", dwell))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $dwell, in: 0.5...6, step: 0.5)
                    .accessibilityLabel("Switch after")
                    .accessibilityValue(String(format: "%.1f seconds", dwell))
            }
            .help("How long you must face another camera before the view cuts to it. Glances shorter than this cost nothing.")

            VStack(alignment: .leading, spacing: 4) {
                Text("Switch with").font(.callout)
                HStack(spacing: 8) {
                    ForEach(CameraTransition.allCases) { style in
                        ChoiceTile(title: style.label, selected: style == transition, badge: nil) {
                            TransitionGlyph(style: style, highlighted: style == transition)
                        } action: { transition = style }
                        .help(style == .cut ? "Instant" : "Dissolves over half a second")
                    }
                }
            }
        }
    }
}

/// Cut as two frames with a hard edge, crossfade as two overlapping.
struct TransitionGlyph: View {
    let style: CameraTransition
    let highlighted: Bool

    var body: some View {
        let tint = highlighted ? Brand.green : Color.secondary
        ZStack {
            switch style {
            case .cut:
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.35))
                    RoundedRectangle(cornerRadius: 3).fill(tint)
                }
            case .crossfade:
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.35)).offset(x: -8)
                    RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.7)).offset(x: 8)
                }
                .padding(.horizontal, 8)
            }
        }
        .frame(width: 64, height: 32)
        .accessibilityHidden(true)
    }
}

/// The angle as a needle on a half dial: 0 degrees straight up, and the green
/// wedge is "facing this camera". The number is beside it, not on it.
struct AngleGauge: View {
    let reading: CameraReading
    /// The dial runs 90 degrees each way.
    private static let span = 90.0

    var body: some View {
        let size = CGSize(width: 96, height: 56)
        Canvas { context, canvasSize in
                let centre = CGPoint(x: canvasSize.width / 2, y: canvasSize.height - 4)
                let radius = min(canvasSize.width / 2, canvasSize.height) - 6
                func arc(_ from: Double, _ to: Double) -> Path {
                    Path { path in
                        path.addArc(center: centre, radius: radius,
                                    startAngle: .degrees(-90 + from), endAngle: .degrees(-90 + to),
                                    clockwise: false)
                    }
                }
                context.stroke(arc(-Self.span, Self.span), with: .color(.secondary.opacity(0.25)),
                               style: StrokeStyle(lineWidth: 8, lineCap: .round))
                let wedge = min(reading.threshold, Self.span)
                context.stroke(arc(-wedge, wedge), with: .color(Brand.green.opacity(0.85)),
                               style: StrokeStyle(lineWidth: 8, lineCap: .round))
                if let degrees = reading.degrees {
                    // Which way the head turns is not measured, only how far,
                    // so the needle leans right.
                    let angle = Angle.degrees(-90 + min(degrees, Self.span))
                    let tip = CGPoint(x: centre.x + cos(angle.radians) * (radius - 2),
                                      y: centre.y + sin(angle.radians) * (radius - 2))
                    var needle = Path()
                    needle.move(to: centre)
                    needle.addLine(to: tip)
                    context.stroke(needle, with: .color(.primary), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                context.fill(Path(ellipseIn: CGRect(x: centre.x - 3, y: centre.y - 3, width: 6, height: 6)),
                             with: .color(.primary))
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.degrees.map { "\(Int($0.rounded())) degrees off" } ?? "No reading")
    }
}

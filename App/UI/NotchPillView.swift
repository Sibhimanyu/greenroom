//
//  NotchPillView.swift
//  Greenroom
//
//  The everyday island’s drawing (NotchStatusController owns its panel and queue).
//

import SwiftUI
import AppKit

// MARK: - The pill

struct NotchPillView: View {
    @ObservedObject var model: NotchStatusModel

    private var notchHeight: CGFloat { model.notch?.height ?? 0 }
    private var hasNotch: Bool { model.notch != nil }
    private var failed: Bool { if case .status(let p) = model.content { return p.isFailure } else { return false } }

    private var openSize: CGSize {
        let body = NotchGeometry.bodySize(for: model.content, open: model.failureOpen)
        return CGSize(width: body.width, height: notchHeight + body.height)
    }

    /// Folded: exactly the notch, or (no notch, or Reduce Motion) the open size
    /// with the fade doing the work.
    private var size: CGSize {
        if model.shown || model.reduceMotion { return openSize }
        if let notch = model.notch { return CGSize(width: notch.width, height: notch.height) }
        return openSize
    }

    private static let flareRadius: CGFloat = 11

    /// A pill (no notch) centres its row between equal top and bottom room;
    /// the notched island and an opened failure card keep it at the top.
    private var centresRow: Bool {
        let r = NotchGeometry.rowInsets(hasNotch: hasNotch, failureOpen: model.failureOpen && failed,
                                        bodyHeight: 2, rowHeight: 1)
        return r.top == r.bottom
    }

    private var shapeOpacity: Double {
        if model.shown { return 1 }
        return hasNotch && !model.reduceMotion ? 1 : 0
    }

    var body: some View {
        pill
            .id(model.settle)
            .frame(width: NotchGeometry.panelWidth + (hasNotch ? 2 * NotchGeometry.shadowInset : 0),
                   height: notchHeight + NotchGeometry.panelBodyHeight + (hasNotch ? NotchGeometry.shadowInset : 0),
                   alignment: .top)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var pill: some View {
        let dropped = !model.shown && !hasNotch && !model.reduceMotion
        let content = VStack(spacing: 0) {
            if hasNotch { Color.clear.frame(height: notchHeight) }
            row
                .id(rowKind)
                .transition(.opacity)
                .frame(height: NotchGeometry.bodySize(for: model.content, open: model.failureOpen).height,
                       alignment: centresRow ? .center : .top)
        }
        .padding(.horizontal, NotchGeometry.rowInset)
        .frame(width: size.width, height: size.height, alignment: .top)
        .opacity(model.shown ? 1 : 0)
        .animation(model.reduceMotion ? .easeInOut(duration: 0.2)
                   : .easeOut(duration: 0.18).delay(model.shown ? 0.16 : 0), value: model.shown)

        if hasNotch {
            // Flared ears only while open: folded, the island is exactly the
            // notch. The model's withAnimation drives this in step with the size.
            let flare: CGFloat = model.shown ? Self.flareRadius : 0
            let shape = IslandShape(flareRadius: flare, bottomRadius: 22)
            content
                // The words stay inside the black while it grows (owner,
                // 2026-11-16: "the text shows up before the black box
                // finishes"). Clipped here, on the content only, so the
                // island's shadow below is not clipped with it.
                .mask { shape.padding(.horizontal, -flare) }
                .background {
                    // Always one black island, like Dynamic Island: a failure
                    // speaks through its amber icon, text and button, not a
                    // second-coloured band (owner, 2026-11-14). The shape's
                    // rect is the body plus the flare each side.
                    shape.fill(Color.black)
                        .padding(.horizontal, -flare)
                        .shadow(color: .black.opacity(model.shown ? 0.4 : 0), radius: 16, y: 5)
                }
                .opacity(shapeOpacity)
        } else {
            // A pill, or a rounded card once a failure is opened to read.
            // (A rounded rectangle with half the height as radius is the capsule.)
            let shape = RoundedRectangle(cornerRadius: model.failureOpen && failed ? 22 : size.height / 2)
            content
                .background {
                    ZStack {
                        shape.fill(Color.black.opacity(0.55))
                        if failed { shape.fill(Brand.net.opacity(0.2)) }
                    }
                }
                .greenroomGlass(in: shape)
                .overlay { if failed { shape.stroke(Brand.net.opacity(0.7), lineWidth: 1) } }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .opacity(shapeOpacity)
                .offset(y: dropped ? -14 : 0)
        }
    }

    // MARK: Body row

    /// Changes when the row is another kind of thing, so the swap cross-fades.
    private var rowKind: String {
        switch model.content {
        case .none: return "none"
        case .status(let p):
            switch p {
            case .hidden: return "hidden"
            case .working: return "working"
            case .live: return "live"
            case .failed: return "failed"
            }
        case .countdown(let c): return c == .go ? "go" : "countdown"
        case .toast(let t): return "toast"  + t.id.uuidString
        case .prompt(let p): return "prompt" + p.id.uuidString
        case .room(let c): return "room" + c.key
        }
    }

    // MARK: Body row

    @ViewBuilder
    private var row: some View {
        switch model.content {
        case .none, .status(.hidden), .room:
            Color.clear
        case .countdown(let phase):
            countdownRow(phase)
        case .toast(let toast):
            toastRow(toast)
        case .prompt(let prompt):
            promptRow(prompt)
        case .status(let phase):
            statusRow(phase)
        }
    }

    @ViewBuilder
    private func statusRow(_ phase: NotchPhase) -> some View {
        switch phase {
        case .hidden:
            Color.clear
        case .working(let progress):
            HStack(spacing: 10) {
                mark
                // Swapped outright, never cross-faded: the start work keeps the
                // main thread busy, a cross-fade froze halfway, and the old and
                // new words sat on top of each other (owner, 2026-11-16).
                Text(progress.text)
                    .transaction { $0.animation = nil }
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                NotchRing(progress: progress, reduceMotion: model.reduceMotion,
                          diameter: NotchGeometry.ringDiameter(hasNotch: hasNotch))
                if progress.cancellable {
                    Button { model.onCancelStart?() } label: {
                        Text("Cancel")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Stop starting the meeting")
                    .accessibilityLabel("Cancel starting the meeting")
                }
            }
            .help(progress.detail ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Getting ready. \(progress.text) \(progress.counter)")
        case .live(let recording):
            HStack(spacing: 10) {
                mark
                HStack(spacing: 6) {
                    Circle().fill(recording ? Color.red : Brand.green).frame(width: 8, height: 8)
                    Text(NotchStatusRules.liveText(recording: recording))
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NotchStatusRules.liveText(recording: recording))
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 0) {
                failureLine(failure)
                    .frame(height: NotchGeometry.bodyHeight)
                if model.failureOpen && failure.hasMore {
                    // The whole message, Zoom's own words included. Scrolls
                    // if a long one runs past the island.
                    ScrollView {
                        Text(failure.openedText)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.automatic)
                    .padding(.leading, 23)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
            .help(model.failureOpen ? "" : failure.fullText)
        }
    }

    /// Icon, headline, Try again and the cross. The headline and its chevron
    /// open the island to the whole message, and fold it again.
    private func failureLine(_ failure: NotchFailure) -> some View {
        HStack(spacing: 10) {
                Button {
                    guard failure.hasMore else { return }
                    withAnimation(model.reduceMotion ? .easeInOut(duration: 0.2)
                                  : .spring(response: 0.35, dampingFraction: 0.85)) {
                        model.failureOpen.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Brand.net)
                        Text(failure.headline)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Brand.netText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if failure.hasMore {
                            Image(systemName: model.failureOpen ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(failure.headline)
                .accessibilityHint(failure.hasMore ? (model.failureOpen ? "Folds the message" : "Shows the whole message") : "")
                Button { model.onAction?() } label: {
                    Text(failure.actionTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Brand.net, in: Capsule())
                }
                .buttonStyle(.plain)
                Button { model.onDismiss?() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
        }
    }

    // MARK: Countdown, toast, upload prompt

    @ViewBuilder
    private func countdownRow(_ phase: CountdownPhase) -> some View {
        switch phase {
        case .tick(let n):
            HStack(spacing: 12) {
                ZStack {
                    Text("\(n)")
                        .id(n)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .transition(model.reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                }
                .frame(width: 44, height: 44)
                .animation(model.reduceMotion ? .easeInOut(duration: 0.2)
                           : .spring(response: 0.35, dampingFraction: 0.6), value: n)
                Text("Recording starts")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.onCancelCountdown?() } label: {
                    Text("Cancel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Stop the countdown. Nothing is recorded. (Esc)")
                .accessibilityLabel("Cancel recording")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Recording starts in \(n)")
        case .go:
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                Text("Recording")
                    .font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recording")
        }
    }

    private func toastRow(_ toast: IslandToast) -> some View {
        let tint: Color = {
            switch toast.kind {
            case .working, .info: return Color.white.opacity(0.7)
            case .success: return Brand.green
            case .failure: return Brand.net
            }
        }()
        return HStack(spacing: 10) {
            Image(systemName: toast.kind.symbol)
                .font(.system(size: 14))
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(toast.kind == .failure ? Brand.netText : Color.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if toast.hasDetail, let detail = toast.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture { if toast.hasAction { model.onToastTap?(toast.id) } }
        .help([toast.title, toast.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
    }

    private func promptRow(_ prompt: IslandPrompt) -> some View {
        // A confirm
        // ends something for other people: red, like Zoom's End.
        let confirm = prompt.style == .confirm
        let request = prompt.style == .request
        let warning = prompt.style == .warning
        let waiting = prompt.style == .waiting
        let hand = prompt.style == .hand
        let tint: Color = confirm ? Color(nsColor: .systemRed) : (hand ? MeetingTheme.hand : (waiting ? Brand.fill : (warning || request ? Brand.net : Brand.green)))
        return HStack(spacing: 12) {
            Image(systemName: confirm ? "phone.down.fill" : (request ? "record.circle" : (warning ? "mic.slash.fill" : (hand ? "hand.raised.fill" : waiting ? "person.crop.circle.badge.clock" : "play.rectangle.fill"))))
                .font(.system(size: confirm ? 22 : 26))
                .foregroundStyle(tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(prompt.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(request ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: request)
                Text(prompt.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(confirm ? 2 : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: confirm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let cancelTitle = prompt.cancelTitle {
                Button { model.onPromptCancel?(prompt.id) } label: {
                    Text(cancelTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
            Button { model.onNotNow?(prompt.id) } label: {
                Text(prompt.dismissTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            if let alsoTitle = prompt.alsoTitle {
                Button { model.onPromptAlso?(prompt.id) } label: {
                    Text(alsoTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button { model.onUpload?(prompt.id) } label: {
                Text(prompt.uploadTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(confirm ? Color.white : Color.black)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(tint, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .help(prompt.help ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(prompt.title) \(prompt.detail)")
    }

    private var mark: some View {
        Image("MenuBarMark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: 16)
            .foregroundStyle(Color.white)
    }
}

/// The progress ring: the share of steps settled, "3/5" inside, and a quick
/// check-tick whenever a step finishes.
private struct NotchRing: View {
    let progress: NotchProgress
    let reduceMotion: Bool
    var diameter: CGFloat = NotchGeometry.ringDiameter
    @State private var ticking = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 2.5)
            Circle().trim(from: 0, to: progress.fraction)
                .stroke(Brand.fill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            // The tick and the count take turns with no cross-fade, for the
            // same reason as the words: a fade frozen by a busy main thread
            // left "1/3" and the tick drawn over each other.
            Group {
                if ticking {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Brand.fill)
                } else {
                    Text(progress.counter)
                        .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.85))
                        .minimumScaleFactor(0.7)
                }
            }
            .transaction { $0.animation = nil }
        }
        .frame(width: diameter, height: diameter)
        .animation(.easeOut(duration: 0.25), value: progress.fraction)
        .onChange(of: progress.settled) { old, new in
            guard new > old else { return }
            ticking = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 650_000_000)
                ticking = false
            }
        }
    }
}

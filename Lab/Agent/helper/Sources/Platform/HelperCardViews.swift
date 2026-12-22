//
//  HelperCardViews.swift
//
//  What is inside the tester-screen card (SwiftUI). The glass behind it, the placement and the motion are
//  `HelperCardPresenter`'s; this is only the content, so it can also be drawn off-screen (`HelperCardRender`) for review.
//  Layout from docs/specs/lab-ux.md "On the tester's screen" and the approved mockup (.context/artifacts/lab-ux-mockup).
//
//  Always the dark colour scheme: the card is dark glass with white text whatever the system appearance, and a dark wash
//  inside it so the words stay readable over a white window. Everything is centred on one column, 8 pt grid. Lime only as a
//  fill (the ring, the check glyph), amber for the one line that is about something going wrong.
//  Reduce Motion: no rolling digits.
//
import SwiftUI

/// Where the countdown gets its time: the real clock (ticks once a second), or a fixed moment (the off-screen render).
enum CardClock: Equatable {
    case live
    case fixed(Date)
}

private extension Color {
    init(rgb: Int, alpha: Double = 1) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, opacity: alpha)
    }
}

struct TesterCardView: View {
    var card: TesterCard
    var width: CGFloat = CardRules.maxWidth
    var clock: CardClock = .live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias P = CardRules.Palette
    private var secondary: Color { Color(rgb: P.white, alpha: P.secondaryAlpha) }

    var body: some View {
        VStack(spacing: 0) {
            brandRow
            switch card {
            case .pairing(let p): pairing(p)
            case .identify(let i): identify(i)
            case .calibrationIntro(let c): intro(c)
            case .calibrationDone: done
            }
        }
        .multilineTextAlignment(.center)
        .padding(CardRules.padding)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: CardRules.cornerRadius).fill(Color.black.opacity(P.scrimAlpha)))
        .environment(\.colorScheme, .dark)
    }

    // MARK: Parts

    private var brandRow: some View {
        HStack(spacing: 8) {
            Image("LabIcon")
                .resizable().interpolation(.high)
                .frame(width: CardRules.iconSize, height: CardRules.iconSize)
                .accessibilityHidden(true)
            Text(CardRules.brandName).font(.system(size: 13, weight: .medium)).foregroundStyle(secondary)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .semibold)).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String, size: CGFloat = 15) -> some View {
        Text(text).font(.system(size: size)).foregroundStyle(secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Pairing

    /// The waiting layout sets the card's height; "Paired" and "Pairing closed" sit in the middle of the same space,
    /// so the card does not jump when the window ends.
    private func pairing(_ p: PairingCard) -> some View {
        let waiting = p.phase == .waiting
        return ZStack {
            waitingBody(p).opacity(waiting ? 1 : 0).accessibilityHidden(!waiting)
            if !waiting { endedBody(p) }
        }
        .padding(.top, 16)
        .animation(.easeInOut(duration: 0.2), value: p.phase)
    }

    private func waitingBody(_ p: PairingCard) -> some View {
        VStack(spacing: 0) {
            title(PairingCardRules.title)
            line(PairingCardRules.instruction(hostName: p.hostName)).padding(.top, 8)
            codeRow(p).padding(.top, 16)
            // The amber line has its place whether or not it is showing, so the card does not change height when it appears.
            Text(p.triesLeft.map(PairingCardRules.wrongCodeLine) ?? " ")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color(rgb: P.amber))
                .fixedSize(horizontal: false, vertical: true)
                .opacity(p.triesLeft != nil ? 1 : 0)
                .padding(.top, 4)
                .animation(.easeInOut(duration: 0.15), value: p.triesLeft)
            HStack(spacing: 12) {
                line(PairingCardRules.hint, size: 13)
                Spacer(minLength: 0)
                countdown(p)
            }
            .padding(.top, 16)
        }
    }

    private func endedBody(_ p: PairingCard) -> some View {
        let paired = p.phase == .paired
        return VStack(spacing: 8) {
            Image(systemName: paired ? "checkmark.circle.fill" : "xmark.circle")
                .font(.system(size: 56, weight: paired ? .regular : .light))
                .foregroundStyle(paired ? Color(rgb: P.lime) : secondary)
                .accessibilityHidden(true)
                .padding(.bottom, 8)
            title(paired ? PairingCardRules.pairedLine(hostName: p.hostName) : PairingCardRules.closedLine)
            line(paired ? PairingCardRules.pairedNote : PairingCardRules.closedNote)
        }
        .accessibilityElement(children: .combine)
    }

    private func codeRow(_ p: PairingCard) -> some View {
        let (a, b) = PairingCardRules.codeGroups(p.code)
        let font = Font.system(size: PairingCardRules.codeFontSize, weight: .semibold, design: .monospaced)
        return HStack(spacing: PairingCardRules.groupGap) {
            Text(a)
            if let b { Text(b) }
        }
        .font(font).tracking(2).foregroundStyle(.primary)     // primary: the code is never coloured
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(p.code.map(String.init).joined(separator: " "))")
    }

    @ViewBuilder private func countdown(_ p: PairingCard) -> some View {
        switch clock {
        case .fixed(let now): ring(p, now: now)
        case .live:
            TimelineView(.periodic(from: .now, by: 1)) { context in ring(p, now: context.date) }
        }
    }

    /// A thin ring that empties as the window runs out, with the time left beside it.
    private func ring(_ p: PairingCard, now: Date) -> some View {
        let left = PairingCardRules.secondsLeft(expiresAt: p.expiresAt, now: now)
        let fraction = PairingCardRules.ringFraction(secondsLeft: left, windowSeconds: p.windowSeconds)
        return HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color(rgb: P.white, alpha: P.ringTrackAlpha), lineWidth: 2.5)
                Circle().trim(from: 0, to: fraction).stroke(Color(rgb: P.lime), style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
            Text(PairingCardRules.countdown(secondsLeft: left)).font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Expires in \(left / 60) minutes \(left % 60) seconds")
    }

    // MARK: Identify

    private func identify(_ i: IdentifyCard) -> some View {
        VStack(spacing: 4) {
            Text(i.deviceName)
                .font(.system(size: IdentifyRules.nameFontSize, weight: .bold)).foregroundStyle(.primary)
                .lineLimit(2).minimumScaleFactor(0.6)
            if !i.testerLabel.isEmpty {
                Text(i.testerLabel).font(.system(size: IdentifyRules.labelFontSize, weight: .medium)).foregroundStyle(.primary)
            }
            line(IdentifyRules.note, size: 13).padding(.top, 12)
        }
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Gaze calibration

    private func intro(_ c: CalibrationIntroCard) -> some View {
        VStack(spacing: 0) {
            title(GazeRules.introTitle).padding(.top, 16)
            line(GazeRules.introBody).padding(.top, 8)
            Text("\(c.secondsLeft)")
                .font(.system(size: 64, weight: .semibold, design: .monospaced)).foregroundStyle(.primary)
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: c.secondsLeft)
                .padding(.top, 16)
                .accessibilityLabel("Starting in \(c.secondsLeft)")
            // Kept in the layout when Esc cannot be heard, so the card is one height.
            line(c.canSkip ? GazeRules.skipHint : " ", size: 13).padding(.top, 8).opacity(c.canSkip ? 1 : 0)
        }
    }

    private var done: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Color(rgb: P.lime)).accessibilityHidden(true)
            title(GazeRules.doneLine)
        }
        .padding(.top, 24)
        .accessibilityElement(children: .combine)
    }
}

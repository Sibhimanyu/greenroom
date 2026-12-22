//
//  HelperCardViews.swift
//
//  What is inside the tester-screen card (SwiftUI). The glass behind it, the placement and the motion are
//  `HelperCardPresenter`'s; this is only the content, so it can also be drawn off-screen (`HelperCardRender`) for review.
//  Layout from docs/specs/lab-ux.md "On the tester's screen" and the approved mockup (.context/artifacts/lab-ux-mockup).
//
//  Always the dark colour scheme: the card is dark glass with white text whatever the system appearance. Lime only as a
//  fill (the ring, the check glyph), amber for the one line that is about something going wrong.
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

    private typealias P = CardRules.Palette
    private var secondary: Color { Color(rgb: P.white, alpha: P.secondaryAlpha) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandRow
            switch card {
            case .pairing(let p): pairing(p)
            case .identify(let i): identify(i)
            case .calibrationIntro(let c): intro(c)
            case .calibrationDone: done
            }
        }
        .padding(CardRules.padding)
        .frame(width: width, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Brand row

    private var brandRow: some View {
        HStack(spacing: 8) {
            Image("LabIcon")
                .resizable().interpolation(.high)
                .frame(width: CardRules.iconSize, height: CardRules.iconSize)
                .accessibilityHidden(true)
            Text(CardRules.brandName).font(.system(size: 12)).foregroundStyle(secondary)
        }
    }

    // MARK: Pairing

    private func pairing(_ p: PairingCard) -> some View {
        let waiting = p.phase == .waiting
        return VStack(alignment: .leading, spacing: 0) {
            Text(titleLine(p))
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                .lineLimit(2)
                .padding(.top, 14)
                .animation(.easeInOut(duration: 0.2), value: p.phase)
            ZStack {
                codeRow(p).opacity(waiting ? 1 : 0)
                if p.phase == .paired {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(Color(rgb: P.lime))
                        .accessibilityLabel("Paired")
                } else if p.phase == .closed {
                    Image(systemName: "xmark.circle").font(.system(size: 52, weight: .light)).foregroundStyle(secondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: PairingCardRules.codeFontSize * 1.25)
            .padding(.top, 10)
            .animation(.easeInOut(duration: 0.2), value: p.phase)
            // The amber line has its place whether or not it is showing, so the card does not change height when it appears.
            Text(p.triesLeft.map(PairingCardRules.wrongCodeLine) ?? " ")
                .font(.system(size: 13)).foregroundStyle(Color(rgb: P.amber))
                .opacity(p.triesLeft != nil && waiting ? 1 : 0)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .animation(.easeInOut(duration: 0.15), value: p.triesLeft)
            footer(p).opacity(waiting ? 1 : 0).padding(.top, 10)
        }
    }

    private func titleLine(_ p: PairingCard) -> String {
        switch p.phase {
        case .waiting: PairingCardRules.title(hostName: p.hostName)
        case .paired: PairingCardRules.pairedLine(hostName: p.hostName)
        case .closed: PairingCardRules.closedLine
        }
    }

    private func codeRow(_ p: PairingCard) -> some View {
        let (a, b) = PairingCardRules.codeGroups(p.code)
        let font = Font.system(size: PairingCardRules.codeFontSize, weight: .semibold, design: .monospaced)
        return HStack(spacing: PairingCardRules.groupGap) {
            Text(a)
            if let b { Text(b) }
        }
        .font(font).tracking(3).foregroundStyle(.primary)     // primary: the code is never coloured
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(p.code.map(String.init).joined(separator: " "))")
    }

    private func footer(_ p: PairingCard) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(PairingCardRules.hint).font(.system(size: 12.5)).foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            countdown(p)
        }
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
        return HStack(spacing: 7) {
            ZStack {
                Circle().stroke(Color(rgb: P.white, alpha: P.ringTrackAlpha), lineWidth: 2)
                Circle().trim(from: 0, to: fraction).stroke(Color(rgb: P.lime), style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
            Text(PairingCardRules.countdown(secondsLeft: left)).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Expires in \(left / 60) minutes \(left % 60) seconds")
    }

    // MARK: Identify

    private func identify(_ i: IdentifyCard) -> some View {
        VStack(spacing: 2) {
            Text(i.deviceName)
                .font(.system(size: IdentifyRules.nameFontSize, weight: .semibold)).foregroundStyle(.primary)
                .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
            if !i.testerLabel.isEmpty {
                Text(i.testerLabel).font(.system(size: IdentifyRules.labelFontSize)).foregroundStyle(secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }

    // MARK: Gaze calibration

    private func intro(_ c: CalibrationIntroCard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(GazeRules.introTitle).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary).padding(.top, 14)
            Text(GazeRules.introBody).font(.system(size: 13)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            Text("\(c.secondsLeft)")
                .font(.system(size: 56, weight: .semibold, design: .monospaced)).foregroundStyle(.primary)
                .contentTransition(.numericText(countsDown: true))
                .animation(.easeInOut(duration: 0.2), value: c.secondsLeft)
                .frame(maxWidth: .infinity).padding(.top, 12)
                .accessibilityLabel("Starting in \(c.secondsLeft)")
            Text(c.canSkip ? GazeRules.skipHint : " ").font(.system(size: 12)).foregroundStyle(secondary)
                .frame(maxWidth: .infinity).padding(.top, 8)
                .opacity(c.canSkip ? 1 : 0)
        }
    }

    private var done: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(Color(rgb: P.lime)).accessibilityHidden(true)
            Text(GazeRules.doneLine).font(.system(size: 20, weight: .semibold)).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity).padding(.top, 20).padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }
}

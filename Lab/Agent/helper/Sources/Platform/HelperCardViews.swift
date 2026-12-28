//
//  HelperCardViews.swift
//
//  What is inside the tester-screen card (SwiftUI). The glass behind it, the placement and the motion are
//  `HelperCardPresenter`'s; this is only the content, so it can also be drawn off-screen (`HelperCardRender`) for review.
//  Layout from docs/specs/lab-ux.md "On the tester's screen" and the approved mockup (.context/artifacts/lab-ux-mockup).
//
//  Lab's look (Lab/App/Style): an opaque white card, Mona Sans, ink and muted words, sand boxes, light whatever the
//  system appearance. Everything is centred on one column. Amber only for the one line about something going wrong.
//  Reduce Motion: no rolling digits.
//
import SwiftUI

/// Where the countdown gets its time: the real clock (ticks once a second), or a fixed moment (the off-screen render).
enum CardClock: Equatable {
    case live
    case fixed(Date)
}

struct TesterCardView: View {
    var card: TesterCard
    var width: CGFloat = CardRules.maxWidth
    var clock: CardClock = .live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HelperBrandRow()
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
        .modifier(HelperFloatingCard())
        .labBase()
    }

    // MARK: Parts

    private func title(_ text: String) -> some View {
        Text(text).labHeading(.sheet)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String, size: LabTextSize = .body) -> some View {
        Text(text).font(.lab(size)).foregroundStyle(LabColor.muted)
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
        .padding(.top, 20)
        .animation(.easeInOut(duration: 0.2), value: p.phase)
    }

    private func waitingBody(_ p: PairingCard) -> some View {
        VStack(spacing: 0) {
            title(PairingCardRules.title)
            line(PairingCardRules.instruction(hostName: p.hostName)).padding(.top, 8)
            HelperCodeBoxes(code: p.code, box: codeBox).padding(.top, 20)
            // The amber line has its place whether or not it is showing, so the card does not change height when it appears.
            Text(p.triesLeft.map(PairingCardRules.wrongCodeLine) ?? " ")
                .font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(p.triesLeft != nil ? 1 : 0)
                .padding(.top, 10)
                .animation(.easeInOut(duration: 0.15), value: p.triesLeft)
            HStack(spacing: 12) {
                line(PairingCardRules.hint, size: .caption)
                Spacer(minLength: 0)
                countdown(p)
            }
            .padding(.top, 16)
        }
    }

    /// Six boxes, two groups, inside the card's padding; narrower on a very small display.
    private var codeBox: CGSize {
        let w = min(58, ((width - CardRules.padding * 2 - PairingCardRules.groupGap - 32) / 6).rounded(.down))
        return CGSize(width: w, height: (w * 1.31).rounded())
    }

    private func endedBody(_ p: PairingCard) -> some View {
        let paired = p.phase == .paired
        return VStack(spacing: 8) {
            Group {
                if paired {
                    HelperCheck()
                } else {
                    Image(systemName: "xmark").labIcon(24, .semibold).foregroundStyle(LabColor.muted)
                        .frame(width: 64, height: 64).background(LabColor.quiet, in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .padding(.bottom, 8)
            title(paired ? PairingCardRules.pairedLine(hostName: p.hostName) : PairingCardRules.closedLine)
            line(paired ? PairingCardRules.pairedNote : PairingCardRules.closedNote)
        }
        .accessibilityElement(children: .combine)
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
                Circle().stroke(LabColor.quietDeep, lineWidth: 2.5)
                Circle().trim(from: 0, to: fraction).stroke(LabColor.act, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
            Text(PairingCardRules.countdown(secondsLeft: left)).font(.lab(.caption, .semibold)).monospacedDigit().foregroundStyle(LabColor.muted)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Expires in \(left / 60) minutes \(left % 60) seconds")
    }

    // MARK: Identify

    private func identify(_ i: IdentifyCard) -> some View {
        VStack(spacing: 6) {
            Text(i.deviceName)
                .font(.lab(size: IdentifyRules.nameFontSize, .bold)).tracking(-1)
                .lineLimit(3).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            if !i.testerLabel.isEmpty {
                Text(i.testerLabel).font(.lab(size: IdentifyRules.labelFontSize, .semibold))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            line(IdentifyRules.note, size: .small).padding(.top, 12)
        }
        .padding(.top, 20)
        .accessibilityElement(children: .combine)
    }

    // MARK: Gaze calibration

    private func intro(_ c: CalibrationIntroCard) -> some View {
        VStack(spacing: 0) {
            title(GazeRules.introTitle).padding(.top, 20)
            line(GazeRules.introBody).padding(.top, 8)
            Text("\(c.secondsLeft)")
                .font(.lab(size: 56, .semibold)).monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: c.secondsLeft)
                .frame(width: 104, height: 104)
                .background(LabColor.quiet, in: Circle())
                .padding(.top, 20)
                .accessibilityLabel("Starting in \(c.secondsLeft)")
            // Kept in the layout when Esc cannot be heard, so the card is one height.
            line(c.canSkip ? GazeRules.skipHint : " ", size: .caption).padding(.top, 12).opacity(c.canSkip ? 1 : 0)
        }
    }

    private var done: some View {
        VStack(spacing: 14) {
            HelperCheck()
            title(GazeRules.doneLine)
        }
        .padding(.top, 24)
        .accessibilityElement(children: .combine)
    }
}

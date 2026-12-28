//
//  HelperKit.swift
//
//  The few parts the helper's own windows and cards share, on top of Lab's kit (Lab/App/Style, compiled in place):
//  the brand row, the one check mark, the code boxes and the white card that floats over an unknown screen.
//  Light only, like Greenroom Lab: every window and card sets aqua itself.
//
import AppKit
import SwiftUI

enum HelperLook {
    /// The clear margin round a floating card, for its shadow.
    static let shadowMargin: CGFloat = 40

    static var surface: NSColor { NSColor(LabColor.surface) }

    /// A native window or panel in the kit's light look. Nothing about its level, style or focus changes here.
    static func dress(_ window: NSWindow) {
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = surface
        window.titlebarAppearsTransparent = true
    }
}

/// The mark and the product's name, at the head of every card.
struct HelperBrandRow: View {
    var body: some View {
        HStack(spacing: 9) {
            LabBrandMark(height: CardRules.iconSize)
            Text(CardRules.brandName).font(.lab(.title, .semibold)).foregroundStyle(LabColor.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The one check mark: deep green on soft lime, round.
struct HelperCheck: View {
    var size: CGFloat = 64

    var body: some View {
        Image(systemName: "checkmark")
            .labIcon(size * 0.44, .bold)
            .foregroundStyle(LabColor.liveText)
            .frame(width: size, height: size)
            .background(LabColor.liveSoft, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A pairing code, a sand box for each digit with a wider gap after the third. Ink, never coloured.
struct HelperCodeBoxes: View {
    let code: String
    var box = CGSize(width: 58, height: 76)

    var body: some View {
        let groups = PairingCardRules.codeGroups(code)
        HStack(spacing: PairingCardRules.groupGap) {
            group(groups.0)
            if let second = groups.1 { group(second) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(code.map(String.init).joined(separator: " "))")
    }

    private func group(_ digits: String) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(digits.enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(.lab(size: min(PairingCardRules.codeFontSize, box.width * 0.82), .semibold))
                    .foregroundStyle(LabColor.ink)
                    .frame(width: box.width, height: box.height)
                    .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
            }
        }
    }
}

/// The white card that sits over whatever the tester has on screen: opaque, ringed and shadowed, so it reads over a
/// white page as well as a dark one. Its frame includes `HelperLook.shadowMargin` on every side.
struct HelperFloatingCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CardRules.cornerRadius, style: .continuous)
        content
            .background {
                shape.fill(LabColor.surface)
                    .shadow(color: Color.black.opacity(0.30), radius: 24, y: 12)
            }
            .overlay { shape.strokeBorder(LabColor.ink.opacity(0.14), lineWidth: 1) }
            .padding(HelperLook.shadowMargin)
    }
}

/// A still arc while something is waited for: an AppKit progress view draws nothing in the off-screen render.
struct SetupSpinner: View {
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().trim(from: 0.1, to: 0.8).stroke(LabColor.act, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 13, height: 13)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityHidden(true)
    }
}

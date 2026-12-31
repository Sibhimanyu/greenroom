//
//  ScanToJoinSheet.swift
//
//  The ONE "scan to join" sheet: "Add a phone camera" today, "Invite a co-host" next. A large QR on a white tile (a QR
//  must stay black on white in dark mode too, so the tile is not a theme colour), the title, an optional big typed code,
//  a live status row (a gentle pulse while waiting; still under Reduce Motion), up to two short help lines, and the
//  actions: "Copy link" (the raw address is never printed), optional extras, and Done. A sheet is content, so no glass
//  (DESIGN.md, Glass). Brand.green only on the connected tick and the default button.
//

import AppKit
import SwiftUI

struct ScanToJoinAction: Identifiable {
    let id = UUID()
    let title: String
    var help: String?
    let run: () -> Void
}

/// Someone who scanned and now waits at the door: drawn in place of the status row, with Allow and Decline.
struct ScanToJoinKnock {
    let text: String
    /// A quiet line under the sentence (the presenter's browser); nil for none.
    var detail: String? = nil
    let allow: () -> Void
    let decline: () -> Void
    /// A second way to let them in ("Make operator", C10) while an operator seat is free; nil for none.
    var secondaryAllow: (title: String, action: () -> Void)? = nil
}

struct ScanToJoinSheet: View {
    let title: String
    /// What the QR encodes. Nil while it is being made (a quiet placeholder shows).
    let qrPayload: String?
    var bigCode: String?
    var codeCaption = "Or type this code"
    let status: ScanStatus
    var help: [String] = []
    var footnote: String?
    /// Shown as a "Copy link" button when set; the address itself is never drawn.
    var link: String?
    var secondary: [ScanToJoinAction] = []
    /// An optional control drawn above the title (the team sheet's Presenter / Co-host choice).
    var topControl: AnyView?
    /// A knock from someone who scanned (the team sheets): shown instead of the waiting status until Allow or Decline.
    var knock: ScanToJoinKnock?
    let done: () -> Void

    @State private var qr: NSImage?
    @State private var qrText = ""
    @State private var copied = false

    static let width: CGFloat = 740
    static let qrSide: CGFloat = 324

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top, spacing: 36) {
                qrTile
                VStack(alignment: .leading, spacing: 20) {
                    if let topControl { topControl }
                    Text(title).font(.system(size: 28, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let bigCode { codeBlock(bigCode) }
                    if let knock { KnockRow(text: knock.text, detail: knock.detail, allow: knock.allow, decline: knock.decline, secondaryAllow: knock.secondaryAllow) } else { StatusRow(status: status) }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(help, id: \.self) { line in
                            Text(line).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if let footnote { Text(footnote).font(.system(size: 12)).foregroundStyle(.tertiary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: Self.qrSide + 16)
            }
            HStack(spacing: 8) {
                if let link { copyButton(link) }
                ForEach(secondary) { a in Button(a.title, action: a.run).help(a.help ?? "") }
                Spacer()
                Button(ScanToJoinRules.done, action: done).keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
        .padding(36)
        .frame(width: Self.width)
        .onAppear { refresh() }
        .onChange(of: qrPayload) { _, _ in refresh() }
    }

    private var qrTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
            if let qr, qrPayload != nil {
                Image(nsImage: qr).interpolation(.none).resizable().frame(width: Self.qrSide, height: Self.qrSide)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("QR code for \(title)")
            } else {
                ProgressView().controlSize(.regular).colorScheme(.light)
            }
        }
        .frame(width: Self.qrSide + 16, height: Self.qrSide + 16)
    }

    private func codeBlock(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(codeCaption).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(code).font(.system(size: 40, weight: .semibold, design: .monospaced)).tracking(2).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func copyButton(_ link: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
        } label: {
            Label(copied ? ScanToJoinRules.copiedLink : ScanToJoinRules.copyLink, systemImage: copied ? "checkmark" : "link")
        }
        .help("Copies the address the QR code opens.")
    }

    private func refresh() {
        guard let qrPayload else { qr = nil; qrText = ""; return }
        guard qrPayload != qrText else { return }
        qrText = qrPayload
        qr = QRCodeImage.make(qrPayload)
    }
}

/// The live status line: a pulsing dot while waiting, a green tick once connected, an amber triangle for a problem.
private struct StatusRow: View {
    let status: ScanStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        HStack(alignment: isProblem ? .top : .center, spacing: 10) {
            indicator.frame(width: 22, height: 22)
            Text(status.text).font(.system(size: isProblem ? 14 : 16, weight: isProblem ? .regular : .medium)).fixedSize(horizontal: false, vertical: true)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: status)
        .accessibilityElement(children: .combine)
    }

    private var isProblem: Bool { if case .problem = status { return true } else { return false } }

    @ViewBuilder private var indicator: some View {
        switch status {
        case .waiting:
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1.5)
                    .scaleEffect(pulse ? 1 : 0.55).opacity(pulse ? 0 : 0.9)
                Circle().fill(Color.secondary).frame(width: 8, height: 8)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
            }
        case .connected:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Brand.green)
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(Brand.netText)
        }
    }
}

// MARK: - Samples (the off-screen render and previews)

extension ScanToJoinSheet {
    /// "Add a phone camera" with sample values (a made-up address).
    static func samplePhone(status: ScanStatus = .waiting(ScanToJoinRules.phoneWaiting), done: @escaping () -> Void = {}) -> ScanToJoinSheet {
        let url = "http://192.168.0.7:8742/?k=SAMPLE0123456789&s=8743"
        return ScanToJoinSheet(title: ScanToJoinRules.addPhoneTitle, qrPayload: url, status: status,
                               help: [ScanToJoinRules.phoneHelpScan, ScanToJoinRules.phoneHelpWarning], footnote: ScanToJoinRules.phoneFootnote,
                               link: url, secondary: [ScanToJoinAction(title: ScanToJoinRules.newCode) {}], done: done)
    }

    /// "Invite a co-host", ready to drop in: the other branch passes its real link, code and status.
    static func sampleCoHost(done: @escaping () -> Void = {}) -> ScanToJoinSheet {
        let url = "https://greenroom.example/cohost?c=481903"
        return ScanToJoinSheet(title: ScanToJoinRules.coHostTitle, qrPayload: url, bigCode: "481 903",
                               status: .waiting(ScanToJoinRules.coHostWaiting),
                               help: ["Open your phone\u{2019}s camera and scan, or type the code on the co-host page."],
                               link: url, secondary: [ScanToJoinAction(title: ScanToJoinRules.newCode) {}], done: done)
    }
}

#Preview("Add a phone camera") { ScanToJoinSheet.samplePhone() }
#Preview("Invite a co-host") { ScanToJoinSheet.sampleCoHost() }

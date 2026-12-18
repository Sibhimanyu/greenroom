//
//  PresentationPanel.swift
//  Greenroom
//
//  Stage mode's Presentation source, as the Presenter pop-out shows it (StagePopouts.swift) (docs/specs/stage-mode.md S3, S5; stage-webrtc.md
//  S11.1): "Go to the service address (QuestionsRules.shortAddress), choose I'm presenting, type this code" with the big presenter code, Copy and
//  New code, then one status line. The old same-Wi-Fi page (QR code and link) sits under a small disclosure. It reads
//  `PresentationFeed` and `PresenterRTC`; the words are in `PresentationRules` and `StageHostLink`.
//
import AppKit
import SwiftUI

struct PresentationPanel: View {
    @ObservedObject private var feed = PresentationFeed.shared
    @State private var qr: NSImage?
    @State private var qrText = ""
    @ObservedObject private var rtc = PresenterRTC.shared
    @State private var fallbackOpen = false
    /// The coordinator's `confirmRenewStageCode`: asks, then renews the room and the stage session together.
    var renewCode: () -> Void

    private var phase: PresentationRules.Phase { feed.presenterPhase(link: rtc.link) }

    var body: some View {
        let url = feed.presenterPageURL
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(StageKnockRules.codeLine)
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if let code = rtc.presenterCode {
                    Text(StageSignalRules.displayCode(code))
                        .font(.system(size: 30, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityLabel("Presenter code \(code.map(String.init).joined(separator: " "))")
                    HStack(spacing: 8) {
                        CopyButton("Copy code") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(code, forType: .string)
                        }
                        Button(StageKnockRules.renewButton) { renewCode() }
                            .help(StageKnockRules.renewHelp)
                    }
                } else {
                    Text(rtc.problem ?? "Getting a code\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            ForEach(StageKnockRules.presenters(rtc.knocks)) { knock in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(StageKnockRules.wantsToPresent(knock.label)).font(.system(size: 12, weight: .medium)).lineLimit(2)
                        if let line = StageKnockRules.browserLine(label: knock.label, browser: knock.browser) {
                            Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(StageKnockRules.decline) { rtc.decline(knock.id) }
                    Button(StageKnockRules.allow) { rtc.allow(knock.id) }.buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
                .accessibilityElement(children: .contain)
            }
            HStack(spacing: 6) {
                Circle().fill([.waiting, .stopped, .disconnected, .reconnecting].contains(phase) ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.green))
                    .frame(width: 7, height: 7)
                Text(StageHostLink.statusOverride(link: rtc.link, feedIsWaiting: phase == .waiting)
                     ?? PresentationRules.statusText(phase))
                    .font(.system(size: 12, weight: .medium))
            }
            .accessibilityElement(children: .combine)
            if rtc.presenterCode != nil, let problem = rtc.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup("Same-Wi-Fi fallback link", isExpanded: $fallbackOpen) {
                fallback(url)
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .onAppear { refresh(url) }
        .onChange(of: url) { _, new in refresh(new) }
    }

    /// The old local page: a QR code and a link on this Mac's own certificate (stage-mode S3), kept until the WebRTC path is proven.
    private func fallback(_ url: URL?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let qr {
                        // A QR code stays black on white in every theme (QRCodeImage).
                        Image(nsImage: qr).interpolation(.none).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
                            .overlay { Text(PresentationRules.startingText).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                }
                .frame(width: 96, height: 96)
                .accessibilityLabel("QR code for the presenter page")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Open this on a laptop or tablet on the same Wi-Fi. The browser warns about the certificate.")
                        .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    if let url {
                        HStack(spacing: 8) {
                            CopyButton("Copy link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            }
                            // S8: a new link stops the old one working and drops a live presenter.
                            Button("New link") { feed.onNewLink?() }
                                .help("Makes a new presenter link. The old link and QR code stop working and a presenter who is connected is disconnected.")
                        }
                    }
                }
            }
            Text(PresentationRules.linkText(url))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .textSelection(.enabled).lineLimit(2)
        }
        .padding(.top, 6)
    }

    private func refresh(_ url: URL?) {
        guard let text = url?.absoluteString else { qr = nil; qrText = ""; return }
        guard text != qrText else { return }
        qrText = text
        qr = QRCodeImage.make(text)
    }
}

extension PresentationFeed {
    /// The one answer for the presenter's state (`PresenterStateRules`), for every surface.
    func presenterPhase(link: StageHostLink.State) -> PresentationRules.Phase {
        PresenterStateRules.state(link: link, feed: status.phase, everShown: everShown)
    }
}

extension PresentationFeed.Status {
    /// The feed's state as the words in `PresentationRules` read it.
    var phase: PresentationRules.Phase {
        switch self {
        case .waiting: return .waiting
        case .slides(let current, let count): return .slides(current: current, count: count)
        case .streaming: return .streaming
        case .stopped: return .stopped
        case .disconnected: return .disconnected
        }
    }
}

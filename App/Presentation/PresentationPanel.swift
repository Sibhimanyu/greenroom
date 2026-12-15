//
//  PresentationPanel.swift
//  Greenroom
//
//  Stage mode's Presentation source, as the Screen pop-out shows it (docs/specs/stage-mode.md S3, S5): the address the
//  presenter opens as a QR code, the link with a Copy button, and one status line. It reads `PresentationFeed`;
//  every decision about the words is in `PresentationRules`.
//
import AppKit
import SwiftUI

struct PresentationPanel: View {
    @ObservedObject private var feed = PresentationFeed.shared
    @State private var qr: NSImage?
    @State private var qrText = ""

    private var phase: PresentationRules.Phase {
        switch feed.status {
        case .waiting: return .waiting
        case .slides(let current, let count): return .slides(current: current, count: count)
        case .streaming: return .streaming
        case .presenterLeft: return .presenterLeft
        }
    }

    var body: some View {
        let url = feed.presenterPageURL
        VStack(alignment: .leading, spacing: 10) {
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
                .frame(width: 112, height: 112)
                .accessibilityLabel("QR code for the presenter page")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Open this on the laptop or tablet that has the slides.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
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
            HStack(spacing: 6) {
                Circle().fill(feed.status == .waiting || feed.status == .presenterLeft ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.green))
                    .frame(width: 7, height: 7)
                Text(PresentationRules.statusText(phase)).font(.system(size: 12, weight: .medium))
            }
            .accessibilityElement(children: .combine)
        }
        .onAppear { refresh(url) }
        .onChange(of: url) { _, new in refresh(new) }
    }

    private func refresh(_ url: URL?) {
        guard let text = url?.absoluteString else { qr = nil; qrText = ""; return }
        guard text != qrText else { return }
        qrText = text
        qr = QRCodeImage.make(text)
    }
}

//
//  WifiCameraPanel.swift
//
//  Settings -> Studio -> "Add a phone" (docs/specs/studio-recording.md, R39.3): the
//  QR code to scan, the address in words under it, what the phone is doing, a "New code" button and the one
//  thing a person has to know about the first-time warning. Colours are semantic styles and Brand tokens only;
//  the QR itself is black on white because it must scan in dark mode too.
//

import SwiftUI

struct WifiCameraPanel: View {
    @ObservedObject var model: WifiCameraModel
    @State private var qr: NSImage?
    @State private var qrText = ""

    static let help = "Phone and Mac must be on the same wifi. The phone shows a warning the first time: tap Show Details, then visit the website."

    var body: some View {
        let url = model.state.address?.url
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                Group {
                    if let qr, url != nil {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 180, height: 180)
                            .accessibilityLabel("QR code for the phone page")
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(.quaternary).frame(width: 180, height: 180)
                            .overlay { if model.state.problem == nil { ProgressView().controlSize(.small) } }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: model.state.sending ? "checkmark.circle.fill" : "iphone")
                            .foregroundStyle(model.state.sending ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.secondary))
                        Text(model.state.problem ?? model.statusLine).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.firewallInTheWay {
                        Button("Open Firewall settings") { model.openFirewallSettings() }
                    }
                    Button("New code") { model.newCode() }
                        .help("Makes a new code. Phones and browsers already added keep working.")
                    Text(Self.help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let url {
                Text(url).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
            }
        }
        .onAppear { refresh(url); model.recheckFirewall() }
        .onChange(of: url) { _, new in refresh(new) }
    }

    private func refresh(_ url: String?) {
        guard let url else { qr = nil; qrText = ""; return }
        guard url != qrText else { return }
        qrText = url
        qr = QRCodeImage.make(url)
    }
}

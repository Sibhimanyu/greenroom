//
//  TeamCodeSheet.swift
//  Greenroom
//
//  The Stage console's "Show QR" sheet for the TEAM code (docs/specs/stage-mode.md S9.14): a QR that opens the home page on
//  "Present or Co-host?" for that code; the person still knocks and the host presses Allow. Plain on purpose: ALL of its
//  content is `TeamCodeSheetContent` (title, QR, code, status line, Done), so a shared QR sheet style can replace the
//  wrapper in one place.
//
import SwiftUI

struct TeamCodeSheet: View {
    let code: String
    let done: () -> Void

    var body: some View {
        TeamCodeSheetContent(title: QuestionsRules.teamQRTitle,
                             qr: QRCodeImage.pngData(QuestionsRules.teamLink(code: code)),
                             code: StageSignalRules.displayCode(code),
                             status: QuestionsRules.teamQRStatus, done: done)
            .padding(24)
            .frame(width: 320)
    }
}

/// The sheet's whole content, from plain values.
struct TeamCodeSheetContent: View {
    let title: String
    let qr: Data?
    let code: String
    let status: String
    let done: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(title).font(.system(size: 15, weight: .semibold))
            if let qr, let image = NSImage(data: qr) {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(width: 200, height: 200)
                    .accessibilityLabel("QR code for the team code")
            }
            Text(code).font(.system(size: 26, weight: .bold, design: .monospaced)).monospacedDigit().tracking(2)
            Text(status).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Done", action: done).keyboardShortcut(.defaultAction)
        }
    }
}

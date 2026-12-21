//
//  LabPairSheet.swift
//
//  "Pair a device": type the 6-digit code the agent shows (no QR). Shape follows
//  PhonePairingSheet / ScanToJoinSheet (App/UI/): title, one line of help, status line, Done.
//  UI plus LabPairingRules only; the real exchange is M3.
//
import SwiftUI

struct LabPairSheet: View {
    @ObservedObject var hub: LabDeviceHub
    let done: () -> Void

    @State private var typed = ""
    @State private var attempts = LabPairingRules.Attempts()
    @State private var message: String?
    @FocusState private var focused: Bool

    private var blockReason: String? {
        LabPairingRules.pairBlockReason(typed: typed, closed: attempts.isClosed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pair a device").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
            Text("On the lab device run labagent pair. It prints a 6-digit code and keeps pairing open for 5 minutes. Type the code here.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("000000", text: $typed)
                .textFieldStyle(.greenroom).controlSize(.large)
                .font(.system(size: 28, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .focused($focused)
                .onChange(of: typed) { _, new in
                    let clean = LabPairingRules.sanitized(new)
                    if clean != new { typed = clean }
                }
                .onSubmit(submit)
                .accessibilityLabel("Pairing code")
            if let message {
                Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            #if DEBUG
            HStack(spacing: 6) {
                Text("DEBUG").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                Text("Demo device code").font(.caption).foregroundStyle(.secondary)
                Button(LabPairingRules.display(FakeAgent.pairingCode)) { typed = FakeAgent.pairingCode }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Brand.link)
            }
            #endif
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Pair", action: submit)
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction)
                    .unavailable(because: blockReason)
            }
        }
        .padding(24).frame(width: 400)
        .onAppear { focused = true }
    }

    private func submit() {
        guard blockReason == nil else { return }
        let verdict = hub.pair(code: typed, attempts: &attempts)
        if verdict == .paired { done() } else { message = LabPairingRules.message(for: verdict) }
    }
}

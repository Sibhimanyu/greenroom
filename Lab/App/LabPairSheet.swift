//
//  LabPairSheet.swift
//
//  "Pair a device": type the 6-digit code the agent shows (no QR). Shape follows
//  PhonePairingSheet / ScanToJoinSheet (App/UI/): title, one line of help, status line, Done.
//
//  M4: the code goes to a device found on the lab network (`LabDeviceHub.pairable`, from Bonjour on the lab interface) through
//  the real exchange (`LabPairingClient`: SPAKE2, then both certificate fingerprints confirmed). When several unpaired devices
//  are found the person picks which one the code belongs to, so a try is never spent on the wrong device. The agent counts the
//  tries (three close its window); the words come from `LabPairWords` and `LabPairingRules.message`. The demo device keeps its
//  fixed code (R21).
//
import SwiftUI

struct LabPairSheet: View {
    @ObservedObject var hub: LabDeviceHub
    let done: () -> Void

    @State private var typed = ""
    @State private var attempts = LabPairingRules.Attempts()
    @State private var message: String?
    @State private var selected: String?
    @State private var busy = false
    /// The agent said its window is closed or the tries ran out: only a new code on the device reopens it.
    @State private var closed = false
    @FocusState private var focused: Bool

    private static let demoID = "demo"

    private var candidates: [LabFoundDevice] { hub.pairable }

    private var chosen: LabFoundDevice? { candidates.first { $0.id == selected } ?? candidates.first }

    private var blockReason: String? {
        if busy { return "Pairing\u{2026}" }
        if selected != Self.demoID, chosen == nil, !demoCodeTyped { return "No device is waiting to be paired on the lab network. Run labagent pair on it." }
        return LabPairingRules.pairBlockReason(typed: typed, closed: closed)
    }

    private var demoCodeTyped: Bool { LabPairingRules.sanitized(typed) == FakeAgent.pairingCode }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pair a device").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
            Text("On the lab device run labagent pair. It prints a 6-digit code and keeps pairing open for 5 minutes. Type the code here.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            devicePicker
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
                Button(LabPairingRules.display(FakeAgent.pairingCode)) { typed = FakeAgent.pairingCode; selected = Self.demoID }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Brand.link)
            }
            #endif
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Pair", action: submit)
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction)
                    .unavailable(because: blockReason)
            }
        }
        .padding(24).frame(width: 420)
        .onAppear { focused = true }
    }

    @ViewBuilder private var devicePicker: some View {
        if candidates.isEmpty {
            Text(hub.interface == nil ? "No lab network found. Connect this Mac to the lab\u{2019}s wired network first."
                                      : "Looking for devices on the lab network\u{2026}")
                .font(.callout).foregroundStyle(.secondary)
        } else if candidates.count == 1 {
            Text("Found: \(candidates[0].name)").font(.callout).foregroundStyle(.secondary)
        } else {
            Picker("Device", selection: Binding(get: { chosen?.id ?? "" }, set: { selected = $0 })) {
                ForEach(candidates) { Text($0.name).tag($0.id) }
            }
            .help("Several devices are waiting. Pick the one whose screen shows this code.")
        }
    }

    private func submit() {
        guard blockReason == nil else { return }
        message = nil
        // The demo device: its fixed code, no network.
        if selected == Self.demoID || (chosen == nil && demoCodeTyped) {
            let verdict = hub.pair(code: typed, attempts: &attempts)
            if verdict == .paired { done() } else { message = LabPairingRules.message(for: verdict) }
            return
        }
        guard let device = chosen else { return }
        busy = true
        let code = typed
        Task {
            let verdict = await hub.pair(found: device, code: code)
            busy = false
            switch verdict {
            case .paired: done()
            case .windowClosed, .windowExpired: closed = true; message = LabPairingRules.message(for: verdict)
            default: message = LabPairingRules.message(for: verdict)
            }
        }
    }
}

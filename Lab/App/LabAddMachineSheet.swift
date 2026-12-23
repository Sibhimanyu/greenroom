//
//  LabAddMachineSheet.swift
//
//  Add machine (docs/specs/lab-machines.md): the install command for a Mac or a Windows PC, the machines found on the network with Pair, and the
//  instructions page.
//
import SwiftUI

struct LabAddMachineSheet: View {
    @ObservedObject var hub: LabDeviceHub
    let done: () -> Void
    @State private var pairing: LabFoundDevice?
    @State private var system: LabInstallSystem

    init(hub: LabDeviceHub, system: LabInstallSystem = .macLinux, done: @escaping () -> Void) {
        self.hub = hub
        _system = State(initialValue: system)
        self.done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a machine").font(.system(size: 20, weight: .heavy)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Text(system.intro).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LabInstallSwitch(system: $system)
            eyebrow("01 \u{00B7} \(system.runTitle)")
            LabMonoField(text: system.command, copyHelp: "Copy the \(system == .windows ? "Windows" : "Mac and Linux") install command")
            if let note = system.note {
                Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            eyebrow("02 \u{00B7} Nearby machines")
            // Four rows fit; a room full of new laptops scrolls.
            if hub.pairable.count > 4 {
                ScrollView { VStack(spacing: 8) { nearby } }.frame(height: 232)
            } else {
                nearby
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking on this network\u{2026}").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack {
                Link(destination: LabSetupGuide.instructions) {
                    Text("Open the instructions page \u{2197}").font(.callout).foregroundStyle(Brand.link)
                }
                Spacer()
                Button("Done", action: done).buttonStyle(.borderedProminent).tint(Brand.buttonFill).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 560)
        .onAppear { hub.devicesOpened() }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
    }

    private var nearby: some View {
        ForEach(hub.pairable) { device in
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(.system(size: 13, weight: .semibold))
                    Text(LabDeviceRules.nearbyDetail(settingUp: device.settingUp)).font(.system(size: 11))
                        .foregroundStyle(device.settingUp ? AnyShapeStyle(Color.labAmberText) : AnyShapeStyle(.secondary))
                }
                Spacer(minLength: 8)
                Button("Pair") { pairing = device }.buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .accessibilityLabel("Pair \(device.name)")
                    .accessibilityHint("Shows a code on that laptop's screen to type here")
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 9)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .contain)
        }
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88).foregroundStyle(Brand.text)
    }
}

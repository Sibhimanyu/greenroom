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
            Text("Add a machine").labHeading(.sheet).accessibilityAddTraits(.isHeader)
            Text(system.intro).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            LabInstallSwitch(system: $system)
            eyebrow("01 \u{00B7} \(system.runTitle)")
            LabMonoField(text: system.command, copyHelp: "Copy the \(system == .windows ? "Windows" : "Mac") install command")
            if let note = system.note {
                Text(note).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            eyebrow("02 \u{00B7} Nearby machines")
            // Four rows fit; a room full of new laptops scrolls.
            if hub.pairable.count > 4 {
                ScrollView { VStack(spacing: 8) { nearby } }.frame(height: 264)
            } else {
                nearby
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking on this network\u{2026}").font(.lab(.small)).foregroundStyle(LabColor.muted)
            }
            HStack {
                Link(destination: LabSetupGuide.instructions) {
                    Text("Open the instructions page \u{2197}").font(.lab(.small, .semibold)).foregroundStyle(LabColor.act).underline()
                }
                Spacer()
                Button("Done", action: done).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28).frame(width: 560)
        .labPopover()
        .onAppear { hub.devicesOpened() }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
    }

    private var nearby: some View {
        ForEach(hub.pairable) { device in
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").labIcon(18, .regular).foregroundStyle(LabColor.muted).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(.lab(.body, .semibold)).lineLimit(1)
                    Text(LabDeviceRules.nearbyDetail(settingUp: device.settingUp)).font(.lab(.caption))
                        .foregroundStyle(device.settingUp ? LabColor.amber : LabColor.muted)
                }
                Spacer(minLength: 8)
                Button("Pair") { pairing = device }.buttonStyle(.labPill(.main, .small))
                    .accessibilityLabel("Pair \(device.name)")
                    .accessibilityHint("Shows a code on that laptop's screen to type here")
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 9)
            .labCard(corner: LabRadius.field)
            .accessibilityElement(children: .contain)
        }
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text).font(.lab(.small, .semibold))
    }
}

//
//  LabDevicesView.swift
//
//  Devices: paired agents with Connected / Ready / Not connected, Pair a device, Remove.
//  Rows, the "..." menu and the Remove confirmation are copied from DevicesCameraContent
//  (App/UI/DevicesCameraSection.swift) and use WifiDeviceRules' own Remove wording.
//
import SwiftUI

struct LabDevicesView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    @State private var pairing = false
    @State private var removing: LabDeviceRow?
    @State private var hovered: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LabPageHeader(eyebrow: "01 \u{00B7} Lab devices", title: "Devices") {
                    Button("Pair a device\u{2026}") { pairing = true }
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                }
                networkLine
                if hub.rows.isEmpty {
                    Text("No devices yet. Run the agent on a lab device, then pair it here with the code it shows.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    LabListBox {
                        ForEach(Array(hub.rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Divider() }
                            deviceRow(row)
                        }
                    }
                }
                #if DEBUG
                debugBar
                #endif
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $pairing) { LabPairSheet(hub: hub) { pairing = false } }
    }

    /// R34: which interface the lab network is on, and a way to change it. Devices are only looked for there.
    private var networkLine: some View {
        HStack(spacing: 8) {
            Image(systemName: "cable.connector").foregroundStyle(.secondary)
            Text(LabInterfaceRules.sentence(picked: hub.interface)).font(.callout).foregroundStyle(.secondary)
            Menu {
                Button { hub.chooseInterface(nil) } label: {
                    if hub.savedInterfaceName == nil { Label("Automatic (first wired Ethernet)", systemImage: "checkmark") } else { Text("Automatic (first wired Ethernet)") }
                }
                ForEach(hub.interfaces) { info in
                    Button { hub.chooseInterface(info.name) } label: {
                        if hub.savedInterfaceName == info.name { Label(info.label, systemImage: "checkmark") } else { Text(info.label) }
                    }
                }
            } label: { Text("Change\u{2026}").font(.callout) }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Greenroom Lab only talks to lab devices over this interface, so a test never runs on the wrong network.")
        }
    }

    private func deviceRow(_ row: LabDeviceRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.kind == .demo ? "macbook" : "desktopcomputer")
                .font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(.system(size: 13, weight: .semibold))
                Text(row.detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            LabLinkChip(link: row.link)
            Menu { menuItems(row) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .opacity(hovered == row.id ? 1 : 0)
            .help("More for \(row.name)")
            .accessibilityLabel("More for \(row.name)")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .contentShape(Rectangle())
        .onHover { inside in if inside { hovered = row.id } else if hovered == row.id { hovered = nil } }
        .contextMenu { menuItems(row) }
        .confirmationDialog(removing.map { WifiDeviceRules.removeConfirmTitle(name: $0.name) } ?? "",
                            isPresented: Binding(get: { removing?.id == row.id }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button(WifiDeviceRules.removeConfirmButton, role: .destructive) { hub.remove(id: row.id); removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("It is forgotten here and must be paired again with a new code.") }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.name), \(row.link.title)")
    }

    @ViewBuilder private func menuItems(_ row: LabDeviceRow) -> some View {
        Button("Remove this device\u{2026}") { removing = row }
    }

    #if DEBUG
    /// DEBUG only: make the demo device say each of the three words.
    private var debugBar: some View {
        HStack(spacing: 8) {
            Text("DEMO DEVICE STATE").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                .foregroundStyle(.secondary)
            Picker("", selection: Binding(get: { hub.fake.availability }, set: { hub.simulate($0) })) {
                ForEach(FakeAgent.Availability.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 320)
            Text("DEMO DEVICES").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                .foregroundStyle(.secondary)
            Stepper(value: Binding(get: { hub.demoCount }, set: { hub.setDemoCount($0) }), in: 1...FakeAgent.maxCount) {
                Text("\(hub.demoCount)").font(.system(size: 12, design: .monospaced))
            }
            .help("Show up to four fake devices (all stream this Mac) to try the grid")
        }
    }
    #endif
}

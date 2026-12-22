//
//  LabDevicesView.swift
//
//  Devices: paired agents with Connected / Ready / Not connected and Remove, and under them the devices Bonjour found that are
//  not paired yet, each with a Pair button (the code then appears on that device's own screen: LabPairSheet).
//  Rows, the "..." menu and the Remove confirmation are copied from DevicesCameraContent
//  (App/UI/DevicesCameraSection.swift) and use WifiDeviceRules' own Remove wording.
//
import SwiftUI

struct LabDevicesView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    @State private var pairing: LabFoundDevice?
    @State private var removing: LabDeviceRow?
    @State private var hovered: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LabPageHeader(eyebrow: "01 \u{00B7} Lab devices", title: "Devices") { EmptyView() }
                if !hub.rows.isEmpty {
                    LabListBox {
                        ForEach(Array(hub.rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Divider() }
                            deviceRow(row)
                        }
                    }
                }
                foundSection
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
    }

    /// Devices on the network that are not paired: press Pair and the code appears on that device's screen.
    @ViewBuilder private var foundSection: some View {
        let list = hub.pairable
        if list.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(hub.rows.isEmpty
                     ? "No devices yet. Install the agent on a lab device and start it. It shows up here on its own, ready to pair."
                     : "Looking for more devices on the network\u{2026}")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("FOUND ON THE NETWORK").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                    .foregroundStyle(.secondary)
                LabListBox {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, device in
                        if index > 0 { Divider() }
                        foundRow(device)
                    }
                }
            }
        }
    }

    private func foundRow(_ device: LabFoundDevice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer").font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(.system(size: 13, weight: .semibold))
                Text("Not paired yet").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Pair") { pairing = device }
                .buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.small)
                .accessibilityLabel("Pair \(device.name)")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }

    private func deviceRow(_ row: LabDeviceRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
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
}

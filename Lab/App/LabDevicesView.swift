//
//  LabDevicesView.swift
//
//  Devices (docs/specs/lab-ux.md, "Devices"): two sections on the window's own backdrop. Paired: a grid of choice-style
//  tiles (`.greenroomTile`), each with the device's last screen (dimmed when it is not connected), its name and a status
//  chip (Connected, Ready, Not connected + when it was last seen), and a ... menu (Rename, Identify, Remove). Nearby:
//  compact rows for lab laptops found on the network and not paired, each with Pair. With nobody paired the setup guide
//  (three steps) leads the page. `LabDevicesPage` only draws values it is given, so it can be rendered with sample data;
//  `LabDevicesView` feeds it from the hub.
//
import SwiftUI

struct LabPairedTile: Identifiable, Equatable {
    var id: String
    var name: String
    var chip: LabDeviceViewRules.Chip
    var system: String
    var thumbnail: CGImage?
    var pairedAt: Double
    var update: LabUpdateDisplay = .none
    /// "Needs permission on this Mac: ..." when the device says something is off.
    var setupNotice: String?
    var setupReason: String?
    var justPaired = false

    static func == (a: LabPairedTile, b: LabPairedTile) -> Bool {
        a.id == b.id && a.name == b.name && a.chip == b.chip && a.system == b.system && a.pairedAt == b.pairedAt && a.update == b.update && (a.thumbnail == nil) == (b.thumbnail == nil) && a.setupNotice == b.setupNotice && a.setupReason == b.setupReason && a.justPaired == b.justPaired
    }
}

struct LabNearbyRow: Identifiable, Equatable {
    var id: String
    var name: String
    var settingUp = false
}

struct LabDevicesPage: View {
    var paired: [LabPairedTile]
    var nearby: [LabNearbyRow]
    var pair: (String) -> Void = { _ in }
    var rename: (LabPairedTile) -> Void = { _ in }
    var identify: (LabPairedTile) -> Void = { _ in }
    var remove: (LabPairedTile) -> Void = { _ in }
    var showGuide: () -> Void = {}
    var identifyReason: String?
    var update: (LabPairedTile) -> Void = { _ in }
    var showSetup: (LabPairedTile) -> Void = { _ in }
    /// A click on a device that is on the network: its screen, live.
    var openLive: (LabPairedTile) -> Void = { _ in }

    @State private var info: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if paired.isEmpty { LabSetupGuide().frame(maxWidth: 520, alignment: .leading) }
                else { pairedSection }
                nearbySection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: paired.map(\.id))
    }

    // MARK: Paired

    private var pairedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Paired", count: paired.count)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(paired) { tile in
                    LabDeviceTileView(tile: tile, info: $info, rename: rename, identify: identify, remove: remove, identifyReason: identifyReason,
                                      update: update, showSetup: showSetup, openLive: openLive)
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                }
            }
        }
    }

    // MARK: Nearby

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Nearby", count: nearby.isEmpty ? nil : nearby.count)
            if nearby.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "wifi").foregroundStyle(.secondary)
                    Text("Lab laptops show up here when grlab is running on them.").font(.callout).foregroundStyle(.secondary)
                    if !paired.isEmpty {
                        Button("How to install", action: showGuide).buttonStyle(.link).font(.callout)
                    }
                }
                .padding(.vertical, 4)
            } else {
                LabListBox {
                    ForEach(Array(nearby.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        HStack(spacing: 12) {
                            Image(systemName: "laptopcomputer").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.name).font(.system(size: 13, weight: .semibold))
                                Text(LabDeviceRules.nearbyDetail(settingUp: row.settingUp)).font(.system(size: 11))
                                    .foregroundStyle(row.settingUp ? AnyShapeStyle(Color.labAmberText) : AnyShapeStyle(.secondary))
                            }
                            Spacer(minLength: 8)
                            Button("Pair") { pair(row.id) }
                                .buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.regular)
                                .accessibilityLabel("Pair \(row.name)")
                                .accessibilityHint("Shows a code on that laptop's screen to type here")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .accessibilityElement(children: .contain)
                    }
                }
                .frame(maxWidth: 640)
            }
        }
    }

    private func sectionTitle(_ title: String, count: Int?) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 15, weight: .bold))
            if let count { Text("\(count)").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// One paired device.
struct LabDeviceTileView: View {
    let tile: LabPairedTile
    @Binding var info: String?
    var rename: (LabPairedTile) -> Void
    var identify: (LabPairedTile) -> Void
    var remove: (LabPairedTile) -> Void
    var identifyReason: String?
    var update: (LabPairedTile) -> Void = { _ in }
    var showSetup: (LabPairedTile) -> Void = { _ in }
    var openLive: (LabPairedTile) -> Void = { _ in }

    private var online: Bool { tile.chip.dot != .hollow }

    private var hasFooter: Bool { tile.update != .none || tile.setupNotice != nil || tile.justPaired }

    private var connected: Bool { tile.chip.dot == .connected }

    var body: some View {
        Button { if online { openLive(tile) } else { info = tile.id } } label: {
            VStack(alignment: .leading, spacing: 8) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    Text(tile.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                    LabChipView(chip: tile.chip)
                }
                .padding(.horizontal, 4).padding(.bottom, 2)
                // Room for the lines drawn over the tile below (a button cannot sit inside the tile's button).
                if hasFooter { footer.hidden().accessibilityHidden(true) }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .greenroomTile(role: .choice(selected: false), radius: 14)
        .overlay(alignment: .topTrailing) { menu.padding(14) }
        .overlay(alignment: .bottomLeading) { if hasFooter { footer.padding(8) } }
        .popover(isPresented: Binding(get: { info == tile.id }, set: { if !$0 && info == tile.id { info = nil } }), arrowEdge: .bottom) {
            LabDeviceInfoView(name: tile.name, chip: tile.chip, system: tile.system, pairedAt: tile.pairedAt)
        }
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LabDeviceViewRules.spoken(name: tile.name, chip: tile.chip))
        .accessibilityHint(online ? "Shows its screen live" : "Opens the device's details")
        .help(online ? "Watch \(tile.name) live" : "Details of \(tile.name)")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let notice = tile.setupNotice {
                LabSetupNotice(notice: notice, deviceName: tile.name, reason: tile.setupReason) { showSetup(tile) }
            } else if tile.justPaired {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 11))
                        Text(LabDeviceRules.readyWords).font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Brand.text)
                    Text(LabDeviceRules.startHint).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if tile.update != .none { LabUpdateRow(display: tile.update, deviceName: tile.name) { update(tile) } }
        }
        .padding(.horizontal, 4).padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var thumbnail: some View {
        ZStack {
            Color.black
            if let image = tile.thumbnail {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    .saturation(connected ? 1 : 0.2).opacity(connected ? 1 : 0.55)
            } else {
                Image(systemName: connected ? "display" : "display.trianglebadge.exclamationmark")
                    .font(.system(size: 26, weight: .light)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var menu: some View {
        Menu { menuItems } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(width: 26, height: 22)
                .background(Capsule().fill(Color.black.opacity(0.55)))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More for \(tile.name)")
        .accessibilityLabel("More for \(tile.name)")
    }

    @ViewBuilder private var menuItems: some View {
        Button("Watch Live") { openLive(tile) }.disabled(!online).help(online ? "" : "It is not on the network.")
        Button("Details") { info = tile.id }
        Button("Rename\u{2026}") { rename(tile) }
        Button("Identify") { identify(tile) }
            .disabled(identifyReason != nil).help(identifyReason ?? "Shows this device's name on its own screen for 3 seconds")
        switch tile.update {
        case let .available(_, version, why):
            Button(LabUpdateRules.buttonTitle(version: version)) { update(tile) }.disabled(why != nil).help(why ?? "Installs the new agent on this laptop")
        case let .failed(_, why):
            Button("Try the Update Again") { update(tile) }.disabled(why != nil).help(why ?? "Installs the new agent on this laptop")
        default: EmptyView()
        }
        Divider()
        Button("Remove\u{2026}", role: .destructive) { remove(tile) }
    }
}

/// A device's details, in a popover (from its tile, and from the control room's More menu).
struct LabDeviceInfoView: View {
    let name: String
    let chip: LabDeviceViewRules.Chip
    let system: String
    let pairedAt: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.system(size: 13, weight: .semibold))
            LabChipView(chip: chip)
            Divider()
            row("System", system)
            row("Paired", Date(timeIntervalSince1970: pairedAt).formatted(date: .abbreviated, time: .omitted))
        }
        .padding(14).frame(width: 240, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(value) }.font(.system(size: 12))
    }
}

// MARK: Permissions on the device

/// What is off on the device, in amber, and the button that opens its set-up window there.
struct LabSetupNotice: View {
    let notice: String
    let deviceName: String
    var reason: String?
    var show: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(notice).font(.system(size: 11)).foregroundStyle(Color.labAmberText)
                .fixedSize(horizontal: false, vertical: true)
            Button(LabDeviceRules.showSetupTitle(name: deviceName), action: show)
                .buttonStyle(.bordered).controlSize(.small).lineLimit(1)
                .unavailable(because: reason)
                .help(reason ?? "Opens the set-up window on \(deviceName)")
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: Agent update

/// The agent-update line of a device: available with Update, the running step, updated, or what went wrong with Try again.
/// `compact` is the control room's one-line form.
struct LabUpdateRow: View {
    let display: LabUpdateDisplay
    let deviceName: String
    var compact = false
    var update: () -> Void = {}

    var body: some View {
        switch display {
        case .none: EmptyView()
        case let .available(words, _, why):
            line { text(words, .secondary); button("Update", why) }
        case let .updating(words):
            line { ProgressView().controlSize(.small).scaleEffect(compact ? 0.7 : 1); text(words, .secondary) }
        case let .updated(words):
            line { Image(systemName: "checkmark.circle").font(.system(size: 11)).foregroundStyle(Brand.text); text(words, .secondary) }
        case let .failed(reason, why):
            line {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Color.labAmber)
                text(reason, Color.labAmberText).help(reason)
                button("Try again", why)
            }
        }
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }.accessibilityElement(children: .contain)
    }

    private func text(_ words: String, _ color: Color) -> some View {
        Text(words).font(.system(size: 11)).foregroundStyle(color).lineLimit(compact ? 1 : 3).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func button(_ title: String, _ why: String?) -> some View {
        let label = Button(title, action: update)
        Group {
            if compact { label.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.link) }
            else { label.buttonStyle(.bordered).controlSize(.small) }
        }
        .fixedSize()
        .unavailable(because: why)
        .help(why ?? "Installs the new agent on \(deviceName)")
        .accessibilityLabel("\(title): \(deviceName)")
    }
}

// MARK: The setup guide

/// First run, and from Help: three numbered steps in a narrow column.
struct LabSetupGuide: View {
    static let installCommand = "curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh"
    static let instructions = URL(string: "https://sibhimanyu.github.io/greenroom/lab/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up your lab laptops").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) {
                    Text("Three steps, once per laptop.").font(.callout).foregroundStyle(.secondary)
                    Link("Full instructions", destination: Self.instructions).font(.callout)
                }
            }
            step(1, "Install on each lab laptop") {
                body_("Open Terminal on the laptop, run this and type the admin password:")
                LabMonoField(text: Self.installCommand, copyHelp: "Copy the install command")
            }
            step(2, "On that laptop, click Allow all") {
                body_("A set-up window opens by itself and asks for each permission macOS needs.")
                LabTesterPreview()
            }
            step(3, "Come back here and press Pair") {
                body_("The laptop appears under Nearby. Press Pair, then type the code its window shows.")
            }
        }
    }

    private func body_(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func step<Content: View>(_ n: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Brand.buttonFill))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 14, weight: .semibold))
                content()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(n): \(title)")
    }
}

/// What the tester sees: the set-up window in small. A picture, not controls.
struct LabTesterPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What the tester sees").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 7) {
                Text(SetupRules.allowTitle).font(.system(size: 12, weight: .bold))
                VStack(spacing: 4) {
                    ForEach(SetupPermission.allCases.filter(\.required), id: \.self) { permission in
                        HStack(spacing: 8) {
                            Image(systemName: permission.symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                            Text(permission.name).font(.system(size: 11))
                            Spacer()
                            if permission == .screen {
                                Text("Allow").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                            } else {
                                Text("\u{2713} Allowed").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.text)
                            }
                        }
                    }
                }
                Text(SetupRules.allowAll).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Brand.buttonFill))
            }
            .padding(10).frame(width: 280)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The tester sees a window titled \(SetupRules.allowTitle), with an \(SetupRules.allowAll) button.")
    }
}

// MARK: The hub-fed page

struct LabDevicesView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    @State private var pairing: LabFoundDevice?
    @State private var removing: LabPairedTile?
    @State private var renaming: LabPairedTile?
    @State private var thumbnails: [String: CGImage] = [:]
    @State private var cannotOpen: String?

    private var tiles: [LabPairedTile] {
        let now = Date().timeIntervalSince1970
        return hub.rows.map { row in
            let device = hub.paired.first { $0.id == row.id }
            return LabPairedTile(id: row.id, name: row.name, chip: hub.chip(for: row.id, now: now), system: row.detail,
                                 thumbnail: thumbnails[row.id], pairedAt: device?.pairedAt ?? 0, update: hub.updateDisplay(for: row.id),
                                 setupNotice: hub.permissionNotice(for: row.id), setupReason: hub.showSetupBlockReason(for: row.id),
                                 justPaired: hub.justPaired == row.id)
        }
    }

    var body: some View {
        LabDevicesPage(
            paired: tiles,
            nearby: hub.pairable.map { LabNearbyRow(id: $0.id, name: $0.name, settingUp: $0.settingUp) },
            pair: { id in pairing = hub.pairable.first { $0.id == id } },
            rename: { renaming = $0 },
            identify: { _ = hub.identify(id: $0.id) },
            remove: { removing = $0 },
            showGuide: { model.showingGuide = true },
            identifyReason: hub.identifyReason,
            update: { hub.update(id: $0.id) },
            showSetup: { hub.showSetup(id: $0.id) },
            openLive: { cannotOpen = model.openLive(deviceID: $0.id) })
        .alert("Cannot show it live", isPresented: Binding(get: { cannotOpen != nil }, set: { if !$0 { cannotOpen = nil } })) {
            Button("OK", role: .cancel) { cannotOpen = nil }
        } message: { Text(cannotOpen ?? "") }
        .onAppear { hub.devicesOpened() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                hub.recheckPermissions()
            }
        }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
        .sheet(item: $renaming) { tile in
            LabRenameSheet(current: tile.name, others: hub.paired.filter { $0.id != tile.id }.map(\.name)) { name in
                hub.rename(id: tile.id, to: name)
            } done: { renaming = nil }
        }
        .confirmationDialog(removing.map { WifiDeviceRules.removeConfirmTitle(name: $0.name) } ?? "",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(WifiDeviceRules.removeConfirmButton, role: .destructive) { if let r = removing { hub.remove(id: r.id) }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("It is forgotten here and must be paired again with a new code.") }
        .navigationSubtitle("Devices")
        .task(id: hub.paired.map(\.id)) {
            var found: [String: CGImage] = [:]
            for device in hub.paired { if let image = LabThumbnailStore.shared.image(for: device.id) { found[device.id] = image } }
            thumbnails = found
        }
    }
}

/// Rename: one field, the Rename button says why it is dimmed.
struct LabRenameSheet: View {
    let current: String
    let others: [String]
    let commit: (String) -> String?
    let done: () -> Void
    @State private var name: String
    @State private var failure: String?

    init(current: String, others: [String], commit: @escaping (String) -> String?, done: @escaping () -> Void) {
        self.current = current; self.others = others; self.commit = commit; self.done = done
        _name = State(initialValue: current)
    }

    private var reason: String? { LabDeviceViewRules.renameBlockReason(name, others: others) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename device").font(.system(size: 17, weight: .bold))
            Text("This is the name on its tile, in New Session and in recordings. The laptop keeps its own name.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name).textFieldStyle(.greenroom).onSubmit(rename)
                .accessibilityLabel("Device name")
            if let failure { Text(failure).font(.callout).foregroundStyle(Color.labAmberText) }
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Rename", action: rename).buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction).unavailable(because: reason)
            }
        }
        .padding(22).frame(width: 400)
    }

    private func rename() {
        guard reason == nil else { return }
        if let why = commit(name) { failure = why } else { done() }
    }
}

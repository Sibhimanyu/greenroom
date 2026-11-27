//
//  AppPickerPopover.swift
//
//  "Which app is this piece?" as a searchable popover instead of a native menu
//  of ~100 rows. `AppPickerButton` is the button every call site uses; it
//  opens `AppPickerPopover` (a greenroomPopover, so Liquid Glass and the same
//  placement as the other popups). The list comes from the cached
//  `AppPickerCatalog`, rows are lazy and load their icon only when shown, and
//  the order and search are `AppPickerRules`.
//
import SwiftUI
import AppKit

/// The control: current app's icon and name; click to choose another.
struct AppPickerButton: View {
    let selectedID: String
    /// Shown when the selected app is not on this Mac (an import from another Mac).
    let fallbackName: String
    /// Apps that cannot be chosen (already in the layout).
    var excluded: Set<String> = []
    let choose: (String) -> Void

    @State private var open = false
    @State private var icon: NSImage?
    @ObservedObject private var catalog = AppPickerCatalog.shared

    private var name: String {
        catalog.apps.first { $0.bundleID == selectedID }?.name
            ?? AppCatalog.displayName(forBundleID: selectedID) ?? fallbackName
    }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Group {
                    if let icon { Image(nsImage: icon).resizable() } else { Color.clear }
                }
                .frame(width: 16, height: 16)
                Text(name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 160, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .task(id: selectedID) { icon = await AppIconCache.load(selectedID) }
        .greenroomPopover(isPresented: $open) {
            AppPickerPopover(selectedID: selectedID, excluded: excluded,
                             choose: { id in open = false; if id != selectedID { choose(id) } },
                             close: { open = false })
        }
        .accessibilityLabel("Choose app")
        .accessibilityValue(name)
    }
}

struct AppPickerPopover: View {
    let selectedID: String
    let excluded: Set<String>
    let choose: (String) -> Void
    let close: () -> Void

    @ObservedObject private var catalog = AppPickerCatalog.shared
    @State private var query = ""
    @State private var highlighted: String?
    @FocusState private var searchFocused: Bool

    static let width: CGFloat = 280
    static let height: CGFloat = 360
    static let rowHeight: CGFloat = 28

    private var entries: [AppPickerEntry] {
        catalog.apps.filter { !excluded.contains($0.bundleID) }.map {
            AppPickerEntry(id: $0.bundleID, name: $0.name, isRunning: catalog.runningIDs.contains($0.bundleID))
        }
    }

    var body: some View {
        let entries = entries
        let names = Dictionary(entries.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let s = AppPickerRules.sections(entries, pinnedID: AppCatalog.builtInBrowserID, query: query)
        let flat = s.flat
        let active = highlighted.flatMap { flat.contains($0) ? $0 : nil } ?? (s.searching ? flat.first : nil)

        VStack(spacing: 0) {
            searchField(flat: flat, active: active)
                .padding(8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if catalog.apps.isEmpty {
                            Text("Looking for apps\u{2026}")
                                .font(.caption).foregroundStyle(.secondary).padding(12)
                        } else if flat.isEmpty {
                            Text("No app matches \u{2018}\(query.trimmingCharacters(in: .whitespaces))\u{2019}")
                                .font(.caption).foregroundStyle(.secondary).padding(12)
                        }
                        group(nil, s.pinned, names, active)
                        group(s.searching ? nil : "Running now", s.running, names, active)
                        group(s.searching ? nil : "All apps", s.all, names, active)
                    }
                    .padding(6)
                }
                .onChange(of: highlighted) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .frame(width: Self.width, height: Self.height)
        .onExitCommand(perform: close)
        .onAppear {
            catalog.refreshIfStale()
            searchFocused = true
        }
        .onChange(of: query) { _, _ in highlighted = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Choose app")
    }

    @ViewBuilder
    private func group(_ title: String?, _ ids: [String], _ names: [String: String], _ active: String?) -> some View {
        if !ids.isEmpty {
            if let title {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(ids, id: \.self) { id in
                AppPickerRow(bundleID: id, name: names[id] ?? id, selected: id == selectedID,
                             active: id == active,
                             hover: { if $0 { highlighted = id } },
                             pick: { choose(id) })
                    .id(id)
            }
        }
    }

    private func searchField(flat: [String], active: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Search apps", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
                .onSubmit { if let id = active ?? flat.first { choose(id) } }
                .onKeyPress(.downArrow) { step(1, flat, active); return .handled }
                .onKeyPress(.upArrow) { step(-1, flat, active); return .handled }
                .accessibilityLabel("Search apps")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .strokeBorder(searchFocused ? Brand.green : Color.secondary.opacity(0.25), lineWidth: searchFocused ? 2 : 1))
    }

    private func step(_ by: Int, _ flat: [String], _ active: String?) {
        let current = active.flatMap { flat.firstIndex(of: $0) }
        if let next = AppPickerRules.move(from: current, by: by, count: flat.count) { highlighted = flat[next] }
    }
}

private struct AppPickerRow: View {
    let bundleID: String
    let name: String
    let selected: Bool
    let active: Bool
    let hover: (Bool) -> Void
    let pick: () -> Void

    @State private var icon: NSImage?

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                Group {
                    if let icon { Image(nsImage: icon).resizable() } else { Color.clear }
                }
                .frame(width: 16, height: 16)
                Text(name).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.green)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: AppPickerPopover.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(active ? Color.primary.opacity(0.09) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover(perform: hover)
        .task { icon = await AppIconCache.load(bundleID) }
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

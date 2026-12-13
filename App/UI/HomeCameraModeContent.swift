//
//  HomeCameraModeContent.swift
//
//  The drawing of Home's Camera pop-out (docs/specs/studio-recording.md, R45), from plain values and closures so the
//  off-screen render compiles it as it is: one mode choice (One camera / Two cameras /
//  Auto-switch) with a line saying what the meeting gets, then what the mode needs: a list of cameras (One), two
//  pickers (Two cameras), or two pickers and the switching controls (Auto-switch). The adapter that reads and writes
//  the coordinator is HomeCameraPanel.swift. Pure rules: CameraModeRules, CameraPanelRules.
//
import SwiftUI

struct HomeCameraModeContent: View {
    var headerValue: String
    var art: AnyView?
    /// R45.8: nothing selected is Off: no switch; the mode choice hides and the list shows with nothing checked.
    var off: Bool
    /// "No camera found." with no camera device at all (R18.10): nothing else shows.
    var noCameraNote: String?
    /// R45.5: the modes this Mac offers; one entry hides the mode row.
    var modes: [CameraMode]
    var mode: CameraMode
    /// R45.2: One camera's list (no Desk View), the chosen one checked.
    var rows: [PhoneCameraRules.ListRow]
    var offersAddPhone: Bool
    /// R45.3, R45.4: the two pickers.
    var first: CameraModeRules.Picker
    var second: CameraModeRules.Picker
    /// R36.1 / R36.2: one quiet line (a slot notice, or why the meeting sees the main camera alone).
    var notice: String?
    var fallback: String?
    var dwell: Double
    var transition: CameraTransition
    var setMode: (CameraMode) -> Void
    var pickRow: (String) -> Void
    var pickFirst: (String) -> Void
    var pickSecond: (String) -> Void
    var setDwell: (Double) -> Void
    var setTransition: (CameraTransition) -> Void
    var addPhone: () -> Void
    var more: () -> Void

    /// Rows shown before the list scrolls on its own (R45.7), 34pt rows 2pt apart.
    static let visibleRows = 5

    var body: some View {
        HomeTilePanel(
            title: "Camera",
            summary: "Your camera for the meeting and the recording.",
            value: headerValue, art: art,
            moreTitle: "More camera settings\u{2026}", onMore: more
        ) {
            if let noCameraNote {
                Text(noCameraNote).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                let showsModes = CameraModeRules.showsModeRow(available: modes, off: off)
                if showsModes { modeChoice }
                if let line = CameraModeRules.caption(mode: mode, off: off, showsModeRow: showsModes) {
                    captionLines(line)
                }
                if off || mode == .one {
                    oneCamera
                } else {
                    pickers
                    if mode == .auto { switching }
                }
            }
        }
    }

    // MARK: Mode

    private var modeChoice: some View {
        HomeTileChoiceRow(
            choices: modes.map { HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: $0.symbol, selected: $0 == mode) },
            tileWidth: HomeTileMetrics.tileWidth(count: modes.count),
            pick: { setMode(modes[$0]) })
    }

    private func captionLines(_ line: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let fallback, !off {
                Text(fallback).font(.system(size: 11)).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: One camera (R45.2)

    @ViewBuilder private var oneCamera: some View {
        VStack(alignment: .leading, spacing: 2) {
            list
            if offersAddPhone {
                Button(action: addPhone) {
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 13)).frame(width: 24)
                        Text(CameraCardRules.addPhoneTitle).font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Brand.link)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(CameraCardRules.addPhoneHelp)
            }
        }
    }

    @ViewBuilder private var list: some View {
        let body = HomeTileList(rows: rows, selected: { $0.selected }, autofocus: true,
                                pick: { if rows.indices.contains($0) { pickRow(rows[$0].id) } }) { row, keyed in
            HomeTileListRow(symbol: row.kind?.symbol ?? "web.camera", title: row.name, detail: nil, selected: row.selected,
                            keyFocused: keyed) { pickRow(row.id) }
                .help(row.selected ? CameraModeRules.clickAgainHelp : row.name)
        }
        if rows.count > Self.visibleRows {
            ScrollView(.vertical) { body }.frame(height: CGFloat(Self.visibleRows) * 36)
        } else {
            body
        }
    }

    // MARK: Two cameras and Auto-switch (R45.3, R45.4)

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 6) {
            CameraPickerRow(label: CameraModeRules.pickerLabels.first, picker: first, pick: pickFirst)
            CameraPickerRow(label: CameraModeRules.pickerLabels.second, picker: second, pick: pickSecond)
            if let notice {
                Text(notice).font(.system(size: 11)).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var switching: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Switch after").font(.system(size: 12))
                    Spacer()
                    Text(String(format: "%.1f s", dwell))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { dwell }, set: setDwell), in: 0.5...6, step: 0.5)
                    .controlSize(.small)
                    .accessibilityLabel("Switch after")
                    .accessibilityValue(String(format: "%.1f seconds", dwell))
            }
            .help("How long you must face another camera before the view cuts to it.")
            HomeTileChoiceRow(
                choices: CameraTransition.allCases.map {
                    HomeTileChoice(id: $0.rawValue, title: $0.label,
                                   symbol: $0 == .cut ? "arrow.left.arrow.right" : "circle.lefthalf.filled",
                                   selected: $0 == transition)
                },
                tileWidth: HomeTileMetrics.tileWidth(count: 2),
                pick: { setTransition(CameraTransition.allCases[$0]) })
        }
    }
}

/// "First  [camera v]": a label and a menu of the cameras that are not the other picker's.
struct CameraPickerRow: View {
    let label: String
    let picker: CameraModeRules.Picker
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Menu {
                ForEach(picker.options) { option in
                    Button { pick(option.id) } label: {
                        if option.selected { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                    }
                    .help(option.selected ? CameraModeRules.clickAgainHelp : option.name)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: picker.kind?.symbol ?? CameraSourceKind.external.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(picker.missing || picker.selectedID.isEmpty ? Color.secondary : Brand.link)
                        .frame(width: 20)
                    Text(picker.title).font(.system(size: 12))
                        .foregroundStyle(picker.missing || picker.selectedID.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel("\(label) camera")
            .accessibilityValue(picker.title)
        }
    }
}

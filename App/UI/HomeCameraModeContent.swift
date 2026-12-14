//
//  HomeCameraModeContent.swift
//
//  The drawing of Home's Camera pop-out (docs/specs/studio-recording.md, R45), from plain values and closures so the
//  off-screen render compiles it as it is: one mode choice (One camera / Two cameras /
//  Auto-switch) with a line saying what the meeting gets, then what the mode needs: a list of cameras (One), two
//  pickers (Two cameras, Auto-switch; the switch timing and transition live in Settings > Devices). The adapter that reads and writes
//  the coordinator is HomeCameraPanel.swift. Pure rules: CameraModeRules, CameraPanelRules.
//
import SwiftUI

/// R58.2, R61: what Record mode's merged Recording pop-out adds under the camera: the camera shape, a quiet "Reset
/// arrangement" while the pieces are not where they start, and the folder. No scenes (R61.1). Plain values, so the render
/// compiles it as it is.
struct RecordingExtras {
    var showFolder: () -> Void
    /// R60.9: the shape of your camera where it sits over your screen.
    var shape: RecordingCameraShape = .rounded
    var setShape: (RecordingCameraShape) -> Void = { _ in }
    /// R61.4: nil while the current combination is at its starting arrangement (no row); else puts it back.
    var resetArrangement: (() -> Void)? = nil
}

/// R68: the camera look on Home: the same settings as Settings > Devices (`CameraLookModel`), as plain values and closures.
struct HomeCameraLook {
    var background: CameraBackground
    var image: String
    var mirror: Bool
    var setBackground: (CameraBackground) -> Void
    var setImage: (String) -> Void
    var setMirror: (Bool) -> Void
    var choose: () -> Void
}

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
    /// R49.5: the saved main camera is a phone that is away: one quiet line naming the stand-in.
    var awayNote: String? = nil
    var fallback: String?
    /// R49.3: how Two cameras sit in the picture; the mode's caption words depend on it and on Record mode (R49.4).
    var arrangement: CameraArrangement? = nil
    var sessionMode: SessionMode = .meeting
    /// R69.3: how the screen reaches the meeting, for the caption (nil: the usual one).
    var shareDelivery: ShareDeliveryRules.State? = nil
    var setArrangement: (CameraArrangement) -> Void = { _ in }
    /// R59.7: one "Follow me" switch for the cameras in use; nil hides it (camera off, no camera).
    var followMe: Bool? = nil
    var setFollowMe: (Bool) -> Void = { _ in }
    /// R68: Background (Blur / Image) and Mirror. nil hides both (camera off, no camera).
    var look: HomeCameraLook? = nil
    var setMode: (CameraMode) -> Void
    var pickRow: (String) -> Void
    var pickFirst: (String) -> Void
    var pickSecond: (String) -> Void
    var addPhone: () -> Void
    var more: () -> Void
    /// R58: Record mode's merged tile. nil: the plain Camera pop-out (Meeting mode).
    var recording: RecordingExtras? = nil

    /// Rows shown before the list scrolls on its own (R45.7), 34pt rows 2pt apart.
    static let visibleRows = 5

    var body: some View {
        HomeTilePanel(
            title: recording == nil ? "Camera" : RecordTileRules.label,
            summary: recording == nil ? CameraPictureRules.panelSummary(recordMode: sessionMode == .record) : RecordTileRules.summary,
            value: headerValue, art: art,
            moreTitle: recording == nil ? "More camera settings\u{2026}" : RecordTileRules.moreTitle, onMore: more
        ) {
            if let noCameraNote {
                Text(noCameraNote).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                let showsModes = CameraModeRules.showsModeRow(available: modes, off: off)
                if showsModes { modeChoice }
                let usual = CameraModeRules.caption(mode: mode, off: off, showsModeRow: showsModes,
                                                    arrangement: arrangement, recordMode: sessionMode == .record)
                // R69.3: with In my video and a share, one line says the screen is in the picture (even with One camera).
                let line = shareDelivery.map { ShareDeliveryRules.cameraCaption($0, usual: usual ?? "") }.flatMap { $0.isEmpty ? nil : $0 } ?? usual
                if let line {
                    captionLines(line)
                }
                if off || mode == .one {
                    oneCamera
                } else {
                    pickers
                }
                if let look, HomeCameraLookRules.showsSection(cameraOff: off) {
                    HomeCameraBackgroundSection(look: look, sessionMode: sessionMode, mode: mode)
                }
                if let followMe, !off {
                    HomeTileToggleRow(title: "Follow me", isOn: Binding(get: { followMe }, set: setFollowMe),
                                      help: "Keeps you in frame as you move. Best with a wide camera.")
                }
                if let look, HomeCameraLookRules.showsSection(cameraOff: off) {
                    HomeTileToggleRow(title: HomeCameraLookRules.mirrorTitle,
                                      isOn: Binding(get: { look.mirror }, set: look.setMirror),
                                      help: HomeCameraLookRules.mirrorHelp)
                }
            }
            if let recording { recordingSections(recording) }
        }
    }

    // MARK: Record mode's extras (R58.2)

    @ViewBuilder private func recordingSections(_ extra: RecordingExtras) -> some View {
        if let reset = extra.resetArrangement {
            Button(action: reset) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 13)).frame(width: 24)
                    Text(RecordTileRules.resetTitle).font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Brand.link)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(RecordTileRules.resetHelp)
        }
        HomeCameraShapeSection(shape: extra.shape, set: extra.setShape)
        HomeSavedInSection(show: extra.showFolder)
    }

    // MARK: Mode

    private var modeChoice: some View {
        HomeTileChoiceRow(
            choices: modes.map {
                HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: $0.symbol, selected: $0 == mode,
                               help: $0 == mode ? CameraModeRules.modeOffHint : nil,
                               hint: $0 == mode ? CameraModeRules.modeOffHint : nil)
            },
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
            if let awayNote, !off {
                Text(awayNote).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).padding(.bottom, 4)
            }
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
            if mode == .two, sessionMode != .record {
                // R49.3: how the two sit in the one picture: two small tiles.
                HomeTileChoiceRow(
                    choices: CameraArrangement.allCases.map {
                        HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: $0.symbol, selected: $0 == (arrangement ?? .sideBySide))
                    },
                    tileWidth: HomeTileMetrics.tileWidth(count: 2),
                    pick: { setArrangement(CameraArrangement.allCases[$0]) })
            }
            if let notice {
                Text(notice).font(.system(size: 11)).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

/// R60.9: "Your camera in the recording" on Home (Meeting mode's Recording pop-out and Record mode's Recording tile): the
/// same saved setting as Settings > Recording. Rounded / Circle / Cutout, where your camera sits over your screen.
struct HomeCameraShapeSection: View {
    let shape: RecordingCameraShape
    let set: (RecordingCameraShape) -> Void

    static func symbol(_ s: RecordingCameraShape) -> String {
        switch s {
        case .rounded: return "person.crop.rectangle"
        case .circle: return "person.crop.circle"
        case .cutout: return "person.fill"
        }
    }

    var body: some View {
        let all = RecordingCameraShape.allCases
        HomeTileSection(title: "Your camera in the recording") {
            HomeTileChoiceRow(
                choices: all.map { HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: Self.symbol($0),
                                                  selected: $0 == shape, help: $0.detail) },
                tileWidth: HomeTileMetrics.tileWidth(count: all.count),
                pick: { set(all[$0]) })
            Text("Used where your camera sits over your screen. Zoom always gets the plain picture.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// R68: "Background": Blur and Image tiles (nothing selected is no background; the selected one tapped again turns it
/// off), the picture thumbnails when Image is chosen, and one caption true by mode.
struct HomeCameraBackgroundSection: View {
    let look: HomeCameraLook
    let sessionMode: SessionMode
    let mode: CameraMode

    private typealias Rules = HomeCameraLookRules

    var body: some View {
        let tiles = Rules.Tile.allCases
        let chosen = Rules.selected(look.background)
        HomeTileSection(title: Rules.sectionTitle) {
            HomeTileChoiceRow(
                choices: tiles.map { HomeTileChoice(id: $0.id, title: $0.title, symbol: $0.symbol, selected: $0 == chosen,
                                                    help: $0 == chosen ? Rules.clickAgainHelp : $0.help,
                                                    hint: $0 == chosen ? Rules.clickAgainHelp : nil) },
                tileWidth: HomeTileMetrics.tileWidth(count: tiles.count),
                pick: { look.setBackground(Rules.tapped(tiles[$0], current: look.background)) })
            Collapsible(hidden: !Rules.showsPictures(look.background)) {
                pictures.padding(.vertical, 2)
            }
            Text(Rules.caption(recordMode: sessionMode == .record, mode: mode))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The five pictures, the user's own when there is one, then "+" (the existing chooser).
    private var pictures: some View {
        let size = CGSize(width: 38, height: 28)
        let custom = CameraBackgroundLibrary.customFileURL
        let slots = Rules.slots(customChosen: CameraBackgroundPreset.isCustomPicture(look.image), customFileExists: custom != nil)
        return HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { _, slot in
                switch slot {
                case .preset(let key):
                    let preset = CameraBackgroundPreset(rawValue: key)
                    BackgroundThumb(url: preset?.url, title: preset?.label ?? key,
                                    selected: Rules.isSelected(slot, choice: look.image), size: size, radius: 8) { look.setImage(key) }
                case .yours(let exists):
                    BackgroundThumb(url: exists ? custom : nil, title: "Yours",
                                    selected: Rules.isSelected(slot, choice: look.image), size: size, radius: 8) {}
                }
            }
            Button(action: look.choose) {
                Image(systemName: "plus").font(.system(size: 13, weight: .regular)).foregroundStyle(Color.secondary)
                    .frame(width: size.width, height: size.height)
            }
            .greenroomTile(role: .choice(selected: false), radius: 8)
            .help("Use a picture of your own")
            .accessibilityLabel("Choose your own background picture")
            Spacer(minLength: 0)
        }
    }
}

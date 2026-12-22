//
//  EditorInspector.swift
//  Greenroom
//
//  The editor's side panel (docs/specs/editor-redesign.md R34 to R38): what is selected decides what
//  it shows. Nothing selected is the whole video (a list of the edits, the sound, the picture); a
//  picked stretch lists what can be done to it; a removed stretch, a speed change, a blur, text or
//  arrow, the music, a voice and a joined video each show their own settings. It replaces "Your
//  edits", the Effects popover, the floating Remove / Speed / Blur pill and both music popovers.
//  The deciding is in InspectorRules.swift; every edit here goes through the editor's own methods,
//  so it lands in the undo history (one step per burst).
//
import SwiftUI

struct EditorInspector<Transcript: View>: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ViewBuilder let transcript: () -> Transcript
    @State private var tab = "Edits"

    private var subject: InspectorSubject { InspectorRules.subject(vm.inspectorFacts) }

    var body: some View {
        VStack(spacing: 0) {
            GreenroomSegmented("Side", selection: $tab, options: ["Edits", "Transcript"]) { Text($0) }
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 14)
            if tab == "Transcript" {
                transcript()
            } else {
                InspectorPage(subject: subject)
            }
        }
        // Picking or clicking something goes straight to what it is about.
        .onChange(of: subject) { _, now in if now != .nothing { tab = "Edits" } }
    }
}

/// The page itself: header, the subject's content, the pinned footer.
struct InspectorPage: View {
    @EnvironmentObject private var vm: EditorViewModel
    let subject: InspectorSubject

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            footer
        }
        .animation(.snappy(duration: 0.25), value: subject)
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 18, weight: .heavy))
                .tracking(-0.3)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// A joined take and a marked clip are titled by their own name (P6, m10).
    private var title: String {
        switch subject {
        case .clip:
            return vm.mergeClips.first(where: { $0.id == vm.selectedMergeID }).map { vm.joinSource(for: $0.url).name }
                ?? InspectorRules.title(subject)
        case .markedClip:
            return vm.selectedMarked?.placed.label ?? InspectorRules.title(subject)
        case .section:
            return vm.selectedSection?.name ?? InspectorRules.title(subject)
        case .layer(let kind) where kind == .boxPlacement || kind == .hideBox || (kind == .cameraPlacement && vm.isMeetingTake):
            // A box's change is named by its box: "Active speaker: moved".
            guard let edit = vm.selectedLayerEdit else { return InspectorRules.title(subject) }
            return SceneBoxWords.label(edit, meeting: vm.isMeetingTake, names: vm.takeCompose.names)
        default:
            return InspectorRules.title(subject)
        }
    }

    private var subtitle: String {
        switch subject {
        case .nothing:
            return InspectorRules.lengthLine(original: vm.duration, saved: vm.editedDuration)
        case .pick:
            guard let s = vm.selection else { return "" }
            return InspectorRules.rangeLine(s.lowerBound, s.upperBound)
        case .cut:
            guard let c = vm.cuts.first(where: { $0.id == vm.selectedCutID }) else { return "" }
            return InspectorRules.rangeLine(c.start, c.end)
        case .speed:
            guard let s = vm.speedSegments.first(where: { $0.id == vm.selectedSpeedID }) else { return "" }
            return "\(InspectorRules.factorText(s.factor)) \u{00B7} \(InspectorRules.rangeLine(s.start, s.end))"
        case .mark:
            guard let a = vm.annotations.first(where: { $0.id == vm.selectedAnnotationID }) else { return "" }
            return InspectorRules.rangeLine(a.start, a.end)
        case .music:
            return vm.overlayAudioURL?.deletingPathExtension().lastPathComponent ?? ""
        case .voice:
            return voiceName ?? ""
        case .clip:
            guard let index = vm.mergeClips.firstIndex(where: { $0.id == vm.selectedMergeID }) else { return "" }
            return vm.joinedTakeLine(index: index)
        case .markedClip:
            guard let marked = vm.selectedMarked else { return "" }
            return "\(vm.joinSource(for: marked.take).name) \u{00B7} \(InspectorRules.rangeLine(marked.placed.start, marked.placed.end))"
        case .section:
            guard let s = vm.selectedSection else { return "" }
            return InspectorRules.rangeLine(Double(s.startMs) / 1000, Double(s.endMs) / 1000)
        case .layer:
            if let change = vm.selectedCameraChange {
                return "At \(LaneWords.clock(LayerEditTimes.timeline(change.time, videoStart: vm.takeCompose.videoStart))) \u{00B7} \(CameraChanges.style(change))"
            }
            guard let b = vm.layerBlocks.first(where: { $0.id == vm.selectedLayerEditID }) else { return "" }
            return InspectorRules.rangeLine(b.start, b.end)
        }
    }

    private var voiceName: String? {
        vm.voices.entries.first { $0.file == vm.selectedVoiceFile }?.name
    }

    // MARK: footer (pinned)

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            lengthRow("Original", vm.duration)
            lengthRow("Saves as", vm.editedDuration, strong: true)
            Text(InspectorRules.footerNote())
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }

    private func lengthRow(_ label: String, _ seconds: Double, strong: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.callout.weight(strong ? .semibold : .regular))
                .foregroundStyle(strong ? Color.primary : Color.secondary)
            Spacer(minLength: 8)
            Text(SessionDetailRules.clock(seconds))
                .font(.system(size: 13, weight: strong ? .semibold : .regular, design: .monospaced))
                .monospacedDigit()
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: content by subject

    @ViewBuilder private var content: some View {
        switch subject {
        case .nothing: ThisVideoSections()
        case .pick: PickSections()
        case .cut: CutSections()
        case .speed: SpeedSections()
        case .mark: MarkSections()
        case .music: MusicSections()
        case .voice: VoiceSections()
        case .clip: JoinedTakeSections()
        case .markedClip: MarkedClipSections()
        case .section: SectionInspectorPage()
        case .layer: LayerEditSections(compose: vm.takeCompose)
        }
    }
}

// MARK: - Pieces the pages share

/// A section: an eyebrow (bold caps in the text green) over its content.
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            EditorPanelHeader(title: title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row you can press: a quinary tile with an icon, a title, one line under it and an optional key.
struct InspectorRow: View {
    let icon: String
    let title: String
    var detail: String = ""
    var key: String = ""
    var tint: Color?
    var enabled = true
    var trailing: (icon: String, help: String, action: () -> Void)?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 14))
                        .foregroundStyle(tint ?? Brand.text)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(tint ?? Color.primary)
                            .lineLimit(1)
                        if !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: 4)
                    if !key.isEmpty {
                        Text(key)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.08)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            if let trailing {
                Button(action: trailing.action) {
                    Image(systemName: trailing.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(trailing.help)
                .accessibilityLabel(trailing.help)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quinary))
        .opacity(enabled ? 1 : 0.5)
        .accessibilityElement(children: .contain)
    }
}

/// Two time fields for a range ("Starts", "Ends"). Typing a time and pressing Return, or leaving
/// the field, applies it (one undo step); a bad time puts the old one back.
struct InspectorTimes: View {
    let start: Double
    let end: Double
    let duration: Double
    let minLength: Double
    /// Called once per commit, with the new range.
    let onCommit: (Double, Double) -> Void

    var body: some View {
        HStack(spacing: 10) {
            field("Starts", value: start) { new in
                let r = TimeField.clamp(start: new, end: end, editedStart: true, duration: duration, minLength: minLength)
                onCommit(r.start, r.end)
            }
            field("Ends", value: end) { new in
                let r = TimeField.clamp(start: start, end: new, editedStart: false, duration: duration, minLength: minLength)
                onCommit(r.start, r.end)
            }
        }
    }

    private func field(_ label: String, value: Double, commit: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TimeTextField(seconds: value, label: label, commit: commit)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TimeTextField: View {
    let seconds: Double
    let label: String
    let commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0:00", text: $text)
            .textFieldStyle(.greenroom)
            .font(.system(size: 12, design: .monospaced))
            .focused($focused)
            .onAppear { text = InspectorRules.clock(seconds) }
            .onChange(of: seconds) { _, now in if !focused { text = InspectorRules.clock(now) } }
            .onSubmit(apply)
            .onChange(of: focused) { _, now in if !now { apply() } }
            .accessibilityLabel(label)
    }

    private func apply() {
        if let parsed = TimeField.parse(text), abs(parsed - seconds) > 0.05 {
            commit(parsed)
        }
        text = InspectorRules.clock(seconds)
    }
}

/// A destructive action: red, last in its page.
struct DestructiveRow: View {
    let title: String
    let icon: String
    var key = "\u{232B}"
    let action: () -> Void
    var body: some View {
        InspectorRow(icon: icon, title: title, key: key, tint: EditorTheme.danger, action: action)
    }
}

// MARK: - Nothing selected: This video (R36)

private struct ThisVideoSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    private var facts: InspectorRules.EditFacts {
        var f = InspectorRules.EditFacts()
        f.trimStart = vm.trimStart
        f.trimEnd = vm.trimEnd
        f.duration = vm.duration
        f.cuts = vm.cuts.map { $0.end - $0.start }
        f.speeds = vm.speedSegments.map { (factor: $0.factor, length: $0.end - $0.start) }
        f.blurs = vm.annotations.filter { $0.kind == .blur }.count
        f.texts = vm.annotations.filter { $0.kind == .text }.count
        f.arrows = vm.annotations.filter { $0.kind == .arrow }.count
        f.crop = vm.cropRect != nil
        f.musicName = vm.overlayAudioURL?.deletingPathExtension().lastPathComponent
        f.joinedCount = vm.mergeClips.count
        return f
    }

    private var showsPicture: Bool { vm.takeCompose.showsLayerControls || InspectorRules.showsRecordedInput(hasEvents: vm.hasRecordedEvents) }

    var body: some View {
        if let box = vm.selectedSceneBox, vm.takeCompose.showsLayerControls {
            SceneBoxSection(compose: vm.takeCompose, box: box)
            if let camera = box.piece, camera.isCamera { FollowSection(follow: vm.follow, piece: camera) }
        }
        let rows = InspectorRules.editRows(facts)
        AddSectionRow()
        InspectorSection(title: "Edits") {
            let boxes = vm.boxEditRows
            if rows.isEmpty && boxes.isEmpty {
                Text("Nothing edited yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(boxes, id: \.id) { row in
                    InspectorRow(icon: row.icon, title: row.title, detail: row.detail,
                                 trailing: (icon: "xmark", help: "Delete this change", action: { vm.removeBoxEdit(id: row.id) })) {
                        vm.selectLayerEdit(id: row.id)
                    }
                }
                ForEach(rows, id: \.title) { row in
                    InspectorRow(icon: icon(row.target), title: row.title, detail: row.detail,
                                 trailing: trailing(row.target)) { open(row.target) }
                }
            }
        }
        if vm.voices.availability != .none {
            InspectorSection(title: "Sound") {
                EditorVoicesSection(voices: vm.voices)
            }
        }
        if showsPicture {
            InspectorSection(title: "Picture") {
                EditorTakeComposeSection(compose: vm.takeCompose)
                if InspectorRules.showsRecordedInput(hasEvents: vm.hasRecordedEvents) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Click ripples", isOn: $vm.showClickRipples)
                            .help("Show a ripple wherever you clicked while recording")
                        Toggle("Keystrokes", isOn: $vm.showKeystrokes)
                            .help("Show the keys you pressed on screen")
                        Toggle("Auto zoom", isOn: $vm.autoZoom)
                            .help("Zoom in around your clicks")
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
        }
    }

    private func icon(_ target: InspectorRules.EditTarget) -> String {
        switch target {
        case .trim: "arrow.left.and.right.square"
        case .cut: "scissors"
        case .speed: "speedometer"
        case .mark: VisibilitySymbol.blur.name
        case .crop: "crop"
        case .music: "music.note"
        case .joined: "plus.rectangle.on.rectangle"
        }
    }

    private func trailing(_ target: InspectorRules.EditTarget) -> (icon: String, help: String, action: () -> Void)? {
        switch target {
        case .trim: ("arrow.uturn.backward", "Put the ends back", { vm.resetTrim() })
        case .crop: ("xmark", "Clear the crop", { vm.setCrop(nil) })
        default: nil
        }
    }

    private func open(_ target: InspectorRules.EditTarget) {
        switch target {
        case .trim: vm.seek(to: vm.trimStart > 0.05 ? vm.trimStart : vm.trimEnd)
        case .cut: if let c = vm.cuts.first { vm.selectCut(id: c.id); vm.seek(to: c.start) }
        case .speed: if let s = vm.speedSegments.first { vm.selectSpeed(id: s.id); vm.seek(to: s.start) }
        case .mark: if let a = vm.annotations.first { vm.selectAnnotation(id: a.id); vm.seek(to: a.start) }
        case .crop: vm.isCropping = true
        case .music: vm.selectMusic()
        case .joined: if let m = vm.mergeClips.first { vm.selectMerge(id: m.id) }
        }
    }
}

// MARK: - A picked stretch (R35)

private struct PickSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        ForEach(Array(InspectorRules.pickSections.enumerated()), id: \.element.title) { offset, section in
            // The screen and the camera (P4) sit between the whole video and the picture.
            if offset == 1 {
                // P6 (R87): mark the stretch as a clip of its take, right after what acts on the whole video.
                MarkAsClipSection()
                LayerPickSections(compose: vm.takeCompose)
            }
            InspectorSection(title: section.title) {
                ForEach(section.actions, id: \.self) { action in
                    row(action)
                    if action == .speed, vm.speedPanelOpen {
                        SpeedControls(onDone: { vm.speedPanelOpen = false })
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quinary))
                    }
                }
            }
        }
        Text("Esc lets go of the stretch.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func row(_ action: InspectorRules.PickAction) -> some View {
        InspectorRow(icon: icon(action), title: InspectorRules.name(action), detail: InspectorRules.detail(action),
                     // Shift-B blurs the screen instead when the layers can be edited (P4).
                     key: action == .blur && vm.layerAccess.isUsable ? "" : InspectorRules.key(action)) {
            switch action {
            case .remove: vm.removeSelection()
            case .speed: vm.speedPanelOpen.toggle()
            case .blur: vm.beginAnnotationPlacement(.blur)
            case .text: vm.beginAnnotationPlacement(.text)
            case .arrow: vm.beginAnnotationPlacement(.arrow)
            }
        }
        .help(InspectorRules.detail(action))
    }

    private func icon(_ action: InspectorRules.PickAction) -> String {
        switch action {
        case .remove: "minus.square"
        case .speed: "speedometer"
        case .blur: VisibilitySymbol.blur.name
        case .text: "textformat"
        case .arrow: "arrow.up.right"
        }
    }
}

/// Speed for the picked stretch, or the whole video: the dial, what it covers, Apply.
struct SpeedControls: View {
    @EnvironmentObject private var vm: EditorViewModel
    var onDone: () -> Void
    @State private var factor: Double = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A custom control: the AppKit-backed Slider rendered broken on a first layout pass.
            SpeedDial(value: $factor)
            HStack {
                Text("0.25\u{00D7}").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("8\u{00D7}").font(.caption2).foregroundStyle(.secondary)
            }
            let span = vm.toolSpan(defaultLength: 10)
            Text("For \(TimeFormatting.clock(span.0)) to \(TimeFormatting.clock(span.1)). Below 1\u{00D7} is slow motion; the saved video is shortened or stretched to match.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    vm.applySpeedToSelection(factor: factor)
                    onDone()
                } label: {
                    Text("Apply \(InspectorRules.factorText(factor))")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.buttonFill)
                .disabled(abs(factor - 1) < 0.01)
                Button("Whole video") {
                    vm.applySpeedToWholeVideo(factor: factor)
                    onDone()
                }
                .disabled(abs(factor - 1) < 0.01)
            }
        }
    }
}

// MARK: - A removed stretch

private struct CutSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if let cut = vm.cuts.first(where: { $0.id == vm.selectedCutID }) {
            InspectorSection(title: "Times") {
                InspectorTimes(start: cut.start, end: cut.end, duration: vm.timelineDuration, minLength: 0.15) { s, e in
                    vm.pushUndo()
                    vm.setCutRange(id: cut.id, start: s, end: e)
                }
                Text("Drag its edges on the timeline, or type a time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            InspectorSection(title: "Removed") {
                InspectorRow(icon: "arrow.uturn.backward.square", title: "Put it back",
                             detail: "\(TimeFormatting.spoken(cut.duration)) returns to the video", key: "\u{232B}") {
                    vm.deleteSelectedCut()
                }
            }
        }
    }
}

// MARK: - A speed change

private struct SpeedSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if let seg = vm.speedSegments.first(where: { $0.id == vm.selectedSpeedID }) {
            InspectorSection(title: "How fast") {
                SpeedDial(value: Binding(get: { seg.factor }, set: { vm.setSpeedFactor(id: seg.id, factor: $0) }))
                HStack {
                    Text("0.25\u{00D7}").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text("8\u{00D7}").font(.caption2).foregroundStyle(.secondary)
                }
            }
            InspectorSection(title: "Times") {
                InspectorTimes(start: seg.start, end: seg.end, duration: vm.timelineDuration, minLength: 0.3) { s, e in
                    vm.pushUndo()
                    vm.setSpeedRange(id: seg.id, start: s, end: e)
                }
                Button("For the whole video") { vm.applySpeedToWholeVideo(factor: seg.factor) }
                    .controlSize(.small)
            }
            InspectorSection(title: "Remove") {
                DestructiveRow(title: "Remove speed", icon: "trash") { vm.removeSpeedSegment(id: seg.id) }
            }
        }
    }
}

// MARK: - A blur, text or arrow

private struct MarkSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if let item = vm.annotations.first(where: { $0.id == vm.selectedAnnotationID }) {
            switch item.kind {
            case .blur:
                InspectorSection(title: "On the picture") {
                    Text("Drag the box or its handles on the picture. Everything inside it is blurred, including the camera if it sits there.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .text:
                InspectorSection(title: "Words") {
                    TextField("Text", text: Binding(get: { item.text },
                                                    set: { new in vm.editAnnotation(id: item.id) { $0.text = new } }))
                        .textFieldStyle(.greenroom)
                    colours(item)
                }
            case .arrow:
                InspectorSection(title: "Colour") {
                    colours(item)
                    Text("Drag either end on the picture to point it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            InspectorSection(title: "Times") {
                InspectorTimes(start: item.start, end: item.end, duration: vm.timelineDuration, minLength: 0.5) { s, e in
                    vm.pushUndo()
                    vm.setAnnotationRange(id: item.id, start: s, end: e)
                }
            }
            InspectorSection(title: "Remove") {
                DestructiveRow(title: "Delete \(item.kind == .blur ? "blur" : item.kind == .text ? "text" : "arrow")",
                               icon: "trash") { vm.removeAnnotation(id: item.id) }
            }
        }
    }

    private func colours(_ item: EditorViewModel.EditorAnnotation) -> some View {
        HStack(spacing: 8) {
            ForEach(AnnotationColor.allCases) { option in
                Button {
                    vm.editAnnotation(id: item.id) { $0.color = option }
                } label: {
                    Circle().fill(option.color)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(item.color == option ? Color.primary : Color.primary.opacity(0.2),
                                                 lineWidth: item.color == option ? 2 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.rawValue.capitalized)
                .accessibilityAddTraits(item.color == option ? .isSelected : [])
            }
        }
    }
}

// MARK: - The music

private struct MusicSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if vm.overlayAudioURL != nil {
            InspectorSection(title: "Use this part of the audio") {
                HStack {
                    Text("From \(TimeFormatting.clock(vm.overlayAudioClipStart))")
                        .font(.caption.monospaced())
                        .frame(width: 84, alignment: .leading)
                    Slider(value: $vm.overlayAudioClipStart, in: 0...max(0.5, vm.overlayAudioClipEnd - 0.5))
                        .accessibilityLabel("Use the audio from")
                }
                HStack {
                    Text("To \(TimeFormatting.clock(vm.overlayAudioClipEnd))")
                        .font(.caption.monospaced())
                        .frame(width: 84, alignment: .leading)
                    Slider(value: $vm.overlayAudioClipEnd,
                           in: min(vm.overlayAudioClipStart + 0.5, vm.overlayAudioDuration)...max(vm.overlayAudioDuration, 0.5))
                        .accessibilityLabel("Use the audio to")
                }
                Text("\(TimeFormatting.clock(vm.overlayClipLength)) of \(TimeFormatting.clock(vm.overlayAudioDuration))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            InspectorSection(title: "Sound") {
                Toggle("Fade in and out", isOn: $vm.overlayAudioFades)
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Ease the audio in at its start and out at its end")
                Toggle("Repeat until the video ends", isOn: $vm.overlayAudioLoops)
                    .toggleStyle(.switch).controlSize(.small)
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $vm.overlayAudioVolume, in: 0...1)
                        .accessibilityLabel("Music volume")
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
            }
            InspectorSection(title: "Where") {
                Text("Starts in the video at \(TimeFormatting.clock(vm.timeline.finalTime(fromEdited: vm.overlayAudioStart))). Drag the green clip on the Music lane to move it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InspectorSection(title: "Remove") {
                DestructiveRow(title: "Take the music out", icon: "trash") {
                    vm.overlayAudioURL = nil
                    vm.selectedMusic = false
                }
            }
        }
    }
}

// MARK: - A voice

private struct VoiceSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if let file = vm.selectedVoiceFile, let entry = vm.voices.entries.first(where: { $0.file == file }) {
            let settings = vm.voices.settings
            let lane = settings.lane(file)
            let usable = vm.voices.availability.isUsable && settings.useSeparate
            InspectorSection(title: "Mix") {
                HStack(spacing: 8) {
                    toggle("Mute", on: lane.mute, tint: Color(nsColor: .systemRed)) {
                        vm.voices.settings = settings.applying(change(lane) { $0.mute.toggle() }, for: file)
                    }
                    toggle("Solo", on: lane.solo, tint: Brand.buttonFill) {
                        vm.voices.settings = settings.applying(change(lane) { $0.solo.toggle() }, for: file)
                    }
                }
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { lane.volume },
                                          set: { v in vm.voices.settings = settings.applying(change(lane) { $0.volume = v }, for: file) }),
                           in: 0...VoiceLaneSetting.maxVolume)
                        .accessibilityLabel("\(entry.name) volume")
                    Text("\(Int((lane.volume * 100).rounded()))%")
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                Button("Reset to 100%") {
                    vm.voices.settings = settings.applying(change(lane) { $0.volume = 1 }, for: file)
                }
                .controlSize(.small)
                .disabled(abs(lane.volume - 1) < 0.005)
            }
            .disabled(!usable)
            InspectorSection(title: "Shortcut") {
                InspectorRow(icon: "person.wave.2", title: "Only this person", detail: "Mute everyone else", enabled: usable) {
                    var next = settings
                    for other in vm.voices.entries where other.file != file {
                        next.setSolo(false, for: other.file)
                        next.setMute(true, for: other.file)
                    }
                    next.setMute(false, for: file)
                    vm.voices.settings = next
                }
            }
            if !usable {
                Text("Turn on separate voices under This video, Sound, to change one person.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func change(_ lane: VoiceLaneSetting, _ edit: (inout VoiceLaneSetting) -> Void) -> VoiceLaneSetting {
        var next = lane
        edit(&next)
        return next
    }

    private func toggle(_ title: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? tint : Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }
}


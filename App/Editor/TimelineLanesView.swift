//
//  TimelineLanesView.swift
//  Greenroom
//
//  The lane timeline from plain values (docs/specs/editor-redesign.md R15 to R30): a lane
//  header column, then Clips, Video, On screen, Voices and Music lanes on ONE clock
//  (`TimelineAxis`), with removed stretches, trims, the pick and the playhead drawn through
//  every lane. It holds no editor state: `EditorTimelineView` fills `LaneTimelineData` from the
//  editor and passes `LaneActions`; `scripts/render/editor-p1.sh` draws it with sample data and
//  no actions. The geometry and decisions are in TimelineLaneRules.swift.
//
import SwiftUI

// MARK: - Values

struct LaneTiles {
    var images: [Int: CGImage] = [:]
    var count = 0
}

struct LaneTimelineData {
    struct Cut: Identifiable { var id: UUID; var start: Double; var end: Double; var selected = false }
    struct Speed: Identifiable { var id: UUID; var start: Double; var end: Double; var factor: Double; var selected = false }
    struct Note: Identifiable {
        var id: UUID; var start: Double; var end: Double
        var icon: String; var label: String; var selected = false
    }
    struct Join: Identifiable {
        var id: UUID; var index: Int; var offset: Double; var duration: Double
        var trimStart: Double; var trimEnd: Double
        var current = false
        var tiles = LaneTiles()
    }
    var questions = QuestionLane.Placed()
    /// The open take's sections (sections.md): the Sections lane, above Clips.
    var sections: [SectionLane.Block] = []
    struct Mark: Identifiable { var id: UUID; var start: Double; var end: Double; var label: String; var selected = false }
    /// P6: a join's chip on the Clips row ("Take 2 \u{00B7} 10:34 AM") at its join point, and the rule through every lane.
    struct Chip: Identifiable {
        var index: Int; var label: String; var offset: Double
        var selected = false; var canMoveEarlier = false; var canMoveLater = false
        var id: Int { index }
    }
    struct Music { var start: Double; var end: Double; var name: String; var loops: Bool }
    struct Voices {
        var people: [LaneVoice]
        var peaks: [String: [Float]]
        var settings: VoiceMixSettings
        var open: Bool
    }

    /// The whole timeline: the video and every joined clip.
    var duration = 0.0
    /// The video itself (what the filmstrip and the voices cover).
    var mainDuration = 0.0
    var trimStart = 0.0
    var trimEnd = 0.0
    var playhead = 0.0
    var selection: ClosedRange<Double>?
    var zoom = 1.0
    var cuts: [Cut] = []
    var speeds: [Speed] = []
    var notes: [Note] = []
    var joins: [Join] = []
    var marks: [Mark] = []
    /// P6: one chip per join, and what each piece fills on the Screen, Camera and Voices lanes.
    var chips: [Chip] = []
    var stretches: [JoinStretches.Stretch] = []
    var joinedStretches: [JoinStretches.Stretch] { stretches.filter { $0.piece > 0 } }
    /// Split marks (B), timeline seconds.
    var splits: [Double] = []
    var music: Music?
    var voices: Voices?
    var mainTiles = LaneTiles()
    /// P4: the Screen and Camera lanes. Shown while the layers are usable and in use; the blocks are layer edits in
    /// the editor's clock, the ticks are where the recording itself changed the look.
    var layersShown = false
    var layerBlocks: [LayerBlock] = []
    var recordedChanges: [Double] = []
    /// P5: the camera changes, as diamonds on the Camera lane.
    var cameraMarks: [CameraMark] = []
    /// R148: a meeting take, whose camera lane holds people's boxes.
    var meeting = false
    var selectedLayerEdit: UUID?

    func layerBlocks(in lane: LayerLane) -> [LayerBlock] { layerBlocks.filter { $0.lane == lane } }
    func layerRows(in lane: LayerLane) -> (rows: [UUID: Int], count: Int) {
        LayerBlocks.rows(layerBlocks(in: lane), moves: lane == .camera ? cameraMarks.count : 0)
    }

    var noteRows: (rows: [UUID: Int], count: Int) {
        LaneRows.pack(notes.map { (id: $0.id, start: $0.start, end: $0.end) })
    }

    func plan() -> LanePlan {
        LanePlan.make(hasSections: !sections.isEmpty, hasClips: !marks.isEmpty || !chips.isEmpty, hasQuestions: !questions.isEmpty, noteRows: noteRows.count,
                      voiceCount: voices?.people.count ?? 0, voicesOpen: voices?.open ?? false,
                      layerRows: layersShown ? (layerRows(in: .screen).count, layerRows(in: .camera).count) : nil)
    }
}

/// What the lanes can ask the editor to do. Every change to the edit goes through the editor's
/// own methods, so it lands in the undo history, one step per drag (`pushUndo` once at the start).
struct LaneActions {
    var seek: (Double) -> Void = { _ in }
    var pause: () -> Void = {}
    var pushUndo: () -> Void = {}
    var setTrim: (_ lead: Bool, _ time: Double) -> Void = { _, _ in }
    var setJoinTrim: (_ index: Int, _ lead: Bool, _ time: Double) -> Void = { _, _, _ in }
    var setCut: (_ id: UUID, _ lead: Bool, _ time: Double) -> Void = { _, _, _ in }
    var setSelection: (ClosedRange<Double>?) -> Void = { _ in }
    /// A click on empty lane space: the glue picks a removed stretch under it, else clears and seeks.
    var click: (Double) -> Void = { _ in }
    var selectCut: (UUID) -> Void = { _ in }
    var selectSpeed: (UUID) -> Void = { _ in }
    var setSpeed: (UUID, Double, Double) -> Void = { _, _, _ in }
    var selectNote: (UUID) -> Void = { _ in }
    var setNote: (UUID, Double, Double) -> Void = { _, _, _ in }
    var selectLayerEdit: (UUID) -> Void = { _ in }
    var setLayerEdit: (UUID, Double, Double) -> Void = { _, _, _ in }
    var musicMove: (_ deltaSeconds: Double) -> Void = { _ in }
    var musicTrim: (_ lead: Bool, _ deltaSeconds: Double) -> Void = { _, _ in }
    var musicBegin: () -> Void = {}
    var musicEnd: () -> Void = {}
    var addMusic: () -> Void = {}
    var setVoices: (VoiceMixSettings) -> Void = { _ in }
    var setVoicesOpen: (Bool) -> Void = { _ in }
    var announce: (String) -> Void = { _ in }
    /// A click on the music clip, or on a voice's name: the inspector shows its settings (R34).
    var selectMusic: () -> Void = {}
    var selectVoice: (String) -> Void = { _ in }
    /// P6: a marked clip, and a join's chip (select, move a place, take out of the edit).
    var selectMark: (UUID) -> Void = { _ in }
    var selectQuestion: (_ start: Double, _ end: Double) -> Void = { _, _ in }
    /// Sections: click a block (the inspector shows its page), drag an edge (one change on release), double-click to rename.
    var selectSection: (String) -> Void = { _ in }
    var moveSectionEdge: (_ id: String, _ isLead: Bool, _ seconds: Double) -> Void = { _, _, _ in }
    var selectJoin: (Int) -> Void = { _ in }
    var moveJoin: (_ index: Int, _ earlier: Bool) -> Void = { _, _ in }
    var takeOutJoin: (Int) -> Void = { _ in }
}

/// Diagonal lines: a stretch of a lane that is empty on purpose (a joined take with no layers or voices there).
struct LaneHatch: View {
    var color: Color = Color.primary.opacity(0.16)
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var offset: CGFloat = -size.height
            while offset < size.width {
                path.move(to: CGPoint(x: offset, y: size.height))
                path.addLine(to: CGPoint(x: offset + size.height, y: 0))
                offset += 7
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
        .background(Color.primary.opacity(0.04))
        .clipped()
    }
}

private struct ScrollXKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - The timeline

struct LaneTimeline: View {
    let data: LaneTimelineData
    var actions = LaneActions()

    @State private var drag: LaneHitTarget?
    @State private var dragMoved = false
    @State private var scrollX: CGFloat = 0
    @State private var lastScrollCenter: Double = -1
    @State private var barBase: (start: Double, end: Double)?
    /// A section edge being dragged: shown at once, committed on release.
    @State private var sectionPreview: (id: String, isLead: Bool, time: Double)?

    /// Nothing floats above the ruler any more (the pill is the inspector's job, R35).
    private let pillRow: CGFloat = 0
    private let handleWidth: CGFloat = 10
    private let handleInset: CGFloat = 5
    private let scrollSpace = "lanesScroll"

    var body: some View {
        let plan = data.plan()
        GeometryReader { outer in
            let header = LaneLayout.headerWidth(forWidth: outer.size.width)
            let viewport = max(60, outer.size.width - header)
            let width = TimelineAxis.zoomedWidth(viewport: viewport, zoom: data.zoom)
            let axis = TimelineAxis(duration: data.duration, width: width, origin: header)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: data.zoom > 1) {
                    content(axis: axis, plan: plan, header: header)
                        .frame(width: header + width, height: pillRow + plan.totalWithRuler + 4, alignment: .topLeading)
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: ScrollXKey.self,
                                                   value: max(0, -geo.frame(in: .named(scrollSpace)).minX))
                        })
                }
                .coordinateSpace(name: scrollSpace)
                .onPreferenceChange(ScrollXKey.self) { scrollX = $0 }
                .scrollDisabled(data.zoom <= 1)
                .onChange(of: data.zoom) { _, _ in
                    DispatchQueue.main.async {
                        lastScrollCenter = data.playhead
                        proxy.scrollTo("playhead", anchor: .center)
                    }
                }
                .onChange(of: data.playhead) { _, now in
                    // Follow the playhead while it moves in a zoomed timeline.
                    guard data.zoom > 1 else { return }
                    let window = data.duration / data.zoom
                    if lastScrollCenter < 0 || abs(now - lastScrollCenter) > window * 0.4 {
                        lastScrollCenter = now
                        proxy.scrollTo("playhead", anchor: .center)
                    }
                }
            }
        }
        .frame(height: pillRow + plan.totalWithRuler + 4 + (data.zoom > 1 ? 12 : 0))
        .padding(.horizontal, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
    }

    private func laneTop(_ plan: LanePlan, _ kind: LaneKind) -> CGFloat {
        pillRow + LanePlan.ruler + (plan.row(kind)?.top ?? 0)
    }

    // MARK: layers

    private func content(axis: TimelineAxis, plan: LanePlan, header: CGFloat) -> some View {
        let totalHeight = pillRow + plan.totalWithRuler
        return ZStack(alignment: .topLeading) {
            laneBackgrounds(axis: axis, plan: plan)
            ruler(axis: axis)
            sectionsLane(axis: axis, plan: plan)
            clipsLane(axis: axis, plan: plan)
            questionsLane(axis: axis, plan: plan)
            videoLane(axis: axis, plan: plan)
            notesLane(axis: axis, plan: plan)
            layerLane(.screen, axis: axis, plan: plan)
            layerLane(.camera, axis: axis, plan: plan)
            voicesLanes(axis: axis, plan: plan, header: header)
            musicLane(axis: axis, plan: plan)

            // Through every lane: the same bands on the same clock.
            trimShades(axis: axis, totalHeight: totalHeight)
            removedBands(axis: axis, plan: plan, totalHeight: totalHeight)
            selectionBand(axis: axis, totalHeight: totalHeight)
            joinRules(axis: axis, totalHeight: totalHeight)
            trimHandles(axis: axis, plan: plan)
            playhead(axis: axis, totalHeight: totalHeight)
            Color.clear
                .frame(width: 2, height: 2)
                .offset(x: axis.x(for: data.playhead), y: totalHeight / 2)
                .id("playhead")
                .allowsHitTesting(false)
            pickChip(axis: axis)

            headerColumn(plan: plan, header: header)
        }
        .contentShape(Rectangle())
        .gesture(gesture(axis: axis, plan: plan, header: header))
    }

    private func laneBackgrounds(axis: TimelineAxis, plan: LanePlan) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(plan.rows.enumerated()), id: \.offset) { _, row in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.quinary)
                    .frame(width: axis.width, height: row.height)
                    .offset(x: axis.origin, y: laneTop(plan, row.kind))
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: ruler

    private func ruler(axis: TimelineAxis) -> some View {
        let step = TimelineRuler.step(duration: data.duration, width: axis.width)
        let labelWidth: CGFloat = 40
        return ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: 0.0, through: data.duration, by: step)), id: \.self) { t in
                let xPos = axis.x(for: t)
                // Centred on its tick but kept inside the ruler, so the first one reads "0:00", whole.
                let labelX = min(max(xPos, axis.origin + labelWidth / 2), axis.origin + max(labelWidth / 2, axis.width - labelWidth / 2))
                Text(SessionDetailRules.clock(t))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: labelWidth)
                    .position(x: labelX, y: pillRow + 6)
                Rectangle()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 1, height: 5)
                    .position(x: xPos, y: pillRow + LanePlan.ruler - 3)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Clips

    @ViewBuilder
    private func clipsLane(axis: TimelineAxis, plan: LanePlan) -> some View {
        if plan.row(.clips) != nil {
            let top = laneTop(plan, .clips)
            ForEach(data.marks) { mark in
                let x0 = axis.x(for: mark.start)
                let x1 = max(x0 + 8, axis.x(for: mark.end))
                HStack(spacing: 4) {
                    Image(systemName: "bookmark.fill").font(.system(size: 8))
                    if LaneLayout.showsLabel(barWidth: x1 - x0) {
                        Text(mark.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                }
                .foregroundStyle(Brand.text)
                .padding(.horizontal, 5)
                .frame(width: x1 - x0, height: LanePlan.clipsHeight, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Brand.green.opacity(mark.selected ? 0.32 : 0.16)))
                .overlay(alignment: .leading) { Rectangle().fill(Brand.green).frame(width: 2) }
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(mark.selected ? Brand.green : Color.clear, lineWidth: 1.5))
                .contentShape(Rectangle())
                .onTapGesture {
                    actions.selectMark(mark.id)
                    actions.announce(LaneWords.picked(mark.start...mark.end))
                }
                .offset(x: x0, y: top)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(mark.label)
                .accessibilityValue(LaneWords.range(mark.start, mark.end))
                .accessibilityHint("Picks this stretch and shows the clip's page")
            }
            ForEach(data.chips) { chip in joinChip(chip, axis: axis, top: top) }
        }
    }

    // MARK: Sections (docs/specs/sections.md)

    /// A block per section of the take: its name, a green edge where it starts, a handle at each edge. The selected one has a solid outline.
    @ViewBuilder
    private func sectionsLane(axis: TimelineAxis, plan: LanePlan) -> some View {
        if plan.row(.sections) != nil {
            let top = laneTop(plan, .sections)
            ForEach(data.sections) { block in
                let shown = previewed(block)
                let x0 = axis.x(for: shown.start)
                let x1 = max(x0 + 8, axis.x(for: shown.end))
                HStack(spacing: 4) {
                    Image(systemName: "rectangle.split.1x2.fill").font(.system(size: 8))
                    if LaneLayout.showsLabel(barWidth: x1 - x0) {
                        Text(block.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                        if let who = block.assignee, x1 - x0 > 160 {
                            PersonAvatar(email: who, size: 12)
                            Text(who).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .foregroundStyle(Brand.text)
                .padding(.horizontal, 5)
                .frame(width: x1 - x0, height: LanePlan.sectionsHeight, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Brand.green.opacity(block.selected ? 0.28 : 0.16)))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Brand.green.opacity(block.selected ? 1 : 0.35), lineWidth: block.selected ? 1.5 : 1))
                .overlay(alignment: .leading) { Rectangle().fill(Brand.green).frame(width: 2) }
                .contentShape(Rectangle())
                .onTapGesture {
                    actions.selectSection(block.id)
                    actions.announce(LaneWords.picked(block.start...block.end))
                }
                .offset(x: x0, y: top)
                .help("\(block.name) \u{00B7} \(SectionLane.hint)")
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(SectionLane.label(block))
                .accessibilityValue(SectionLane.value(block))
                .accessibilityHint("Selects this section. Drag an edge to move it.")
            }
        }
    }

    /// The block as dragged right now: its own edge, or (a shared edge) the neighbour's.
    private func previewed(_ block: SectionLane.Block) -> SectionLane.Block {
        guard let p = sectionPreview else { return block }
        var b = block
        if p.id == block.id, p.isLead { b.start = min(p.time, b.end) }
        // The block before the dragged one ends where the dragged one now starts, when they shared the edge.
        if let dragged = data.sections.first(where: { $0.id == p.id }), p.isLead, abs(dragged.start - block.end) < 0.001 { b.end = max(b.start, p.time) }
        if p.id == block.id, !p.isLead { b.end = max(b.start, p.time) }
        if !p.isLead, let dragged = data.sections.first(where: { $0.id == p.id }), abs(dragged.end - block.start) < 0.001, dragged.id != block.id { b.start = min(p.time, b.end) }
        return b
    }

    // MARK: Questions (stage-questions Q3.1)

    /// A bar per time a question was on screen, a tick where it was answered. Tokens only: the green is `Brand.green`.
    @ViewBuilder
    private func questionsLane(axis: TimelineAxis, plan: LanePlan) -> some View {
        if plan.row(.questions) != nil {
            let top = laneTop(plan, .questions)
            ForEach(data.questions.bars) { bar in
                let x0 = axis.x(for: bar.start)
                let x1 = max(x0 + 8, axis.x(for: bar.end))
                HStack(spacing: 4) {
                    Image(systemName: "questionmark.bubble.fill").font(.system(size: 8))
                    if LaneLayout.showsLabel(barWidth: x1 - x0) {
                        Text(bar.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                }
                .foregroundStyle(Brand.text)
                .padding(.horizontal, 5)
                .frame(width: x1 - x0, height: LanePlan.questionsHeight, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Brand.green.opacity(0.16)))
                .overlay(alignment: .leading) { Rectangle().fill(Brand.green).frame(width: 2) }
                .overlay(alignment: .trailing) {
                    if bar.answeredAtEnd { Rectangle().fill(Brand.text).frame(width: 2) }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    actions.selectQuestion(bar.start, bar.end)
                    actions.announce(LaneWords.picked(bar.start...bar.end))
                }
                .offset(x: x0, y: top)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(QuestionLane.label(bar))
                .accessibilityValue(QuestionLane.value(bar))
                .accessibilityHint("Picks this stretch")
            }
            ForEach(data.questions.ticks) { tick in
                Rectangle().fill(Brand.text)
                    .frame(width: 2, height: LanePlan.questionsHeight)
                    .padding(.horizontal, 5)
                    .contentShape(Rectangle())
                    .onTapGesture { actions.seek(tick.at) }
                    .offset(x: axis.x(for: tick.at) - 6, y: top)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(QuestionLane.label(tick))
                    .accessibilityValue(QuestionLane.value(tick))
                    .accessibilityHint("Goes to this moment")
            }
        }
    }

    /// A join's chip: its name and time, just after the join point. A click selects the joined take (its page lists
    /// the order); the menu moves it a place or takes it out of the edit (R81, R82).
    private func joinChip(_ chip: LaneTimelineData.Chip, axis: TimelineAxis, top: CGFloat) -> some View {
        // Ends at its join (as in m10), over the piece before it, and never wider than that piece: a long name is cut.
        let x = axis.x(for: chip.offset)
        let previous = data.chips.last { $0.offset < chip.offset }.map { axis.x(for: $0.offset) } ?? axis.origin
        let room = max(28, x - previous - 8)
        return Text(chip.label)
            .font(.system(size: 10, weight: .bold))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 7)
            .frame(height: LanePlan.clipsHeight - 2)
            .background(Capsule().fill(chip.selected ? Brand.buttonFill : Color.primary.opacity(0.85)))
            .contentShape(Capsule())
            .onTapGesture { actions.selectJoin(chip.index) }
            .contextMenu {
                Button("Move earlier") { actions.moveJoin(chip.index, true) }.disabled(!chip.canMoveEarlier)
                Button("Move later") { actions.moveJoin(chip.index, false) }.disabled(!chip.canMoveLater)
                Divider()
                Button("Take out of this edit") { actions.takeOutJoin(chip.index) }
            }
            .frame(width: room, alignment: .trailing)
            .offset(x: x - room - 4, y: top + 1)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(chip.selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(chip.label)
            .accessibilityValue("Joined at \(LaneWords.clock(chip.offset))")
            .accessibilityAction(named: "Move earlier") { if chip.canMoveEarlier { actions.moveJoin(chip.index, true) } }
            .accessibilityAction(named: "Move later") { if chip.canMoveLater { actions.moveJoin(chip.index, false) } }
            .accessibilityAction(named: "Take out of this edit") { actions.takeOutJoin(chip.index) }
            .help("Joined here. Click to see this take; right-click to move it or take it out.")
    }

    /// The 3 pt rule at each join, through every lane.
    private func joinRules(axis: TimelineAxis, totalHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(data.chips) { chip in
                Rectangle()
                    .fill(Color.primary.opacity(0.6))
                    .frame(width: 3, height: totalHeight - LanePlan.ruler)
                    .offset(x: axis.x(for: chip.offset) - 1.5, y: pillRow + LanePlan.ruler)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Video

    private func videoLane(axis: TimelineAxis, plan: LanePlan) -> some View {
        let top = laneTop(plan, .video)
        let height = LanePlan.videoHeight
        let mainWidth = max(2, axis.x(for: data.mainDuration) - axis.origin)
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .leading) {
                shape.fill(Color.primary.opacity(0.14))
                if data.mainTiles.count > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<data.mainTiles.count, id: \.self) { index in
                            if let image = data.mainTiles.images[index] {
                                Image(decorative: image, scale: 1)
                                    .resizable().aspectRatio(contentMode: .fill)
                                    .frame(width: mainWidth / CGFloat(data.mainTiles.count), height: height)
                                    .clipped()
                            } else {
                                Color.clear.frame(width: mainWidth / CGFloat(data.mainTiles.count), height: height)
                            }
                        }
                    }
                }
            }
            .frame(width: mainWidth, height: height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
            .offset(x: axis.origin, y: top)

            ForEach(data.joins) { join in joinSegment(join, axis: axis, top: top) }

            ForEach(Array(data.splits.enumerated()), id: \.offset) { _, time in
                splitMark(at: axis.x(for: time), top: top, height: height)
            }

            ForEach(data.speeds) { speed in
                speedBadge(speed, axis: axis, top: top)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LaneWords.videoLane(removed: data.cuts.count, speeds: data.speeds.count,
                                                joins: data.joins.count, splits: data.splits.count))
    }

    /// A split (B): a white rule with a dark edge so it reads over any picture, and a notch at each end. Not a hit
    /// target: X picks the piece, a click moves the playhead as anywhere else.
    private func splitMark(at x: CGFloat, top: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.55)).frame(width: 4, height: height)
            Rectangle().fill(Color.white).frame(width: 2, height: height)
        }
        .frame(width: 4, height: height)
        .offset(x: x - 2, y: top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func joinSegment(_ join: LaneTimelineData.Join, axis: TimelineAxis, top: CGFloat) -> some View {
        let height = LanePlan.videoHeight
        let x0 = axis.x(for: join.offset) + 1.5
        let x1 = axis.x(for: join.offset + join.duration) - 1.5
        let w = max(3, x1 - x0)
        let leadX = axis.x(for: join.offset + join.trimStart)
        let trailX = axis.x(for: join.offset + join.trimEnd)
        return ZStack(alignment: .topLeading) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(join.current ? 0.34 : 0.22))
                if join.tiles.count > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<join.tiles.count, id: \.self) { index in
                            if let image = join.tiles.images[index] {
                                Image(decorative: image, scale: 1)
                                    .resizable().aspectRatio(contentMode: .fill)
                                    .frame(width: w / CGFloat(join.tiles.count), height: height).clipped()
                            } else {
                                Color.clear.frame(width: w / CGFloat(join.tiles.count), height: height)
                            }
                        }
                    }
                    .frame(width: w, height: height, alignment: .leading)
                }
                // The join's chip on the Clips row names it (P6); the strip shows only its kept length.
                if w > 70, join.tiles.count == 0 {
                    Text(LaneWords.clock(join.trimEnd - join.trimStart)).font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.primary)
                }
            }
            .frame(width: w, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .offset(x: x0, y: 0)
            if leadX > x0 + 1 {
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: leadX - x0, height: height).offset(x: x0)
            }
            if trailX < x1 - 1 {
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: x1 - trailX, height: height).offset(x: trailX)
            }
            joinHandle(at: leadX, isLead: true)
            joinHandle(at: trailX, isLead: false)
        }
        .frame(height: height, alignment: .topLeading)
        .offset(y: top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Joined clip \(join.index + 1)")
        .accessibilityValue(LaneWords.clock(join.trimEnd - join.trimStart))
    }

    private func joinHandle(at x: CGFloat, isLead: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.primary.opacity(0.85))
            .frame(width: 7, height: LanePlan.videoHeight + 4)
            .overlay(chevron(isLead, size: 6))
            .shadow(radius: 1)
            .offset(x: x + (isLead ? handleInset : -handleInset) - 3.5, y: -2)
            .allowsHitTesting(false)
    }

    private func chevron(_ lead: Bool, size: CGFloat) -> some View {
        Image(systemName: lead ? "chevron.right" : "chevron.left")
            .font(.system(size: size, weight: .black))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
    }

    /// The speed badge sits on the Video lane over the stretch it changes (R20). The ends resize
    /// the stretch, the body moves it, a click picks it.
    private func speedBadge(_ speed: LaneTimelineData.Speed, axis: TimelineAxis, top: CGFloat) -> some View {
        let x0 = axis.x(for: speed.start)
        let x1 = max(x0 + 12, axis.x(for: speed.end))
        let h = LanePlan.speedBadgeHeight()
        let label = String(format: "%g×", speed.factor)
        let value = "\(label), \(LaneWords.range(speed.start, speed.end))"
        return ZStack(alignment: .topLeading) {
            // The stretch it covers, outlined, so the badge reads as belonging to it.
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.white.opacity(speed.selected ? 1 : 0.7), lineWidth: speed.selected ? 2 : 1)
                .frame(width: x1 - x0, height: LanePlan.videoHeight)
                .allowsHitTesting(false)
            bar(start: speed.start, end: speed.end, axis: axis, height: h,
                fill: Color.black.opacity(0.62), foreground: .white,
                icon: speed.factor < 1 ? "tortoise.fill" : "hare.fill", label: label,
                selected: speed.selected,
                onSelect: { actions.selectSpeed(speed.id) },
                onChange: { actions.setSpeed(speed.id, $0, $1) })
                .offset(x: 0, y: 3)
        }
        .frame(width: x1 - x0, height: LanePlan.videoHeight, alignment: .topLeading)
        .offset(x: x0, y: top)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Speed change")
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in nudge(direction, start: speed.start, end: speed.end) { actions.setSpeed(speed.id, $0, $1) } }
    }

    // MARK: On screen (blur, text, arrows)

    @ViewBuilder
    private func notesLane(axis: TimelineAxis, plan: LanePlan) -> some View {
        if plan.row(.notes) != nil {
            let top = laneTop(plan, .notes)
            let packed = data.noteRows
            ForEach(data.notes) { note in
                let row = CGFloat(packed.rows[note.id] ?? 0)
                bar(start: note.start, end: note.end, axis: axis, height: LanePlan.noteRowHeight,
                    fill: Brand.green.opacity(0.55), foreground: .primary, icon: note.icon, label: note.label,
                    selected: note.selected,
                    onSelect: { actions.selectNote(note.id) },
                    onChange: { actions.setNote(note.id, $0, $1) })
                    .offset(x: axis.x(for: note.start),
                            y: top + row * (LanePlan.noteRowHeight + LanePlan.gap))
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(note.label)
                    .accessibilityValue(LaneWords.range(note.start, note.end))
                    .accessibilityAdjustableAction { direction in nudge(direction, start: note.start, end: note.end) { actions.setNote(note.id, $0, $1) } }
            }
        }
    }

    // MARK: Screen and Camera (P4)

    @ViewBuilder
    private func layerLane(_ lane: LayerLane, axis: TimelineAxis, plan: LanePlan) -> some View {
        let kind: LaneKind = lane == .screen ? .screen : .camera
        if plan.row(kind) != nil {
            let top = laneTop(plan, kind)
            let mine = data.layerBlocks(in: lane)
            let packed = data.layerRows(in: lane)
            // Each joined take's stretch (R83): hatched; "No layers" or "As recorded" on the Screen lane.
            ForEach(data.joinedStretches, id: \.piece) { stretch in
                let x0 = axis.x(for: stretch.start)
                let width = max(2, axis.x(for: stretch.end) - x0)
                let height = plan.row(kind)?.height ?? 0
                LaneHatch()
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(alignment: .leading) {
                        if lane == .screen, let label = JoinStretches.pictureLabel(stretch.picture),
                           LaneLayout.showsLabel(barWidth: width) {
                            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                .lineLimit(1).padding(.leading, 8)
                        }
                    }
                    .offset(x: x0, y: top)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(JoinStretches.pictureLabel(stretch.picture) ?? "")
            }
            if lane == .camera {
                // Where the recording itself changed the look: faint ticks, so a person sees why the camera jumps.
                ForEach(Array(data.recordedChanges.enumerated()), id: \.offset) { _, time in
                    Rectangle().fill(Color.primary.opacity(0.18))
                        .frame(width: 1, height: plan.row(kind)?.height ?? 0)
                        .offset(x: axis.x(for: time), y: top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            if lane == .camera {
                // With blocks on the lane the diamonds keep to the first row (`LayerBlocks.rows(_:moves:)`).
                let height = mine.isEmpty ? plan.row(kind)?.height ?? 0 : LanePlan.layerRowHeight
                ForEach(data.cameraMarks) { mark in cameraDiamond(mark, axis: axis, top: top, height: height) }
            }
            ForEach(mine) { block in
                let row = CGFloat(packed.rows[block.id] ?? 0)
                let rowTop = packed.count <= 1 ? (LanePlan.layerLaneMinHeight - LanePlan.layerRowHeight) / 2
                                               : row * (LanePlan.layerRowHeight + LanePlan.gap)
                bar(start: block.start, end: block.end, axis: axis, height: LanePlan.layerRowHeight,
                    fill: lane == .screen ? Brand.green.opacity(0.55) : Color.primary.opacity(0.22),
                    foreground: .primary, icon: block.kind.symbol,
                    label: block.label, selected: data.selectedLayerEdit == block.id,
                    onSelect: { actions.selectLayerEdit(block.id) },
                    onChange: { actions.setLayerEdit(block.id, $0, $1) })
                    .opacity(block.enabled && !block.cutAway ? 1 : 0.45)
                    .offset(x: axis.x(for: block.start), y: top + rowTop)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(block.label)
                    .accessibilityValue(LayerBlocks.value(block))
                    .accessibilityAdjustableAction { direction in
                        nudge(direction, start: block.start, end: block.end) { actions.setLayerEdit(block.id, $0, $1) }
                    }
            }
        }
    }

    /// A camera change: a diamond at its time (R72), with a short tail for a Glide. 24 pt to hit, 11 pt drawn.
    private func cameraDiamond(_ mark: CameraMark, axis: TimelineAxis, top: CGFloat, height: CGFloat) -> some View {
        let x = axis.x(for: mark.time)
        let tail = mark.glide ? max(0, axis.x(for: mark.time + mark.duration) - x) : 0
        return ZStack(alignment: .leading) {
            if tail > 2 {
                Capsule().fill(Color.primary.opacity(mark.selected ? 0.5 : 0.3)).frame(width: tail, height: 2)
                    .offset(x: 0)
            }
            Rectangle()
                .fill(mark.selected ? Brand.green : Color.primary.opacity(0.65))
                .overlay(Rectangle().strokeBorder(mark.selected ? Color.white : Color.clear, lineWidth: 1.5))
                .frame(width: 11, height: 11)
                .rotationEffect(.degrees(45))
                .frame(width: 24, height: LanePlan.layerRowHeight)
                .contentShape(Rectangle())
                .offset(x: -12)
        }
        .frame(height: LanePlan.layerRowHeight)
        .offset(x: x, y: top + (height - LanePlan.layerRowHeight) / 2)
        .onTapGesture { actions.selectLayerEdit(mark.id) }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(mark.selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(mark.label)
        .accessibilityValue(mark.value)
        .help("\(mark.label). Click to edit it.")
    }

    /// One draggable bar: the body moves it, the ends resize it. Drawn at its own size; the caller offsets it.
    private func bar(start: Double, end: Double, axis: TimelineAxis, height: CGFloat,
                     fill: Color, foreground: Color, icon: String, label: String, selected: Bool,
                     onSelect: @escaping () -> Void,
                     onChange: @escaping (Double, Double) -> Void) -> some View {
        let x0 = axis.x(for: start)
        let x1 = max(x0 + 10, axis.x(for: end))
        let perPoint = axis.secondsPerPoint
        func begin() {
            if barBase == nil {
                barBase = (start, end)
                actions.pushUndo()
            }
        }
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(fill)
            .overlay(
                HStack(spacing: 3) {
                    Image(systemName: icon).font(.system(size: 9, weight: .bold))
                    if LaneLayout.showsLabel(barWidth: x1 - x0) {
                        Text(label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                }
                .foregroundStyle(foreground)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(selected ? Color.white : Color.primary.opacity(0.25), lineWidth: selected ? 2 : 0.5))
            .overlay(alignment: .leading) {
                edge(begin: begin) { delta in
                    guard let base = barBase else { return }
                    onChange(base.start + delta * perPoint, base.end)
                }
            }
            .overlay(alignment: .trailing) {
                edge(begin: begin) { delta in
                    guard let base = barBase else { return }
                    onChange(base.start, base.end + delta * perPoint)
                }
            }
            .frame(width: x1 - x0, height: height)
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        begin()
                        onSelect()
                        guard let base = barBase else { return }
                        var delta = Double(value.translation.width) * perPoint
                        delta = max(-base.start, min(delta, data.duration - base.end))
                        onChange(base.start + delta, base.end + delta)
                    }
                    .onEnded { _ in barBase = nil })
            .offset(x: 0)
    }

    /// The edge's hit area is 24 pt wide with an 8 pt drawn grip (R30).
    private func edge(begin: @escaping () -> Void, onChange: @escaping (CGFloat) -> Void) -> some View {
        Color.clear
            .frame(width: 24)
            .contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.5)).frame(width: 2, height: 10))
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        begin()
                        onChange(value.translation.width)
                    }
                    .onEnded { _ in barBase = nil })
    }

    /// The keyboard and VoiceOver path for a bar's drag: one second a step, one undo step each.
    private func nudge(_ direction: AccessibilityAdjustmentDirection, start: Double, end: Double,
                       apply: (Double, Double) -> Void) {
        let delta: Double = direction == .increment ? 1 : -1
        let moved = max(-start, min(delta, data.duration - end))
        guard moved != 0 else { return }
        actions.pushUndo()
        apply(start + moved, end + moved)
    }

    // MARK: Voices (R15 to R17)

    @ViewBuilder
    private func voicesLanes(axis: TimelineAxis, plan: LanePlan, header: CGFloat) -> some View {
        if let voices = data.voices, plan.row(.voices) != nil {
            let top = laneTop(plan, .voices)
            let separate = voices.settings.useSeparate
            let volumes = voices.settings.volumes(for: voices.people.map(\.file))
            let lanes = voices.people.map { voices.peaks[$0.file] ?? [] }
            let anyLoaded = voices.people.contains { voices.peaks[$0.file] != nil }
            let combined = VoiceCombine.peaks(lanes, volumes: separate ? volumes : volumes.map { _ in 1 })
            let heard = separate && volumes.contains { $0 > 0 }
            let mainWidth = max(2, axis.x(for: data.mainDuration) - axis.origin)
            // The combined lane: always there, open or closed.
            VoiceWaveform(peaks: anyLoaded ? combined : nil, heard: heard)
                .frame(width: mainWidth, height: LanePlan.voicesHeight)
                .opacity(separate ? 1 : 0.5)
                .offset(x: axis.origin, y: top)
                .accessibilityHidden(true)
            // Each joined take plays its own meeting sound here (R84).
            ForEach(data.joinedStretches, id: \.piece) { stretch in
                meetingSound(stretch, axis: axis, height: LanePlan.voicesHeight).offset(y: top)
            }
            if voices.open {
                voiceList(voices: voices, volumes: volumes, axis: axis, plan: plan, header: header,
                          top: top + LanePlan.voicesHeight + LanePlan.gap, mainWidth: mainWidth)
            }
        }
    }

    private func voiceList(voices: LaneTimelineData.Voices, volumes: [Float], axis: TimelineAxis, plan: LanePlan,
                           header: CGFloat, top: CGFloat, mainWidth: CGFloat) -> some View {
        ScrollView(.vertical, showsIndicators: plan.voiceListScrolls) {
            VStack(spacing: LanePlan.gap) {
                ForEach(Array(voices.people.enumerated()), id: \.element.id) { index, person in
                    let heard = volumes[index] > 0
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(.quinary)
                            .frame(width: axis.width, height: LanePlan.voiceHeight)
                            .offset(x: axis.origin)
                        VoiceWaveform(peaks: voices.peaks[person.file], heard: heard)
                            .frame(width: mainWidth, height: LanePlan.voiceHeight)
                            .offset(x: axis.origin)
                            .accessibilityHidden(true)
                        // This person's lane is empty over each joined take (R84).
                        ForEach(data.joinedStretches, id: \.piece) { stretch in
                            LaneHatch()
                                .frame(width: max(2, axis.x(for: stretch.end) - axis.x(for: stretch.start)),
                                       height: LanePlan.voiceHeight)
                                .offset(x: axis.x(for: stretch.start))
                                .accessibilityHidden(true)
                        }
                        voiceHeader(person: person, settings: voices.settings, heard: heard, width: header)
                            .offset(x: scrollX)
                    }
                    .frame(width: axis.origin + axis.width, height: LanePlan.voiceHeight, alignment: .topLeading)
                }
            }
        }
        .frame(width: axis.origin + axis.width, height: plan.voiceListHeight, alignment: .topLeading)
        .offset(y: top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("People")
    }

    /// A joined take's own mixed sound, on the Voices lane for its stretch only.
    private func meetingSound(_ stretch: JoinStretches.Stretch, axis: TimelineAxis, height: CGFloat) -> some View {
        let x0 = axis.x(for: stretch.start) + 2
        let width = max(4, axis.x(for: stretch.end) - x0 - 2)
        return HStack(spacing: 4) {
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 9))
            if LaneLayout.showsLabel(barWidth: width) {
                Text(JoinStretches.meetingSound).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .frame(width: width, height: height - 6, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
        .offset(x: x0, y: 3)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(JoinStretches.meetingSound)
    }

    // MARK: Music

    private func musicLane(axis: TimelineAxis, plan: LanePlan) -> some View {
        let top = laneTop(plan, .music)
        return ZStack(alignment: .topLeading) {
            if let music = data.music {
                musicBar(music, axis: axis).offset(x: 0, y: top)
            } else {
                Button(action: actions.addMusic) {
                    Text("Add music\u{2026}")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 10)
                        .frame(width: 140, height: LanePlan.musicHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: axis.origin, y: top)
                .help("Play music or a voiceover under the video")
                .accessibilityLabel("Add music")
            }
        }
    }

    private func musicBar(_ music: LaneTimelineData.Music, axis: TimelineAxis) -> some View {
        let x0 = axis.x(for: music.start)
        let x1 = max(x0 + 10, axis.x(for: music.end))
        let perPoint = axis.secondsPerPoint
        func begin() { if barBase == nil { barBase = (music.start, music.start); actions.musicBegin() } }
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Brand.green)
            .overlay(
                HStack(spacing: 3) {
                    Image(systemName: music.loops ? "repeat" : "music.note").font(.system(size: 9, weight: .bold))
                    if LaneLayout.showsLabel(barWidth: x1 - x0) {
                        Text(music.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading))
            .overlay(alignment: .leading) {
                edge(begin: begin) { actions.musicTrim(true, Double($0) * perPoint) }
            }
            .overlay(alignment: .trailing) {
                edge(begin: begin) { actions.musicTrim(false, Double($0) * perPoint) }
            }
            .frame(width: x1 - x0, height: LanePlan.musicHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        begin()
                        actions.musicMove(Double(value.translation.width) * perPoint)
                    }
                    .onEnded { _ in barBase = nil; actions.musicEnd() })
            .onTapGesture { actions.selectMusic() }
            .help("Background audio: click for its settings, drag to move it, drag the ends to use less or more of it")
            .offset(x: x0)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Music, \(music.name)")
            .accessibilityValue(LaneWords.range(music.start, music.end))
            .accessibilityAdjustableAction { direction in
                actions.musicBegin()
                actions.musicMove(direction == .increment ? 1 : -1)
                actions.musicEnd()
            }
    }

    // MARK: across every lane

    private func trimShades(axis: TimelineAxis, totalHeight: CGFloat) -> some View {
        let leadX = axis.x(for: data.trimStart)
        let trailX = axis.x(for: data.trimEnd)
        let mainX = axis.x(for: data.mainDuration)
        let top = pillRow + LanePlan.ruler
        let height = totalHeight - LanePlan.ruler
        return ZStack(alignment: .topLeading) {
            if leadX > axis.origin + 1 {
                Rectangle().fill(Color.black.opacity(0.4))
                    .frame(width: leadX - axis.origin, height: height).offset(x: axis.origin, y: top)
            }
            // Trim only shades the main video, never the joined clips.
            if trailX < mainX - 1 {
                Rectangle().fill(Color.black.opacity(0.4))
                    .frame(width: mainX - trailX, height: height).offset(x: trailX, y: top)
            }
        }
        .allowsHitTesting(false)
    }

    private func removedBands(axis: TimelineAxis, plan: LanePlan, totalHeight: CGFloat) -> some View {
        let bands = RemovedBands.make(cuts: data.cuts.map { (start: $0.start, end: $0.end) }, axis: axis)
        let top = pillRow + LanePlan.ruler
        let height = totalHeight - LanePlan.ruler
        let videoTop = laneTop(plan, .video)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(data.cuts, bands).enumerated()), id: \.offset) { _, pair in
                let (cut, band) = pair
                let selected = cut.selected
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(EditorTheme.danger.opacity(selected ? 0.34 : 0.22))
                    Canvas { context, size in
                        var path = Path()
                        var offset: CGFloat = -size.height
                        while offset < size.width {
                            path.move(to: CGPoint(x: offset, y: size.height))
                            path.addLine(to: CGPoint(x: offset + size.height, y: 0))
                            offset += 8
                        }
                        context.stroke(path, with: .color(EditorTheme.danger.opacity(0.55)), lineWidth: 1)
                    }
                    if let label = band.label {
                        Text(label)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(EditorTheme.danger))
                            .offset(x: 4, y: videoTop - top + 4)
                    }
                }
                .frame(width: band.end - band.start, height: height)
                .overlay(Rectangle().strokeBorder(selected ? Color.white : EditorTheme.danger.opacity(0.85),
                                                  lineWidth: selected ? 2 : 1))
                .overlay(alignment: .leading) { if selected { cutGrip.offset(y: videoTop - top - height / 2 + LanePlan.videoHeight / 2) } }
                .overlay(alignment: .trailing) { if selected { cutGrip.offset(y: videoTop - top - height / 2 + LanePlan.videoHeight / 2) } }
                .offset(x: band.start, y: top)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var cutGrip: some View {
        RoundedRectangle(cornerRadius: 2).fill(Color.white).frame(width: 5, height: 24).shadow(radius: 1)
    }

    private func selectionBand(axis: TimelineAxis, totalHeight: CGFloat) -> some View {
        Group {
            if let selection = data.selection {
                let x0 = axis.x(for: selection.lowerBound)
                let x1 = axis.x(for: selection.upperBound)
                Rectangle()
                    .fill(Brand.green.opacity(0.22))
                    .overlay(Rectangle().strokeBorder(Brand.green, lineWidth: 1.5))
                    .frame(width: max(2, x1 - x0), height: totalHeight - LanePlan.ruler)
                    .offset(x: x0, y: pillRow + LanePlan.ruler)
                    .allowsHitTesting(false)
            }
        }
    }

    private func trimHandles(axis: TimelineAxis, plan: LanePlan) -> some View {
        let top = laneTop(plan, .video)
        func handle(_ seconds: Double, lead: Bool) -> some View {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.primary.opacity(0.85))
                .frame(width: handleWidth, height: LanePlan.videoHeight + 8)
                .overlay(chevron(lead, size: 7))
                .shadow(radius: 1)
                .offset(x: axis.x(for: seconds) + (lead ? handleInset : -handleInset) - handleWidth / 2, y: top - 4)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(lead ? "Trim start" : "Trim end")
                .accessibilityValue(LaneWords.clock(seconds))
                .accessibilityAdjustableAction { direction in
                    actions.pushUndo()
                    actions.setTrim(lead, seconds + (direction == .increment ? 1 : -1))
                }
        }
        return ZStack(alignment: .topLeading) {
            handle(data.trimStart, lead: true)
            handle(data.trimEnd, lead: false)
        }
    }

    private func playhead(axis: TimelineAxis, totalHeight: CGFloat) -> some View {
        let xPos = axis.x(for: data.playhead)
        let top = pillRow + 4
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.primary)
                .frame(width: 2, height: totalHeight - 4)
                .shadow(color: Color(nsColor: .windowBackgroundColor).opacity(0.8), radius: 1)
                .offset(x: xPos - 1, y: top)
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 10))
                .foregroundStyle(Color.primary)
                .offset(x: xPos - 5, y: top - 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The picked stretch's times and length on the ruler: "13:40 to 16:50 \u{00B7} 3:10".
    @ViewBuilder
    private func pickChip(axis: TimelineAxis) -> some View {
        if let selection = data.selection {
            let mid = axis.x(for: (selection.lowerBound + selection.upperBound) / 2)
            let text = InspectorRules.rangeLine(selection.lowerBound, selection.upperBound)
            let width: CGFloat = 168
            Text(text)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: width, height: 16)
                .background(Capsule().fill(Brand.buttonFill))
                .position(x: min(max(mid, axis.origin + width / 2), max(axis.origin + width / 2, axis.origin + axis.width - width / 2)),
                          y: 9)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: header column (sticky)

    private func headerColumn(plan: LanePlan, header: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if plan.row(.sections) != nil {
                plainHeader(SectionLane.laneTitle, icon: "rectangle.split.1x2", height: LanePlan.sectionsHeight, width: header,
                            words: SectionLane.lane(count: data.sections.count))
                    .offset(y: laneTop(plan, .sections))
            }
            if plan.row(.clips) != nil {
                plainHeader("Clips", icon: "bookmark", height: LanePlan.clipsHeight, width: header)
                    .offset(y: laneTop(plan, .clips))
            }
            if plan.row(.questions) != nil {
                plainHeader("Questions", icon: "questionmark.bubble", height: LanePlan.questionsHeight, width: header)
                    .offset(y: laneTop(plan, .questions))
            }
            plainHeader("Video", icon: "film", height: LanePlan.videoHeight, width: header)
                .offset(y: laneTop(plan, .video))
            if plan.row(.notes) != nil, let rows = plan.row(.notes) {
                plainHeader("On screen", icon: "pencil.and.outline", height: rows.height, width: header)
                    .offset(y: laneTop(plan, .notes))
            }
            if let rows = plan.row(.screen) {
                plainHeader("Screen", icon: VisibilitySymbol.share.name, height: rows.height, width: header, words: LayerBlocks.laneWords(.screen, blocks: data.layerBlocks))
                    .offset(y: laneTop(plan, .screen))
            }
            if let rows = plan.row(.camera) {
                plainHeader(LayerBlocks.cameraLaneTitle(meeting: data.meeting), icon: data.meeting ? "person.2" : "person.crop.circle",
                            height: rows.height, width: header,
                            words: LayerBlocks.laneWords(.camera, blocks: data.layerBlocks, cameraMoves: data.cameraMarks.count, meeting: data.meeting))
                    .offset(y: laneTop(plan, .camera))
            }
            if let voices = data.voices {
                voicesHeader(voices: voices, width: header).offset(y: laneTop(plan, .voices))
            }
            plainHeader("Music", icon: "music.note", height: LanePlan.musicHeight, width: header)
                .offset(y: laneTop(plan, .music))
        }
        .frame(width: header, height: pillRow + plan.totalWithRuler, alignment: .topLeading)
        .offset(x: scrollX)
    }

    private func plainHeader(_ title: String, icon: String, height: CGFloat, width: CGFloat, words: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .frame(width: width - 6, height: height, alignment: .leading)
        .frame(width: width, height: height, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title == "Video"
                            ? LaneWords.videoLane(removed: data.cuts.count, speeds: data.speeds.count, joins: data.joins.count)
                            : (words ?? "\(title) lane"))
    }

    /// The combined Voices lane's header: a disclosure, the name and head count, and the summary of
    /// anything that is not default (R15, R16).
    private func voicesHeader(voices: LaneTimelineData.Voices, width: CGFloat) -> some View {
        let people = voices.people.count
        let separate = voices.settings.useSeparate
        let summary = VoiceLaneSummary.text(voices: voices.people, settings: voices.settings)
        let line = separate ? (summary ?? "Everyone as recorded") : "Recording's own sound"
        return Button {
            actions.setVoicesOpen(!voices.open)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(voices.open ? 90 : 0))
                    .frame(width: 12)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text("Voices").font(.system(size: 12, weight: .medium))
                        Text("\u{00B7} \(people)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Text(line)
                        .font(.system(size: 9.5))
                        .foregroundStyle(summary != nil && separate ? Brand.text : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 6)
            .frame(width: width - 6, height: LanePlan.voicesHeight, alignment: .leading)
            .frame(width: width, height: LanePlan.voicesHeight, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!separate)
        .help(separate ? (voices.open ? "Show one lane for everyone" : "Show one lane per person") : "Turn on separate voices in the side panel")
        .accessibilityLabel(LaneWords.voicesLane(people: people))
        .accessibilityValue(LaneWords.voicesValue(open: voices.open, summary: summary, separate: separate))
        .accessibilityHint(voices.open ? "Collapses to one lane" : "Expands to one lane per person")
    }

    /// One person's header: name, M, S, and the volume when it is not 100%.
    private func voiceHeader(person: LaneVoice, settings: VoiceMixSettings, heard: Bool, width: CGFloat) -> some View {
        let lane = settings.lane(person.file)
        func update(_ change: (inout VoiceLaneSetting) -> Void) {
            var next = lane
            change(&next)
            actions.setVoices(settings.applying(next, for: person.file))
        }
        return HStack(spacing: 4) {
            Text(person.name)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(heard ? Color.primary : Color.secondary)
                .help(person.name)
            Spacer(minLength: 2)
            if abs(lane.volume - 1) > 0.005 {
                Text("\(Int((lane.volume * 100).rounded()))%")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            letterButton("M", on: lane.mute, tint: Color(nsColor: .systemRed), name: "Mute \(person.name)") {
                update { $0.mute.toggle() }
            }
            letterButton("S", on: lane.solo, tint: Brand.buttonFill, name: "Solo \(person.name)") {
                update { $0.solo.toggle() }
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 6)
        .frame(width: width, height: LanePlan.voiceHeight, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture { actions.selectVoice(person.file) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(person.name)
        .accessibilityValue("Volume \(LaneWords.volume(lane.volume))\(lane.mute ? ", muted" : "")\(lane.solo ? ", solo" : "")")
        .accessibilityAdjustableAction { direction in
            update { $0.volume = min(VoiceLaneSetting.maxVolume, max(0, $0.volume + (direction == .increment ? 0.1 : -0.1))) }
        }
        .accessibilityAction(named: lane.mute ? "Unmute" : "Mute") { update { $0.mute.toggle() } }
        .accessibilityAction(named: lane.solo ? "Remove solo" : "Solo") { update { $0.solo.toggle() } }
    }

    private func letterButton(_ letter: String, on: Bool, tint: Color, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(on ? Color.white : Color.primary.opacity(0.8))
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(on ? tint : Color.primary.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }

    // MARK: gesture (one layer, one axis)

    private func gesture(axis: TimelineAxis, plan: LanePlan, header: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let t = axis.time(at: value.location.x)
                if drag == nil {
                    drag = decide(value.startLocation, axis: axis, plan: plan, header: header)
                    dragMoved = false
                    switch drag {
                    case .sectionEdge:
                        break
                    case .trimLead, .trimTrail, .mergeTrimLead, .mergeTrimTrail, .cutEdge:
                        actions.pushUndo()
                        // The picture follows the handle, so hold still.
                        actions.pause()
                    default:
                        break
                    }
                }
                if hypot(value.translation.width, value.translation.height) > 3 { dragMoved = true }
                let snapping = !NSEvent.modifierFlags.contains(.option)
                switch drag {
                case .scrub:
                    actions.seek(t)
                case .select(let anchor):
                    guard dragMoved else { return }
                    let snappedT = LaneSnap.snapped(t, candidates: snapPoints(), axis: axis, enabled: snapping)
                    actions.setSelection(LaneHitRules.pick(anchor: anchor, current: snappedT, duration: data.duration, minimum: 0))
                case .trimLead:
                    actions.setTrim(true, t)
                case .trimTrail:
                    actions.setTrim(false, t)
                case .mergeTrimLead(let index):
                    actions.setJoinTrim(index, true, t)
                case .mergeTrimTrail(let index):
                    actions.setJoinTrim(index, false, t)
                case .cutEdge(let id, let isLead):
                    actions.setCut(id, isLead, LaneSnap.snapped(t, candidates: snapPoints(), axis: axis, enabled: snapping))
                case .sectionEdge(let id, let isLead):
                    let candidates = SectionLane.snapCandidates(data.sections, dragging: id, playhead: data.playhead)
                    sectionPreview = (id, isLead, LaneSnap.snapped(t, candidates: candidates, axis: axis, enabled: snapping))
                case .ignore, nil:
                    break
                }
            }
            .onEnded { value in
                if case .sectionEdge = drag, let p = sectionPreview {
                    actions.moveSectionEdge(p.id, p.isLead, p.time)
                    actions.announce("Moved to \(LaneWords.clock(p.time))")
                }
                sectionPreview = nil
                if case .select(let anchor) = drag {
                    if !dragMoved {
                        actions.click(anchor)
                    } else {
                        let end = axis.time(at: value.location.x)
                        if let range = LaneHitRules.pick(anchor: anchor, current: end, duration: data.duration) {
                            actions.announce(LaneWords.picked(range))
                        } else {
                            actions.setSelection(nil)
                        }
                    }
                }
                drag = nil
            }
    }

    private func decide(_ start: CGPoint, axis: TimelineAxis, plan: LanePlan, header: CGFloat) -> LaneHitTarget {
        if start.y < pillRow { return .ignore }
        // The sticky header column swallows presses; it has its own buttons.
        if start.x - scrollX < header { return .ignore }
        var handles: [(x: CGFloat, target: LaneHitTarget)] = [
            (axis.x(for: data.trimStart) + handleInset, .trimLead),
            (axis.x(for: data.trimEnd) - handleInset, .trimTrail),
        ]
        for join in data.joins {
            handles.append((axis.x(for: join.offset + join.trimStart) + handleInset, .mergeTrimLead(join.index)))
            handles.append((axis.x(for: join.offset + join.trimEnd) - handleInset, .mergeTrimTrail(join.index)))
        }
        // Removed-stretch edges lose ties to the trim handles.
        for cut in data.cuts {
            handles.append((axis.x(for: cut.start) + 2, .cutEdge(id: cut.id, isLead: true)))
            handles.append((axis.x(for: cut.end) + 2, .cutEdge(id: cut.id, isLead: false)))
        }
        // The Sections lane: an edge (of the later block when two share it) is dragged; the middle of a block is the block's own click.
        let laneY = start.y - pillRow - LanePlan.ruler
        if let row = plan.row(.sections), laneY >= row.top - 2, laneY <= row.top + row.height + 2 {
            var edges: [(x: CGFloat, id: String, isLead: Bool)] = []
            for b in data.sections { edges.append((axis.x(for: b.start), b.id, true)); edges.append((axis.x(for: b.end), b.id, false)) }
            if let hit = edges.filter({ abs($0.x - start.x) <= 8 }).min(by: { abs($0.x - start.x) < abs($1.x - start.x) }) {
                return .sectionEdge(id: hit.id, isLead: hit.isLead)
            }
            if data.sections.contains(where: { axis.x(for: $0.start) < start.x && start.x < axis.x(for: $0.end) }) { return .ignore }
        }
        return LaneHitRules.decide(point: CGPoint(x: start.x, y: start.y - pillRow), plan: plan, axis: axis, handles: handles)
    }

    /// What an edge snaps to: the playhead, trims, joins, marks and other removed stretches' edges.
    private func snapPoints() -> [Double] {
        var points = [data.playhead, data.trimStart, data.trimEnd]
        points += data.cuts.flatMap { [$0.start, $0.end] }
        points += data.joins.map(\.offset)
        points += data.marks.flatMap { [$0.start, $0.end] }
        points += data.splits
        return points
    }
}

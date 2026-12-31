//
//  LabTaskViews.swift
//
//  Tasks on screen (docs/specs/lab-web.md LW9): the toolbar button's face, the list in Lab's own card, and the strip of
//  one recorded laptop (under the machine window's bar, and floating under the picture in full screen). What they do is
//  `LabControlRoomModel`; what they say is `LabTaskStrip` (`LabTaskRules.swift`). All of it is on this Mac only.
//
import SwiftUI

/// The words and the count of the Tasks button. Narrow: the icon alone.
struct LabTasksButtonLabel: View {
    let count: Int
    var narrow = false
    var open = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.number").labIcon(14, .semibold)
            if !narrow {
                Text("Tasks").lineLimit(1)
                if count > 0 {
                    Text("\(count)").font(.lab(.caption, .semibold)).monospacedDigit()
                        .foregroundStyle(LabColor.ink)
                        .padding(.horizontal, 6).frame(minWidth: 20).frame(height: 20)
                        .background(LabColor.honey, in: Capsule())
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 0 ? "Tasks, \(count)" : "Tasks")
    }
}

/// The Tasks button and its card, for a toolbar.
struct LabTasksButton: View {
    @ObservedObject var fleet: LabControlRoomModel
    var narrow = false
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { LabTasksButtonLabel(count: fleet.taskList.tasks.count, narrow: narrow, open: open) }
            .buttonStyle(.labPill(open ? .on : .quiet, .large, round: narrow))
            .help("Tasks: the list you work through with each tester. They do not see it.")
            .labCardPopover(isPresented: $open, name: "Tasks") { LabTaskPanel(fleet: fleet) }
    }
}

/// The same button on the full-screen bar, whose card hangs under it.
struct LabBarTasksButton: View {
    @ObservedObject var fleet: LabControlRoomModel
    @State private var open = false

    var body: some View {
        let count = fleet.taskList.tasks.count
        Button { open.toggle() } label: {
            LabBarLabel(count > 0 ? "Tasks \(count)" : "Tasks", symbol: "list.number", on: open)
        }
        .help("Tasks: the list you work through with each tester. They do not see it.")
        .labCardPopover(isPresented: $open, name: "Tasks") { LabTaskPanel(fleet: fleet) }
    }
}

/// The list: add, rename, reorder, remove.
struct LabTaskPanel: View {
    @ObservedObject var fleet: LabControlRoomModel
    @State private var adding = ""
    @State private var editing: String?
    @State private var edited = ""
    /// The task whose removal is being asked about.
    @State private var removing: String?
    @State private var dragging: String?
    @State private var dragOffset: CGFloat = 0
    @State private var hovering: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case add, rename }
    static let width: CGFloat = 400
    private static let rowHeight: CGFloat = 46
    /// Longer than this, the rows scroll.
    private static let tallest = 8

    /// Off-screen renders: the card as it looks while a name is typed, or while a removal is asked about.
    init(fleet: LabControlRoomModel, adding: String = "", removing: String? = nil) {
        self.fleet = fleet
        _adding = State(initialValue: adding)
        _removing = State(initialValue: removing)
    }

    private var tasks: [LabTask] { fleet.taskList.tasks }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Tasks").labHeading(.section).accessibilityAddTraits(.isHeader)
                Text("Your tester does not see these.").font(.lab(.small)).foregroundStyle(LabColor.muted)
            }
            .padding(.horizontal, 8).padding(.bottom, 12)
            if tasks.count > Self.tallest {
                ScrollView { rows }.frame(height: Self.rowHeight * CGFloat(Self.tallest))
            } else {
                rows
            }
            if fleet.taskList.isFull {
                Text("\(LabTaskList.maxTasks) tasks is the most a list holds.").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .padding(.horizontal, 8).padding(.top, 8)
            } else {
                addField.padding(.top, 6)
            }
            if !tasks.isEmpty {
                Text("Drag to reorder. Click a name to change it.").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .padding(.horizontal, 8).padding(.top, 12)
            }
        }
        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 16)
        .frame(width: Self.width, alignment: .leading)
        .labBase()
        .onChange(of: focus) { old, new in if old == .rename, new != .rename { commitRename() } }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                Group {
                    if removing == task.id { askRow(task) } else { row(task, index: index) }
                }
                .frame(height: Self.rowHeight)
                .offset(y: dragging == task.id ? dragOffset : 0)
                .zIndex(dragging == task.id ? 1 : 0)
            }
        }
    }

    private func row(_ task: LabTask, index: Int) -> some View {
        let lit = hovering == task.id || dragging == task.id
        return HStack(spacing: 10) {
            LabDragGrip()
            Text("\(index + 1)").foregroundStyle(LabColor.muted).monospacedDigit().frame(minWidth: 14, alignment: .leading)
            if editing == task.id {
                TextField("Task name", text: $edited)
                    .textFieldStyle(.plain).font(.lab(.body, .semibold))
                    .focused($focus, equals: .rename)
                    .onSubmit { commitRename() }
                    .onAppear { focus = .rename }
            } else {
                Button { commitRename(); edited = task.name; editing = task.id } label: {
                    Text(task.name).font(.lab(.body, .semibold)).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(task.name)
                .accessibilityHint("Changes the name")
            }
            Button {
                if fleet.taskRemovalLosesTime(task.id) { removing = task.id } else { fleet.removeTask(task.id) }
            } label: {
                Image(systemName: "xmark").labIcon(11, .semibold).foregroundStyle(LabColor.muted)
                    .frame(width: 30, height: 30)
                    .background(hovering == task.id ? LabColor.surface : .clear, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Remove this task")
            .accessibilityLabel("Remove \(task.name)")
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(lit ? LabColor.quiet : .clear, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        .contentShape(Rectangle())
        .onHover { over in hovering = over ? task.id : (hovering == task.id ? nil : hovering) }
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in commitRename(); dragging = task.id; dragOffset = value.translation.height }
            .onEnded { value in
                fleet.moveTask(task.id, to: LabTaskList.dropIndex(from: index, offset: value.translation.height,
                                                                  height: Self.rowHeight, count: tasks.count))
                dragging = nil; dragOffset = 0
            })
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move up") { fleet.moveTask(task.id, to: index - 1) }
        .accessibilityAction(named: "Move down") { fleet.moveTask(task.id, to: index + 1) }
    }

    /// The take being recorded has a time for it, which goes with it.
    private func askRow(_ task: LabTask) -> some View {
        HStack(spacing: 8) {
            Text("Remove it and its time in this recording?").font(.lab(.small, .semibold))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Cancel") { removing = nil }.buttonStyle(.labPill(.white, .small))
            Button("Remove") { removing = nil; fleet.removeTask(task.id) }.buttonStyle(.labPill(.stop, .small))
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(height: Self.rowHeight)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Remove \(task.name)?")
    }

    private var addField: some View {
        HStack(spacing: 10) {
            Text("\(tasks.count + 1)").foregroundStyle(LabColor.muted).monospacedDigit().frame(minWidth: 14, alignment: .leading)
            TextField("Add a task", text: $adding)
                .textFieldStyle(.plain).font(.lab(.body))
                .focused($focus, equals: .add)
                .onSubmit { add() }
                .onAppear { focus = .add }
            if !adding.isEmpty {
                Button(action: add) {
                    HStack(spacing: 5) {
                        Image(systemName: "return").labIcon(11)
                        Text("Return").font(.lab(.caption))
                    }
                    .foregroundStyle(LabColor.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add the task")
            }
        }
        .padding(.leading, 16).padding(.trailing, 12)
        .frame(height: Self.rowHeight)
        .overlay(RoundedRectangle(cornerRadius: LabRadius.field, style: .circular)
            .strokeBorder(focus == .add || !adding.isEmpty ? LabColor.act : LabColor.line, lineWidth: 2))
    }

    private func add() {
        fleet.addTask(adding)
        adding = ""
        focus = .add
    }

    private func commitRename() {
        guard let id = editing else { return }
        editing = nil
        fleet.renameTask(id, to: edited)
    }
}

/// Six small dots: this row can be dragged.
private struct LabDragGrip: View {
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(LabColor.controlLine).frame(width: 2.5, height: 2.5) }
                }
            }
        }
        .frame(width: 14)
        .accessibilityHidden(true)
    }
}

/// One laptop's strip. `floating`: the white capsule under the picture in full screen.
struct LabTaskStripView: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    var narrow = false
    var floating = false
    static let height: CGFloat = 56
    static let floatingHeight: CGFloat = 52

    var body: some View {
        if let strip = fleet.taskStrip(for: tile) {
            content(strip)
        }
    }

    private func content(_ strip: LabTaskStrip) -> some View {
        HStack(spacing: narrow ? 12 : 14) {
            // Past a dozen the little bars say nothing.
            if !narrow, strip.bars.count <= 12 { bars(strip.bars) }
            Text(strip.label).foregroundStyle(LabColor.muted).monospacedDigit().lineLimit(1).fixedSize()
            if let name = strip.name {
                Text(name).font(.lab(.title, .semibold)).lineLimit(1).truncationMode(.tail).help(name)
                    .layoutPriority(1)
            }
            if let time = strip.time {
                Text(time).font(.lab(.title, .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                    .frame(minWidth: 40, alignment: .leading)
                    .accessibilityLabel("Time on this task, \(time)")
            }
            Spacer(minLength: 8)
            if let undo = narrow ? strip.shortUndo : strip.undo {
                undoChip(undo)
            } else if !narrow, !floating, let then = strip.then {
                Text("Then: \(then)").font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1).truncationMode(.tail)
                Rectangle().fill(LabColor.line).frame(width: 1, height: 24).accessibilityHidden(true)
            }
            if strip.quietEnd {
                Button { fleet.pressTask(.end, on: tile) } label: { Text("End task").fixedSize() }
                    .buttonStyle(.labPill(.quiet, .large))
            }
            if let main = strip.main { mainButton(main) }
        }
        .padding(.leading, narrow ? 20 : 22).padding(.trailing, floating ? 4 : narrow ? 12 : 18)
        .frame(height: floating ? Self.floatingHeight : Self.height)
        .modifier(LabTaskStripSurface(floating: floating))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tasks for \(tile.label)")
    }

    private func bars(_ list: [LabTaskStrip.Bar]) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, bar in
                Capsule().fill(bar == .done ? LabColor.act : bar == .now ? LabColor.live : LabColor.quietDeep)
                    .frame(width: 22, height: 6)
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    private func undoChip(_ words: String) -> some View {
        HStack(spacing: 10) {
            Text(words).font(.lab(.small)).monospacedDigit().lineLimit(1)
            Button("Undo") { fleet.undoTask(on: tile) }.buttonStyle(.labPill(.white, .small))
        }
        .padding(.leading, 16).padding(.trailing, 4)
        .frame(height: 44)
        .background(LabColor.quiet, in: Capsule())
        .fixedSize()
    }

    /// Command Return, except while the tester has this Mac's keyboard: then every key is theirs.
    @ViewBuilder private func mainButton(_ title: String) -> some View {
        let button = Button { fleet.pressTask(.main, on: tile) } label: {
            HStack(spacing: 8) {
                Text(title)
                if !tile.captured { Text(LabShortcuts.task.keys).font(.lab(.caption, .medium)).opacity(0.65) }
            }
            .fixedSize()
            .frame(minWidth: narrow ? 128 : 144)
        }
        .buttonStyle(.labPill(.main, .large))
        if tile.captured { button } else { button.keyboardShortcut(LabShortcuts.task.keyboard) }
    }
}

private struct LabTaskStripSurface: ViewModifier {
    let floating: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if floating {
            content.labFloating()
        } else {
            content.frame(maxWidth: .infinity)
                .background(LabColor.surface)
                .overlay(alignment: .top) { Rectangle().fill(LabColor.line).frame(height: 1) }
        }
    }
}

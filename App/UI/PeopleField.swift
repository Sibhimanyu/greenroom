//
//  PeopleField.swift
//  Greenroom
//
//  The one email box with live suggestions (contract .context/plans/people-picker.md), used in every place a person types an email:
//  the Share modal, OnwardShareView, the Invite sheet, the Schedule sheet (Host and invites), and a section's "who it is for".
//  Under the box: a list of people (people I worked with first, tagged "Recent", then my organisation's), picked with ↑ ↓ Return
//  or Tab, closed with Esc, or clicked. A whole address nobody suggested still works ("Add <email>"). When the organisation cannot
//  be searched yet, the last row says so and connects WorkDrive. Focused with nothing typed and nobody recent, one line of help
//  (a hint row: never picked by a key or a click). Every person row and chip carries a PersonAvatar (their photo when known). Signed out, or with no answer, it is a plain field.
//
//  Three shapes: several emails as chips (`chips:`), one email in the text (`single`, the default), and `onPick:` (the Share modal:
//  a pick or Return hands the address over and the box empties). The rules are pure, in PeopleFieldRules; the calls are DirectoryClient.
//  The list is an overlay under the box (it never moves the layout) and the box lifts itself above its neighbours while it is open.
//
import SwiftUI

/// Wired once at launch (AppDelegate): the app's directory and what the connect row does. The render and tests use their own.
@MainActor
enum PeopleFieldHooks {
    static var directory: PeopleDirectory = NoDirectory()
    static var connect: () -> Void = {}
    /// This account's address, left out of the suggestions and not added as a chip.
    static var ownEmail: () -> String? = { nil }
}

@MainActor
final class PeopleFieldModel: ObservableObject {
    @Published var answer: DirectoryAnswer?
    @Published var highlight: Int?
    @Published var open = false
    /// The pointer is on the list: a click there takes the focus out of the box first, and must not close the list under it.
    var pointerOnList = false
    private var task: Task<Void, Never>?
    private var serial = 0
    private var lastLookup: PeopleFieldRules.Lookup?

    nonisolated init(answer: DirectoryAnswer? = nil, open: Bool = false, highlight: Int? = nil) {
        _answer = Published(initialValue: answer); _open = Published(initialValue: open); _highlight = Published(initialValue: highlight)
    }

    func refresh(token: String, directory: PeopleDirectory) {
        open = true
        let l = PeopleFieldRules.lookup(token: token)
        if l == lastLookup, answer != nil { return }
        lastLookup = l
        task?.cancel()
        serial += 1
        let mine = serial
        task = Task { [weak self] in
            let wait = PeopleFieldRules.delay(for: l)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            let a: DirectoryAnswer
            switch l {
            case .recent: a = await directory.search("")
            case .search(let q): a = await directory.search(q)
            }
            guard let self, !Task.isCancelled, mine == self.serial else { return }
            self.answer = a
        }
    }

    func close() {
        open = false; highlight = nil
        task?.cancel(); serial += 1; lastLookup = nil
    }
}

struct PeopleField: View {
    @Binding var text: String
    /// Several emails: each becomes a chip. Nil: the text is the one email.
    var chips: Binding<[String]>?
    /// People already on the list (not suggested again). The chips count too.
    var exclude: [String] = []
    var ownEmail: String?
    var placeholder = "Add an email address"
    var label = "Email address"
    var size: CGFloat = 13
    var radius: CGFloat = 8
    var fill: AnyShapeStyle = AnyShapeStyle(.quinary)
    var line: Color = Color(nsColor: .separatorColor).opacity(0.6)
    var disabled = false
    /// The box is outlined in amber (the caller has a message under it).
    var problem = false
    /// Focus the box when it appears (a modal's first field).
    var autofocus = false
    /// The Share modal: a picked or typed address is handed over (and the box empties) instead of staying in the text.
    var onPick: ((String) -> Void)?
    /// Return with nothing to pick and nothing typed (a form's default button).
    var onSubmit: (() -> Void)?
    var directory: PeopleDirectory?
    var connect: (() -> Void)?
    /// The message under the box in chips mode (a piece that is not an address).
    @State private var message: String?
    @StateObject private var model: PeopleFieldModel
    @FocusState private var focused: Bool
    @State private var ignoreNextChange = false
    @State private var boxHeight: CGFloat = 30

    init(text: Binding<String>, chips: Binding<[String]>? = nil, exclude: [String] = [], ownEmail: String? = nil,
         placeholder: String = "Add an email address", label: String = "Email address", size: CGFloat = 13, radius: CGFloat = 8,
         fill: AnyShapeStyle = AnyShapeStyle(.quinary), line: Color = Color(nsColor: .separatorColor).opacity(0.6), disabled: Bool = false, problem: Bool = false, autofocus: Bool = false,
         onPick: ((String) -> Void)? = nil, onSubmit: (() -> Void)? = nil, directory: PeopleDirectory? = nil, connect: (() -> Void)? = nil,
         model: PeopleFieldModel = PeopleFieldModel()) {
        _text = text; self.chips = chips; self.exclude = exclude; self.ownEmail = ownEmail
        self.placeholder = placeholder; self.label = label; self.size = size; self.radius = radius; self.fill = fill; self.line = line
        self.disabled = disabled; self.problem = problem; self.autofocus = autofocus; self.onPick = onPick; self.onSubmit = onSubmit; self.directory = directory; self.connect = connect
        _model = StateObject(wrappedValue: model)
    }

    private var own: String? { ownEmail ?? PeopleFieldHooks.ownEmail() }
    private var several: Bool { chips != nil }
    private var chipList: [String] { chips?.wrappedValue ?? [] }
    private var token: String { PeopleFieldRules.token(of: text, several: several) }
    private var rows: [PeopleFieldRules.Row] {
        PeopleFieldRules.rows(answer: model.answer, token: token, exclude: exclude + chipList, own: own)
    }
    private var showList: Bool { model.open && !disabled && !rows.isEmpty }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            box(shape)
                .background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { _, h in boxHeight = h } })
                .overlay(alignment: .topLeading) {
                    if showList { list.offset(y: boxHeight + 4) }
                }
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zIndex(showList ? 10 : 0)
        .onAppear { if autofocus { focused = true } }
        .onChange(of: focused) { _, now in
            if now { model.refresh(token: token, directory: source) }
            else if !model.pointerOnList { settle(); model.close() }
        }
        .onChange(of: text) { _, new in textChanged(new) }
        .onChange(of: rows.count) { _, n in model.highlight = PeopleFieldRules.clamped(model.highlight, count: n) }
    }

    private var source: PeopleDirectory { directory ?? PeopleFieldHooks.directory }

    // MARK: The box

    private func box(_ shape: RoundedRectangle) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(chipList, id: \.self) { chip($0) }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: size))
                .focused($focused)
                .frame(minWidth: chipList.isEmpty ? 160 : 120)
                .overlay(alignment: .leading) {
                    // Drawn here, not as the field's prompt: the prompt took the typed text's colour.
                    if text.isEmpty && chipList.isEmpty {
                        Text(placeholder).font(.system(size: size)).foregroundStyle(.secondary).lineLimit(1).allowsHitTesting(false)
                    }
                }
                .layoutValue(key: FlowGrowKey.self, value: true)
                .onSubmit(returned)
                .onKeyPress(.downArrow) { arrow(1) }
                .onKeyPress(.upArrow) { arrow(-1) }
                .onKeyPress(.escape) { escape() }
                .onKeyPress(.tab) { tabbed() }
                .onKeyPress(.delete) { backspaced() }
                .allowsHitTesting(!disabled)
                .accessibilityLabel(label)
                .accessibilityHint(showList ? "Suggestions below. Use the arrow keys, then Return." : "")
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(minHeight: size >= 14 ? 34 : 28, alignment: .leading)
        .background { shape.fill(fill) }
        .overlay { shape.strokeBorder(message == nil && !problem ? line : Brand.netText, lineWidth: message == nil && !problem ? 0.5 : 1) }
        .overlay { shape.strokeBorder(Brand.green, lineWidth: 1.5).opacity(focused ? 1 : 0) }
        .contentShape(shape)
        .onTapGesture { focused = true }
        .opacity(disabled ? 0.6 : 1)
    }

    private func chip(_ email: String) -> some View {
        HStack(spacing: 4) {
            PersonAvatar(email: email, size: 16)
            Text(email).font(.system(size: size - 1)).lineLimit(1).truncationMode(.middle)
            Button { chips?.wrappedValue.removeAll { $0 == email } } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Remove \(email)").accessibilityLabel("Remove \(email)")
        }
        .padding(.leading, 3).padding(.trailing, 3).padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.09)))
    }

    // MARK: The list

    private var list: some View {
        let rows = self.rows
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                if case .connect = row, i > 0 { Divider() }
                PeopleRowView(row: row, highlighted: model.highlight == i, size: size)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside, row.isPickable { model.highlight = i } }
                    .onTapGesture { if row.isPickable { activate(row) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PeopleFieldRules.spoken(row))
                    .accessibilityAddTraits(!row.isPickable ? [] : model.highlight == i ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: radius + 2, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: radius + 2, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .onHover { model.pointerOnList = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PeopleFieldRules.listLabel)
    }

    // MARK: What happens

    private func setText(_ s: String) {
        guard text != s else { return }
        ignoreNextChange = true; text = s
    }

    private func textChanged(_ new: String) {
        if ignoreNextChange { ignoreNextChange = false } else {
            model.highlight = nil
            if let chips {
                let c = PeopleFieldRules.commit(new, existing: chips.wrappedValue, own: own, final: false)
                if !c.added.isEmpty || c.leftover != new {
                    chips.wrappedValue += c.added
                    setText(c.leftover)
                    message = c.message
                } else { message = nil }
            } else { message = nil }
        }
        if focused { model.refresh(token: PeopleFieldRules.token(of: text, several: several), directory: source) }
    }

    /// Take what is typed into a chip (Return, Tab, leaving the box).
    @discardableResult
    private func takeTyped() -> Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        if let chips {
            let c = PeopleFieldRules.commit(text, existing: chips.wrappedValue, own: own, final: true)
            chips.wrappedValue += c.added
            message = c.message
            setText(c.leftover)
            return !c.added.isEmpty
        }
        if let onPick, PeopleFieldRules.isEmail(typed) { onPick(typed); return true }
        return false
    }

    /// Leaving the box: a typed whole address is kept, not lost.
    private func settle() { if several { takeTyped() } }

    private func returned() {
        switch PeopleFieldRules.activation(key: .returnKey, rows: rows, highlighted: model.highlight) {
        case .pick(let row): activate(row)
        case .takeTyped:
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onSubmit?(); return }
            model.close()
            if several { takeTyped(); focused = true } else if let onSubmit { onSubmit() } else { takeTyped() }
        case .passThrough: break
        }
    }

    private func arrow(_ step: Int) -> KeyPress.Result {
        guard !disabled else { return .ignored }
        if !showList { model.refresh(token: token, directory: source); return .handled }
        model.highlight = PeopleFieldRules.moved(model.highlight, by: step, rows: rows)
        return .handled
    }

    private func escape() -> KeyPress.Result {
        guard showList else { return .ignored }
        model.close(); return .handled
    }

    private func tabbed() -> KeyPress.Result {
        switch PeopleFieldRules.activation(key: .tab, rows: rows, highlighted: model.highlight) {
        case .pick(let row): activate(row); return .handled
        case .takeTyped, .passThrough:
            if several, takeTyped() { return .handled }
            model.close(); return .ignored
        }
    }

    private func backspaced() -> KeyPress.Result {
        guard PeopleFieldRules.backspaceRemovesChip(text: text, chips: chipList) else { return .ignored }
        chips?.wrappedValue.removeLast(); message = nil
        return .handled
    }

    private func activate(_ row: PeopleFieldRules.Row) {
        switch row {
        case .person(let p): choose(p.email)
        case .add(let e): choose(e)
        case .hint: return
        case .connect:
            model.close(); model.pointerOnList = false
            (connect ?? PeopleFieldHooks.connect)()
            return
        }
    }

    private func choose(_ email: String) {
        model.close(); model.pointerOnList = false
        message = nil
        if let chips {
            let c = PeopleFieldRules.commit(email, existing: chips.wrappedValue, own: own, final: true)
            chips.wrappedValue += c.added
            setText("")
        } else if let onPick {
            setText("")
            onPick(email)
        } else {
            setText(email)
        }
        focused = true
    }
}

// MARK: - A row

private struct PeopleRowView: View {
    let row: PeopleFieldRules.Row
    let highlighted: Bool
    let size: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            switch row {
            case .person(let p):
                PersonAvatar(name: p.name, email: p.email, zuid: p.zuid, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    if let name = p.name {
                        Text(name).font(.system(size: size, weight: .medium)).lineLimit(1)
                        Text(p.email).font(.system(size: size - 1.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(p.email).font(.system(size: size, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 6)
                if p.recent {
                    Text(PeopleFieldRules.recentTag).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            case .add(let e):
                glyph("plus")
                Text(PeopleFieldRules.addRow(e)).font(.system(size: size, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            case .hint(let text):
                glyph("magnifyingglass")
                Text(text).font(.system(size: size - 1)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            case .connect:
                glyph("link")
                Text(PeopleFieldRules.connectRow).font(.system(size: size - 1, weight: .medium)).foregroundStyle(Brand.link)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(highlighted ? Brand.green.opacity(0.16) : Color.clear))
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .frame(width: 26, height: 26).background(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Chips flow

private struct FlowGrowKey: LayoutValueKey { static let defaultValue = false }

/// Chips wrap onto new lines; the typing field takes what is left of the last line (and its own line when that is too narrow).
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    private func place(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let ideal = v.sizeThatFits(.unspecified)
            let grow = v[FlowGrowKey.self]
            let minW = min(ideal.width, width)
            if x > 0, x + minW > width { x = 0; y += rowH + spacing; rowH = 0 }
            let w = grow ? max(minW, width - x) : minW
            frames.append(CGRect(x: x, y: y, width: w, height: ideal.height))
            x += w + spacing; rowH = max(rowH, ideal.height)
        }
        return (frames, y + rowH)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        return CGSize(width: w, height: place(subviews, width: w).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = place(subviews, width: bounds.width)
        for (v, f) in zip(subviews, p.frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY),
                    proposal: ProposedViewSize(width: f.width, height: f.height))
        }
    }
}

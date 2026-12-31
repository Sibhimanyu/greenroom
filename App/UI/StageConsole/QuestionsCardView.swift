//
//  QuestionsCardView.swift
//  Greenroom
//
//  The Stage console's Questions card (docs/specs/stage-questions.md Q1, Q4): the header (Add and a menu), Open / Answered with
//  live counts, the On screen row pinned on top of Open, the rows and their buttons, an inline reply field, and the Undo that
//  follows a delete. Every decision (counts, order, which buttons, the words) is `QuestionsCardRules`; this file only draws.
//  The card sits inside the page's `ConsoleCard`.
//
import SwiftUI

struct QuestionsCardView: View {
    let model: StageConsoleModel

    /// Where the card begins: always the defaults in the app; the off-screen render sets a pile, an open box or an Undo.
    struct Start {
        var pile: QuestionPile = .open
        var adding = false
        var replyingTo: String?
        var expanded: Set<String> = []
        var undo: QuestionsCardRules.Undo?
    }

    init(model: StageConsoleModel) {
        self.model = model
        let s = model.questionsStart
        _pile = State(initialValue: s.pile)
        _adding = State(initialValue: s.adding)
        _replyingTo = State(initialValue: s.replyingTo)
        _expanded = State(initialValue: s.expanded)
        _undo = State(initialValue: s.undo)
    }

    @State private var pile: QuestionPile
    /// The person's last Top / New choice; it only counts while everyone sees all questions.
    @State private var order: QuestionOrder = .top
    @State private var adding: Bool
    @State private var addText = ""
    @State private var replyingTo: String?
    @State private var replyText = ""
    @State private var editingID: String?
    @State private var editText = ""
    @State private var editNote: String?
    @State private var expanded: Set<String>
    @State private var undo: QuestionsCardRules.Undo?
    @State private var audienceQR = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            content(now: context.date)
        }
    }

    private func content(now: Date) -> some View {
        let started = QuestionsRules.showsList(sessionStarted: model.sessionStarted)
        let card = QuestionsCardRules.card(model.questions, everyoneSees: model.everyoneSees, choice: order, moments: model.moments, now: now)
        let rows = pile == .open ? card.open : card.answered
        return VStack(alignment: .leading, spacing: 8) {
            header(started: started)
            audienceRow
            ForEach([model.joinCardByLine, model.shownByLine, model.slotNote].compactMap { $0 }, id: \.self) { line in
                Text(line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if started, adding { addBox }
            if let note = model.questionsNote {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = model.questionsProblem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
            if !started {
                // S14.7: the code is on screen; the list exists once the session starts.
                Text(QuestionsRules.waitingText).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                pileRow(card)
                list(card, rows: rows)
                if let undo, undo.isLive(at: now) { undoBar(undo) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Collapse.animation, value: adding)
        .animation(Collapse.animation, value: card.showsSwitch && pile == .open)
    }

    // MARK: Header (Q4.1)

    private func header(started: Bool) -> some View {
        ConsoleEyebrow(title: "Questions", minHeight: 24) {
            HStack(spacing: 8) {
                if started {
                    Button { Collapse.animate { adding.toggle() } } label: {
                        Label(QuestionsCardRules.addTitle, systemImage: adding ? "xmark" : "plus")
                    }
                    .controlSize(.small)
                    .help(adding ? "Close the box" : "Type a question of your own")
                    menu
                }
            }
        }
    }

    // MARK: The audience's code (stage-mode S9.14, moved here 2026-12-18)

    /// One tidy box under the header: the code (left, copies on click) with its QR button at the right, a hairline, then the Join card
    /// switch on its own line. Same fill as the question rows below, so the card reads as one column at any width.
    @ViewBuilder private var audienceRow: some View {
        if let code = model.code {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    CopyHoverButton(label: QuestionsRules.audienceLabel, labelFont: .system(size: 11, weight: .semibold), labelColor: nil, showsIcon: true,
                                    alignment: .leading,
                                    choices: QuestionsRules.copyChoices(.audience, code: code),
                                    accessibility: QuestionsRules.copyAccessibilityLabel(.audience),
                                    help: QuestionsRules.audienceHelp + " " + QuestionsRules.copyHelp(.audience) + ".") {
                        Text(StageSignalRules.displayCode(code))
                            .font(.system(size: 20, weight: .bold, design: .monospaced)).monospacedDigit().tracking(1)
                            .minimumScaleFactor(0.7).lineLimit(1)
                    }
                    Button(QuestionsRules.audienceQRButton) { audienceQR = true }
                        .controlSize(.small).fixedSize().help(QuestionsRules.audienceQRHelp)
                }
                Divider().opacity(0.6)
                HStack(spacing: 8) {
                    Text(StageConsoleRules.joinCardTitle).font(.system(size: 12))
                    Spacer(minLength: 4)
                    ConsoleSwitch(title: StageConsoleRules.joinCardTitle, isOn: model.showJoinCard) { model.actions.setJoinCard($0) }
                }
                .help(StageConsoleRules.joinCardHelp)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
            .sheet(isPresented: $audienceQR) {
                AudienceJoinSheet(code: code) { audienceQR = false }
            }
        }
    }

    private var menu: some View {
        Menu {
            Toggle(QuestionsRules.everyoneSeesTitle, isOn: Binding(get: { model.everyoneSees }, set: { model.actions.setEveryoneSees($0) }))
            if model.hasQuestionsLink {
                Button("Copy link") { model.actions.copyQuestionsLink() }
            }
            Divider()
            Button(QuestionsRules.startFreshTitle) { model.actions.startFresh() }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .controlSize(.small).help("More").accessibilityLabel("More about questions")
    }

    // MARK: Add (Q4.2)

    private var addBox: some View {
        ConsoleLineField(placeholder: QuestionsRules.addPlaceholder, text: $addText, onSubmit: {
            guard case .ok(let clean) = QuestionsRules.cleanQuestion(addText) else { addText = ""; return }
            model.actions.addQuestion(clean)
            addText = ""
        }, autofocus: true, onCancel: { Collapse.animate { adding = false; addText = "" } })
        .onChange(of: addText) { _, new in
            if new.count > QuestionsRules.maxQuestionLength { addText = String(new.prefix(QuestionsRules.maxQuestionLength)) }
        }
        .transition(.opacity)
    }

    // MARK: Open / Answered (Q4.3)

    private func pileRow(_ card: QuestionsCardRules.Card) -> some View {
        HStack(spacing: 8) {
            GreenroomSegmented("Questions", selection: $pile, options: QuestionPile.allCases) { Text(card.switchTitle($0)) }
            Spacer(minLength: 0)
            if card.showsSwitch, pile == .open {
                GreenroomSegmented("Order", selection: $order, options: QuestionOrder.allCases) { Text($0.rawValue) }
                    .transition(.opacity)
            }
        }
    }

    private func list(_ card: QuestionsCardRules.Card, rows: [QuestionsCardRules.Row]) -> some View {
        let total = card.openCount + card.answeredCount
        let onScreen = pile == .open ? card.onScreen : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let onScreen { row(onScreen, onScreen: true) }
                ForEach(rows) { r in row(r, onScreen: false) }
                if rows.isEmpty, onScreen == nil {
                    Text(QuestionsCardRules.emptyText(pile, total: total)).font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Collapse.animation, value: (onScreen?.id ?? "") + rows.map(\.id).joined(separator: ","))
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: A row (Q4.4 to Q4.6)

    private func row(_ r: QuestionsCardRules.Row, onScreen: Bool) -> some View {
        let quiet = pile == .answered
        let open = expanded.contains(r.id)
        return VStack(alignment: .leading, spacing: 5) {
            if onScreen {
                Text(QuestionsCardRules.onScreenLabel.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(0.6).foregroundStyle(Brand.link)
            }
            if editingID == r.id {
                editBox(r)
            } else {
                Text(r.text).font(.system(size: 12.5)).lineLimit(open ? nil : 3).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(quiet ? .secondary : .primary)
                    .contentShape(Rectangle())
                    .onTapGesture { if r.isLong { toggle(r.id) } }
            }
            if r.isLong, editingID != r.id {
                Button(open ? "Show less" : "Show all") { toggle(r.id) }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Brand.link)
            }
            if !r.meta.isEmpty || (r.buttons.isEmpty && !r.menu.isEmpty) {
                // A quiet row has no buttons: its "..." sits at the end of the who-and-when line, not on a line of its own.
                HStack(spacing: 6) {
                    Text(r.meta).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    if r.edited { Text(QuestionsRules.editedMark).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 0)
                    if r.buttons.isEmpty { moreMenu(r) }
                }
            }
            if !r.reply.isEmpty, replyingTo != r.id {
                Text(QuestionsRules.repliedLine(r.reply)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            if replyingTo == r.id { replyBox(r) }
            if !r.buttons.isEmpty { buttons(r) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(onScreen ? Brand.green.opacity(0.14) : Color.primary.opacity(quiet ? 0.03 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(onScreen ? Brand.green : .clear, lineWidth: 1))
        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.98, anchor: .top)), removal: .opacity))
        .accessibilityElement(children: .contain)
    }

    private func buttons(_ r: QuestionsCardRules.Row) -> some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            ForEach(Array(r.buttons.enumerated()), id: \.offset) { _, b in
                if b.prominent {
                    Button(b.title) { press(b, r) }.buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.small)
                } else {
                    Button(b.title) { press(b, r) }.controlSize(.small)
                        .help(b.control == .reply ? QuestionsRules.replyHelp : b.title)
                }
            }
            moreMenu(r)
        }
    }

    @ViewBuilder private func moreMenu(_ r: QuestionsCardRules.Row) -> some View {
        if !r.menu.isEmpty {
            Menu {
                ForEach(Array(r.menu.enumerated()), id: \.offset) { _, b in
                    Button(b.title, role: b.control == .action(.remove) ? .destructive : nil) { press(b, r) }
                }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .controlSize(.small).help("More").accessibilityLabel("More actions")
        }
    }

    /// The row's words as a field (Q1.9): Return saves, Esc cancels, empty is refused and the field stays.
    private func editBox(_ r: QuestionsCardRules.Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ConsoleLineField(placeholder: QuestionsRules.editPlaceholder, text: $editText, onSubmit: {
                switch QuestionsRules.cleanQuestion(editText) {
                case .empty: editNote = QuestionsRules.editEmpty
                case .tooLong: editNote = QuestionsRules.addTooLong
                case .ok(let words):
                    if words != r.text { model.actions.editQuestion(r.id, words) }
                    Collapse.animate { editingID = nil; editNote = nil }
                }
            }, autofocus: true, onCancel: { Collapse.animate { editingID = nil; editNote = nil } })
            .onChange(of: editText) { _, new in
                editNote = nil
                if new.count > QuestionsRules.maxQuestionLength { editText = String(new.prefix(QuestionsRules.maxQuestionLength)) }
            }
            if let note = editNote { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    private func replyBox(_ r: QuestionsCardRules.Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ConsoleLineField(placeholder: QuestionsRules.replyPlaceholder, text: $replyText, onSubmit: {
                model.actions.replyToQuestion(r.id, replyText)
                replyingTo = nil
            }, autofocus: true, onCancel: { replyingTo = nil })
            .onChange(of: replyText) { _, new in
                if new.count > QuestionsRules.maxReplyLength { replyText = String(new.prefix(QuestionsRules.maxReplyLength)) }
            }
            Text(QuestionsRules.replyHelp).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: Buttons

    private func toggle(_ id: String) {
        Collapse.animate { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } }
    }

    private func press(_ b: QuestionsCardRules.Button, _ r: QuestionsCardRules.Row) {
        switch b.control {
        case .edit:
            editText = r.text
            editNote = nil
            if replyingTo == r.id { replyingTo = nil }
            Collapse.animate { editingID = editingID == r.id ? nil : r.id }
        case .reply:
            replyText = r.reply
            if editingID == r.id { editingID = nil }
            Collapse.animate { replyingTo = replyingTo == r.id ? nil : r.id }
        case .action(let action):
            if replyingTo == r.id { replyingTo = nil }
            if action == .remove { undo = QuestionsCardRules.undo(afterDeleting: r.id, in: model.questions, now: Date()) }
            Collapse.animate { model.actions.perform(action, r.id) }
        }
    }

    // MARK: Undo (Q1.2)

    private func undoBar(_ u: QuestionsCardRules.Undo) -> some View {
        HStack(spacing: 8) {
            Text(QuestionsCardRules.deletedText).font(.system(size: 12))
            Spacer(minLength: 0)
            Button(QuestionsCardRules.undoTitle) {
                model.actions.perform(.restore, u.id)
                Collapse.animate { undo = nil }
            }.controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .task(id: u.until) {
            let wait = max(0, u.until.timeIntervalSinceNow)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if !Task.isCancelled { Collapse.animate { if undo == u { undo = nil } } }
        }
    }
}

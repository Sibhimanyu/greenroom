//
//  LabSharedParts.swift
//
//  Small parts more than one place uses: the recording's pill, the note field with its tag list, and a small capsule button.
//
import SwiftUI

/// "● REC 04:12" in a toolbar or the menu bar.
struct LabRecPill: View {
    let ms: Int
    var paused = false
    /// Record was pressed and the take has not begun.
    var starting = false
    /// Inside a toolbar group, which already has its own capsule.
    var plain = false

    var body: some View {
        if plain { content } else { content.background(LabColor.surface, in: Capsule()) }
    }

    private var content: some View {
        HStack(spacing: 7) {
            if starting {
                ProgressView().controlSize(.mini)
                Text("Starting recording\u{2026}").font(.lab(.small, .semibold))
            } else {
                Circle().fill(paused ? LabColor.muted : LabColor.timeDot).frame(width: 9, height: 9)
                Text("\(paused ? "PAUSED" : "REC") \(LabConsoleRules.clock(ms: ms))").font(.lab(.body, .semibold)).monospacedDigit()
                    .foregroundStyle(paused ? LabColor.muted : LabColor.red)
            }
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 6).padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(starting ? "Starting recording" : paused ? "Paused" : "Recording")
        .accessibilityValue(starting ? "" : LabConsoleRules.clock(ms: ms))
    }
}

/// A note stamped at the first key pressed (R26). `device` nil: about the recording ("@2" names a recorded machine).
/// Beside it, the tag menu (`LabTags.swift`): a tag takes the typed words with it, or marks now and takes words after.
struct LabNoteField: View {
    @ObservedObject var fleet: LabControlRoomModel
    let device: String?
    let prompt: String
    /// The grid's selection, which a tag chosen here is about.
    var selection: Set<String> = []
    /// The field's fill: none where it sits inside a sand bar.
    var fill: Color = LabColor.surface
    @State private var draft = ""
    @State private var startedAt: Int?
    @State private var choosing = false
    /// The mark waiting for words.
    @State private var wordsFor: LabMarkReceipt?
    @FocusState private var focused: Bool

    private var scope: LabMarkScope { device.map(LabMarkScope.machine) ?? .grid(selection) }

    var body: some View {
        HStack(spacing: 8) {
            TextField(wordsFor.map { "Add words to \($0.mark.tag == .moment ? "this moment" : $0.mark.name) (optional), then press Return" } ?? prompt, text: $draft)
                .textFieldStyle(.lab(fill: fill))
                .focused($focused)
                .onChange(of: draft) { old, new in
                    if old.isEmpty, !new.isEmpty { startedAt = fleet.noteStart() }
                    if new.isEmpty { startedAt = nil }
                }
                .onSubmit(submit)
                .onChange(of: focused) { _, on in if !on && draft.isEmpty { wordsFor = nil } }
                .onExitCommand { wordsFor = nil; focused = false }
                .unavailable(because: fleet.noteBlockReason)
                .accessibilityLabel("Note")
            tagButton
        }
    }

    private var tagButton: some View {
        let who = fleet.markWho(scope)
        let why = fleet.noteBlockReason ?? (who == nil ? "None of the selected machines is being recorded." : nil)
        return Button { choosing = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "tag").labIcon(11, .semibold)
                Text("Tag")
                Image(systemName: "chevron.up.chevron.down").labIcon(9, .semibold).opacity(0.6)
            }
        }
        .buttonStyle(.labPill(fill == .clear ? .white : .quiet, .small))
        .fixedSize()
        .unavailable(because: why)
        .help(why ?? "Mark this moment (1 to 4, or 0)")
        .accessibilityLabel("Tag this moment")
        .labCardPopover(isPresented: $choosing, name: "Tag", above: true) { LabTagList(who: who ?? "", choose: choose) }
    }

    private func choose(_ tag: LabTag) {
        choosing = false
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let receipt = fleet.mark(tag, scope: scope, text: words, startedAt: words.isEmpty ? nil : startedAt)
        guard receipt != nil else { return }
        if words.isEmpty {
            wordsFor = receipt
            // After the card has closed, or the field cannot take the cursor.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focused = true }
        } else { draft = "" }
    }

    private func submit() {
        if let mark = wordsFor {
            wordsFor = nil
            if draft.trimmingCharacters(in: .whitespaces).isEmpty || fleet.addWords(draft, to: mark) { draft = ""; focused = false; return }
        }
        fleet.submitNote(draft, startedAt: startedAt, device: device)
        if fleet.noteBlockReason == nil { draft = "" }
    }
}

/// A button over a card with no picture: small, readable on the dim surface in light and dark.
struct LabCardButtonLabel: View {
    var title: String?
    var symbol: String?
    var prominent = false

    var body: some View {
        Group {
            if let title { Text(title) } else if let symbol { Image(systemName: symbol) }
        }
        .font(.lab(.caption, .semibold)).lineLimit(1)
        .foregroundStyle(prominent ? LabColor.onAct : LabColor.ink)
        .padding(.horizontal, 14).frame(height: 30)
        .background(prominent ? LabColor.act : LabColor.surface, in: Capsule())
        .contentShape(Capsule())
    }
}

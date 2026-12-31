//
//  RoomEditCards.swift
//  Greenroom Rooms
//
//  The card beside the picture while editing (Tidy up, Picture, the changes, words for the picture) and the
//  Send this part sheet.
//

import SwiftUI

struct RoomEditCardView: View {
    let state: RoomEditState
    let actions: RoomEditActions

    var body: some View {
        Group {
            switch state.card {
            case .words: RoomEditWordsView(input: state.wordsInput, actions: actions).equatable()
            case .tidy(let tidy): page("Tidy up", tidyLine(tidy)) { tidyRows(tidy) }
            case .picture(let card): page("Picture", card.line) { pictureRows(card) }
            case .changes: page(state.changeCount, "Your recording itself is never changed.") { changeRows }
            case .text(let typed): page("Text", "It shows where the playhead is. Drag it on the picture.") { textRows(typed) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
    }

    /// The side panel, as everywhere. Escape is the page\u{2019}s: it lets go of a choice before it closes a card.
    private func page<Content: View>(_ title: String, _ line: String, @ViewBuilder _ content: () -> Content) -> some View {
        RoomSidePanel(title: title, escapes: false, onClose: actions.closeCard) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(line).font(.rooms(.body)).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 18)
                    content()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(6)
            .background(Brand.paper, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Tidy up

    private func tidyLine(_ tidy: RoomEditTidy) -> String {
        tidy.found.isEmpty ? "Nothing to tidy. No long quiet parts, ums or repeats were found."
            : "\(RoomEditRules.clock(state.kept)) becomes \(RoomEditRules.clock(tidy.after)). Untick anything you want to keep."
    }

    @ViewBuilder private func tidyRows(_ tidy: RoomEditTidy) -> some View {
        if !tidy.found.isEmpty {
            box {
                ForEach(tidy.found) { found in
                    let on = tidy.ticked.contains(found.kind)
                    HStack(spacing: 13) {
                        Button { actions.tickTidy(found.kind) } label: {
                            RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous)
                                .fill(on ? Brand.act : Brand.quietDeep)
                                .frame(width: 28, height: 28)
                                .overlay {
                                    if on {
                                        RoomsIcon(RoomsSymbol.check, small: true).foregroundStyle(Brand.onAct)
                                    } else {
                                        RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous)
                                            .strokeBorder(Brand.controlLine, lineWidth: 1)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(found.title)")
                        .accessibilityValue(on ? "ticked" : "not ticked")
                        Button { actions.hearTidy(found.kind) } label: {
                            // One gap, not two: the card is narrow and the line under the name was cut.
                            HStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(found.title).font(.rooms(.body, .semibold))
                                    Text(found.detail).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(2)
                                }
                                Spacer(minLength: RoomsSpace.x2)
                                Text(RoomEditRules.clock(found.saves)).font(.rooms(.small))
                                    .foregroundStyle(Brand.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Plays these parts")
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 56)
                }
            }
        }
        let saves = tidy.found.filter { tidy.ticked.contains($0.kind) }.flatMap(\.ranges)
        if !tidy.found.isEmpty {
            MainButton("Remove \(RoomEditRules.clock(max(0, state.kept - tidy.after)))", fillsWidth: true,
                       action: actions.applyTidy)
                .shown(!saves.isEmpty)
                .padding(.top, RoomsSpace.x4)
        }
        if !tidy.found.isEmpty {
            QuietButton("Cancel", fillsWidth: true, action: actions.closeCard).padding(.top, RoomsSpace.x2)
        }
    }

    // MARK: Picture

    @ViewBuilder private func pictureRows(_ card: RoomEditPictureCard) -> some View {
        if let why = card.unavailable {
            Text(why).font(.rooms(.body)).fixedSize(horizontal: false, vertical: true)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                ForEach(card.offered, id: \.self) { choice in
                    Button { actions.choosePicture(choice) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            RoomEditLayoutDrawing(boxes: choice.boxes(card.cast))
                                .frame(height: 74)
                                .overlay(RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous)
                                    .strokeBorder(Brand.act, lineWidth: choice == card.chosen ? 3 : 0)
                                    .padding(-4))
                            Text(choice.title(card.cast)).font(.rooms(.small, .semibold)).lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.title(card.cast))
                    .accessibilityAddTraits(choice == card.chosen ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(4)
            box { SwitchRow(title: "Use it for the whole recording", isOn: card.wholeRecording,
                            action: actions.toggleWholePicture).padding(.horizontal, 14).frame(minHeight: 52) }
                .padding(.top, RoomsSpace.x4)
        }
    }

    // MARK: Changes

    @ViewBuilder private var changeRows: some View {
        if !state.changes.isEmpty {
            box {
                ForEach(state.changes) { row in
                    HStack(spacing: RoomsSpace.x3) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title).font(.rooms(.body, .semibold)).lineLimit(2)
                            if !row.detail.isEmpty {
                                Text(row.detail).font(.rooms(.small)).foregroundStyle(Brand.muted)
                            }
                        }
                        Spacer(minLength: 0)
                        if state.canChange {
                            RoomsLinkButton("Take back") { actions.takeBack(row.id) }
                                .accessibilityLabel("Take back \(row.title)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 56)
                }
            }
            // Not for the hidden chat alone: that is only taken back by its own row.
            if state.canChange && state.changes.contains(where: { $0.id != RoomEditState.hiddenRow }) {
                QuietButton("Take back everything", fillsWidth: true, action: actions.takeBackEverything)
                    .padding(.top, 14)
            }
        }
    }

    // MARK: Text

    @ViewBuilder private func textRows(_ typed: String) -> some View {
        RoomEditField(label: "Words for the picture", value: typed, changed: actions.typeText, submit: actions.addText)
        MainButton("Add", fillsWidth: true, action: actions.addText)
            .shown(!typed.trimmingCharacters(in: .whitespaces).isEmpty)
            .padding(.top, RoomsSpace.x4)
        QuietButton("Cancel", fillsWidth: true, action: actions.closeCard).padding(.top, RoomsSpace.x2)
    }
}

/// A field on the card, in the rooms shape.
struct RoomEditField: View {
    let label: String
    let value: String
    var fill = Brand.paper
    let changed: (String) -> Void
    var submit: () -> Void = {}

    var body: some View {
        TextField(label, text: Binding(get: { value }, set: changed))
            .textFieldStyle(.plain)
            .font(.rooms(.heading))
            .padding(.horizontal, 18)
            .frame(height: 56)
            .background(fill, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
            .onSubmit(submit)
            .accessibilityLabel(label)
    }
}

/// A layout drawn small: where each one would sit.
struct RoomEditLayoutDrawing: View {
    let boxes: [RoomEditBox]

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Brand.ink2))
            for box in boxes {
                let rect = CGRect(x: box.x * size.width, y: box.y * size.height,
                                  width: box.width * size.width, height: box.height * size.height).insetBy(dx: 0.5, dy: 0.5)
                let fill: Color = box.who == "you" ? Brand.terracotta
                    : (box.who == "screen" || box.who == "share" ? Brand.paper : Brand.sage)
                context.fill(Path(rect), with: .color(fill))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.smallTile + 4, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Send this part

struct RoomEditSendCard: View {
    let part: RoomEditSendPart
    let actions: RoomEditActions

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                Text("Send this part").roomsHeading(.page).accessibilityAddTraits(.isHeader)
                Text("\(Int(part.seconds.rounded())) seconds. It becomes a new recording.")
                    .font(.rooms(.body)).foregroundStyle(Brand.ink2)
                RoomEditField(label: "Name", value: part.name, fill: Brand.quiet, changed: actions.sendName,
                              submit: actions.sendLink)
                VStack(spacing: 0) {
                    if part.wordsUnavailable == nil {
                        SwitchRow(title: "Show the words on the picture", isOn: part.words, action: actions.toggleSendWords)
                            .padding(.horizontal, 14).frame(minHeight: 52)
                    }
                    SwitchRow(title: "Tall, for phones", isOn: part.tall, action: actions.toggleSendTall)
                        .padding(.horizontal, 14).frame(minHeight: 52)
                }
                .padding(6)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                if let busy = part.busy {
                    Text(busy).font(.rooms(.body))
                }
                HStack(spacing: RoomsSpace.x2) {
                    // While one is being made the line above says so, and neither can be pressed.
                    MainButton("Send", action: actions.sendLink).shown(part.busy == nil)
                    QuietButton("Save a copy", action: actions.sendFile).shown(part.busy == nil)
                    QuietButton("Cancel", action: actions.cancelSend)
                }
                .padding(.top, RoomsSpace.x2)
            }
            .padding(RoomsSpace.x8)
            .frame(width: 430, alignment: .leading)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

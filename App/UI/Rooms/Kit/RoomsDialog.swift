//
//  RoomsDialog.swift
//  Greenroom Rooms
//
//  The one rooms dialog: a white card and its question (`RoomPrompt`). Escape takes the way out; Return never
//  presses a red one. `RoomsDialogs.swift` puts it on screen in place of a macOS alert.
//  While one is up, what is under it takes `.roomsBehind`.
//

import SwiftUI

/// The one place a question\u{2019}s button gets its colour: from what the press does.
struct RoomPressButton: View {
    let press: RoomPress
    var size: RoomsButtonSize = .regular
    var fillsWidth = false
    var spoken: String? = nil
    let action: () -> Void

    init(_ press: RoomPress, size: RoomsButtonSize = .regular, fillsWidth: Bool = false, spoken: String? = nil,
         action: @escaping () -> Void) {
        self.press = press
        self.size = size
        self.fillsWidth = fillsWidth
        self.spoken = spoken
        self.action = action
    }

    var body: some View {
        if press.kind == .main || press.kind == .destructive {
            MainButton(press.words, size: size, destructive: press.kind == .destructive, fillsWidth: fillsWidth,
                       spoken: spoken, action: action)
        } else {
            QuietButton(press.words, size: size, fillsWidth: fillsWidth, spoken: spoken, action: action)
        }
    }
}

/// A question\u{2019}s presses, in the one order. `press` is given each one\u{2019}s place in `prompt.presses`.
struct RoomPromptButtons: View {
    let prompt: RoomPrompt
    var size: RoomsButtonSize = .regular
    var fillsWidth = false
    var spoken: (RoomPress) -> String? = { _ in nil }
    let press: (Int) -> Void

    var body: some View {
        ForEach(prompt.order, id: \.self) { index in
            RoomPressButton(prompt.presses[index], size: size, fillsWidth: fillsWidth,
                            spoken: spoken(prompt.presses[index])) { press(index) }
        }
    }
}

struct RoomsDialogCard: View {
    static let width: CGFloat = 430
    /// Three presses get the room to stand side by side.
    static let wideWidth: CGFloat = 580

    let prompt: RoomPrompt
    var field: Binding<String>? = nil
    /// What VoiceOver calls the field; the title when it has no name of its own.
    var fieldName: String? = nil
    /// A macOS alert\u{2019}s own key equivalents, press by press.
    var keys: [String]? = nil
    /// Between the words and the buttons, such as a list of keys.
    var content: AnyView? = nil
    let pick: (Int) -> Void

    @FocusState private var typing: Bool
    @AccessibilityFocusState private var spoken: Bool

    init(_ prompt: RoomPrompt, field: Binding<String>? = nil, fieldName: String? = nil, keys: [String]? = nil,
         content: AnyView? = nil, pick: @escaping (Int) -> Void) {
        self.prompt = prompt
        self.field = field
        self.fieldName = fieldName
        self.keys = keys
        self.content = content
        self.pick = pick
    }

    private var returns: Int? { prompt.returns(keys: keys) }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(prompt.title).roomsHeading(.page).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($spoken)
            if !prompt.text.isEmpty {
                Text(prompt.text).font(.rooms(.body)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if let field {
                TextField("", text: field).textFieldStyle(.plain).font(.rooms(.body))
                    .padding(.horizontal, 14).frame(height: 40)
                    .background(Brand.quiet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .focused($typing)
                    .accessibilityLabel(fieldName ?? prompt.title)
                    .onSubmit { if let returns { pick(returns) } }
            }
            if let content { content }
            // Side by side as drawn; one under another when the words are too long for that.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RoomsSpace.x2) { choices(fillsWidth: false) }.fixedSize()
                VStack(spacing: RoomsSpace.x2) { choices(fillsWidth: true) }
            }
            .padding(.top, RoomsSpace.x2)
        }
        .padding(32)
        .frame(width: prompt.presses.count > 2 ? Self.wideWidth : Self.width, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .foregroundStyle(Brand.ink)
        .background {
            if let escape = prompt.escape {
                Button("") { pick(escape) }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            // A turn later, when the card has its window: the field takes typing, VoiceOver starts at the question.
            DispatchQueue.main.async { if field != nil { typing = true } else { spoken = true } }
        }
    }

    private func choices(fillsWidth: Bool) -> some View {
        ForEach(prompt.order, id: \.self) { index in
            RoomPressButton(prompt.presses[index], fillsWidth: fillsWidth) { pick(index) }
                .keyboardShortcut(index == returns ? KeyboardShortcut.defaultAction : nil)
        }
    }
}

extension View {
    /// This is a question or a sheet over the page: counted while it is on the screen (`RoomAskingNow`).
    func roomsAsks() -> some View { modifier(RoomsAsks()) }
}

private struct RoomsAsks: ViewModifier {
    /// Off under `roomsBehind`: a question on a page that stepped aside is not counted.
    @Environment(\.isEnabled) private var enabled
    @State private var counted = false

    func body(content: Content) -> some View {
        content
            .onAppear { count(enabled) }
            .onChange(of: enabled) { _, now in count(now) }
            .onDisappear { count(false) }
    }

    private func count(_ on: Bool) {
        guard on != counted else { return }
        counted = on
        RoomAskingNow.up += on ? 1 : -1
    }
}

/// The dialog over the page: dimmed, the card in the middle.
struct RoomsDialog: View {
    let prompt: RoomPrompt
    var content: AnyView? = nil
    let pick: (Int) -> Void

    init(_ prompt: RoomPrompt, content: AnyView? = nil, pick: @escaping (Int) -> Void) {
        self.prompt = prompt
        self.content = content
        self.pick = pick
    }

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            RoomsDialogCard(prompt, content: content, pick: pick)
                .compositingGroup()
                .shadow(color: Brand.shadow, radius: 24, y: 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsAsks()
    }
}

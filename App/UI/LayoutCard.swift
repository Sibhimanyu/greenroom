//
//  LayoutCard.swift
//  Greenroom
//
//  One card in a strip of cards: a thumbnail over a name. Settings > Workspaces uses it for each workspace;
//  Settings > Studio > Shots (the shot editor, studio-recording R33) uses the same card for each shot.
//
import SwiftUI

// MARK: - Cards and chips

/// One layout in the strip: a thumbnail at the display's shape over its name.
/// Clicking selects it AND makes it the Start layout; double-clicking the name
/// renames it.
let layoutCardWidth: CGFloat = 112

/// The card thumbnails' height at a display's shape. Shared with onboarding.
func layoutThumbHeight(for mainSize: CGSize) -> CGFloat {
    min(max(layoutCardWidth / max(mainSize.width / max(mainSize.height, 1), 1.2), 44), 84)
}

struct LayoutCard<Thumbnail: View>: View {
    let title: String
    let selected: Bool
    let isRenaming: Bool
    @Binding var draft: String
    let select: () -> Void
    let beginRename: (() -> Void)?
    let commitRename: () -> Void
    let cancelRename: () -> Void
    @ViewBuilder let thumbnail: () -> Thumbnail
    /// What a selected card announces to VoiceOver (workspaces: the Start workspace; shots: the shot being edited).
    var selectedValue = "Start workspace"
    /// A small line under the name (the shot editor's "Live on the recording"); nil draws none, and `reserveCaption`
    /// keeps the room so a strip of cards stays level.
    var caption: String?
    var reserveCaption = false
    /// Studio scenes (R41.3): the colour of the caption (nil: `Brand.link`), a number key badge on the picture, and whether
    /// the picture is dimmed (a scene that needs something you do not have right now). Workspaces use none of these.
    var captionColor: Color?
    var keyBadge: Int?
    var dimmed = false
    @FocusState private var fieldFocused: Bool

    init(title: String, selected: Bool, isRenaming: Bool, draft: Binding<String>,
         select: @escaping () -> Void, beginRename: (() -> Void)?,
         commitRename: @escaping () -> Void, cancelRename: @escaping () -> Void,
         selectedValue: String = "Start workspace", caption: String? = nil, reserveCaption: Bool = false,
         captionColor: Color? = nil, keyBadge: Int? = nil, dimmed: Bool = false,
         @ViewBuilder thumbnail: @escaping () -> Thumbnail) {
        self.captionColor = captionColor
        self.keyBadge = keyBadge
        self.dimmed = dimmed
        self.selectedValue = selectedValue
        self.caption = caption
        self.reserveCaption = reserveCaption
        self.title = title
        self.selected = selected
        self.isRenaming = isRenaming
        self._draft = draft
        self.select = select
        self.beginRename = beginRename
        self.commitRename = commitRename
        self.cancelRename = cancelRename
        self.thumbnail = thumbnail
    }

    var body: some View {
        Button(action: select) {
        VStack(spacing: 6) {
            thumbnail()
                .frame(width: layoutCardWidth)
                .opacity(dimmed ? 0.55 : 1)
                .overlay(alignment: .topLeading) { if let keyBadge { KeyBadge(number: keyBadge).padding(3) } }
            if isRenaming {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .focused($fieldFocused)
                    .frame(width: layoutCardWidth, height: 34, alignment: .top)
                    .onSubmit(commitRename)
                    .onExitCommand(perform: cancelRename)
                    .onAppear { fieldFocused = true }
                    .onChange(of: fieldFocused) { _, now in if !now { commitRename() } }
            } else {
                Text(title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: layoutCardWidth, height: 34, alignment: .top)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { beginRename?() })
            }
            if caption != nil || reserveCaption {
                Text(caption ?? " ")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(captionColor ?? Brand.link)
                    .lineLimit(1)
                    .frame(width: layoutCardWidth)
            }
        }
        .padding(6)
        }
        .greenroomTile(role: .choice(selected: selected))
        .help(beginRename == nil ? title : "\(title)\nDouble-click the name to rename.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keyBadge.map { "\(title), key \($0)" } ?? title)
        .accessibilityValue(selected ? selectedValue : (caption ?? ""))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
    }
}


/// A number key on a scene's picture (studio-recording R41.3): a small dark key cap, white digit.
struct KeyBadge: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(.white)
            .frame(width: 16, height: 16)
            .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

//
//  LayoutEditorRules.swift
//  Greenroom
//
//  Pure rules of the Workspaces editor's chrome (Direction A): which menu holds
//  which action, what the inspector shows for a selection, the "Add a window"
//  button on each display, and whether the ghost "+ Second display" canvas is there.
//  The views only draw what this says, so the rules are tested without a window.
//  A workspace only tiles windows (layouts-builder R50): no camera, no share.
//
import Foundation

enum LayoutEditorRules {

    // MARK: The layout's ⋯ menu

    enum LayoutAction: Hashable {
        case rename, duplicate, restoreOriginal, delete
    }

    /// The ⋯ menu beside the layout name. Restore original only for a built-in
    /// layout that can be restored (`LayoutLibrary.canRestore`); Delete is last, and absent for
    /// Leave my windows alone (`LayoutLibrary.canDelete`: there is always one active layout).
    static func layoutMenu(isBuiltIn: Bool, canRestore: Bool, canDelete: Bool = true) -> [LayoutAction] {
        var items: [LayoutAction] = [.rename, .duplicate]
        if isBuiltIn && canRestore { items.append(.restoreOriginal) }
        if canDelete { items.append(.delete) }
        return items
    }

    // MARK: The second display

    /// R29.3: the dashed strip (120 to 140pt) at the main canvas's right edge that adds a second display. Only while
    /// the layout has no second arrangement.
    static func showsAddSecondStrip(hasSecondDisplay: Bool) -> Bool { !hasSecondDisplay }

    static let addSecondTooltip = "Add a second display"
    /// R30.1: the row in the SECOND menu.
    static let removeSecondTitle = "Remove second display"

    // MARK: Any number of displays (R51)

    /// The words for one display's canvas, from the number of displays the workspace has arrangements for:
    /// "Main", "Second" (when there are two), else "Display 3", "Display 4"...
    static func slotName(_ slot: LayoutSlot, displayCount: Int) -> String {
        switch slot {
        case .main: return "Main"
        case .extra(let i): return displayCount == 2 ? "Second" : "Display \(i + 2)"
        }
    }

    /// "Main display", "Second display", "Display 3": the canvas's own title and spoken name.
    static func canvasTitle(_ slot: LayoutSlot, displayCount: Int) -> String {
        switch slot {
        case .main: return "Main display"
        case .extra(let i): return displayCount == 2 ? "Second display" : "Display \(i + 2)"
        }
    }

    /// "Add a display" after the last canvas: up to `LayoutTemplate.maxDisplays` (three, owner 2026-12-13), whatever
    /// is connected now (a display that is not connected says "Not connected" on its canvas). `arrangements` counts main.
    static func canAddDisplay(arrangements: Int, connected: Int) -> Bool {
        arrangements < LayoutTemplate.maxDisplays
    }
    /// The strip is drawn only while a display can be added (never a dimmed button at the limit). Leave my windows
    /// alone always shows it: it makes a new workspace and adds there.
    static func showsAddDisplay(arrangements: Int, movesWindows: Bool) -> Bool {
        !movesWindows || arrangements < LayoutTemplate.maxDisplays
    }
    /// R52: the room kept at the row's end for the "Add a display" strip (its width plus a small gap); none when the
    /// strip is not drawn, so the last canvas never takes the strip's room and grows taller than the others.
    static func stripReserve(arrangements: Int, movesWindows: Bool, stripWidth: CGFloat) -> CGFloat {
        showsAddDisplay(arrangements: arrangements, movesWindows: movesWindows) ? stripWidth + 6 : 0
    }
    static let addDisplayTitle = "Add a display"
    static func addDisplayTooltip(canAdd: Bool, connected: Int) -> String {
        canAdd ? "Add another display to this workspace" : "A workspace has at most three displays."
    }
    static let notConnectedNote = "Not connected"
    static func removeDisplayTitle(_ slot: LayoutSlot, displayCount: Int) -> String {
        "Remove \(canvasTitle(slot, displayCount: displayCount).lowercased())"
    }
    static func removeDisplayNeedsConfirmation(pieceCount: Int) -> Bool { pieceCount > 0 }

    /// Which canvas an Option-arrow or "Move to" goes to: the neighbour `step` canvases along, nil past an end.
    static func neighbour(of slot: LayoutSlot, step: Int, in slots: [LayoutSlot]) -> LayoutSlot? {
        guard let at = slots.firstIndex(of: slot) else { return nil }
        let to = at + step
        return slots.indices.contains(to) ? slots[to] : nil
    }
    /// R29.3: the strip's width, 120 to 140pt, about 18% of the panel, so at 760pt the main canvas stays
    /// clearly the larger.
    static func stripWidth(panelWidth: CGFloat) -> CGFloat { min(max(panelWidth * 0.18, 120), 140) }
    /// R51: with three canvases or more the strip narrows to a slim one (glyph and its title only), so the
    /// canvases keep their room.
    static func stripWidth(panelWidth: CGFloat, canvases: Int) -> CGFloat {
        canvases >= 3 ? 76 : stripWidth(panelWidth: panelWidth)
    }
    /// The strip's explanatory line fits only at the full width.
    static func stripShowsDetail(width: CGFloat) -> Bool { width >= 110 }
    /// The strip's two lines of words, centred under its + (R29.3).
    static let stripTitle = "Second display"
    static let stripDetail = "For an audience screen or another monitor"

    /// R30.2: an empty second display goes without asking.
    static func removeSecondNeedsConfirmation(secondPieceCount: Int) -> Bool { secondPieceCount > 0 }

    struct CanvasWidths: Equatable { var main: CGFloat; var second: CGFloat }

    /// R51: the panel's width shared by any number of canvases, in order (main first). `aspects` are each
    /// display's width over height; every canvas gets the same picture height, so the widths plus the gaps
    /// fill the panel and each keeps its own display's shape. With a canvas of 150pt or less per display the
    /// caller scrolls sideways instead (`minimumPicture`).
    static func canvasWidths(panelWidth: CGFloat, gap: CGFloat, aspects: [CGFloat], inset: CGFloat = 0) -> [CGFloat] {
        let a = aspects.map { max($0, 0.1) }
        let n = CGFloat(a.count)
        let picture = max(panelWidth - gap * max(n - 1, 0) - 2 * inset * n, 0) / max(a.reduce(0, +), 0.1)
        return a.map { picture * $0 + 2 * inset }
    }

    /// R29.4: how the panel's width is shared by two canvases (a layout with a second arrangement; one canvas
    /// simply fills the panel). `*Aspect` is width over height of that display. Both canvases get the same
    /// height, so the two widths plus the gap fill the panel exactly and each keeps its own display's shape.
    /// `inset` is the padding around each drawn display.
    static func canvasWidths(panelWidth: CGFloat, gap: CGFloat, mainAspect: CGFloat, secondAspect: CGFloat,
                             inset: CGFloat = 0) -> CanvasWidths {
        // `inset` is the padding on each side of the drawn display (the bezel): the pictures, not the
        // frames around them, get one height.
        let a1 = max(mainAspect, 0.1), a2 = max(secondAspect, 0.1)
        let picture = max(panelWidth - gap - 4 * inset, 0) / (a1 + a2)
        return CanvasWidths(main: picture * a1 + 2 * inset, second: picture * a2 + 2 * inset)
    }

    struct CanvasRow: Equatable { var widths: [CGFloat]; var scrolls: Bool }

    /// R51: the canvases' widths in one row, main first. `reserve` is room kept at the row's right end for
    /// the "Add a display" strip (it belongs to the last canvas's frame). With so many displays that the
    /// smallest canvas would be under `minimum`, every canvas grows until the smallest is `minimum` and
    /// the row scrolls sideways (`scrolls`), so a canvas is never too small to use.
    static func canvasRow(panelWidth: CGFloat, gap: CGFloat, aspects: [CGFloat], inset: CGFloat = 0,
                          reserve: CGFloat = 0, minimum: CGFloat = 170) -> CanvasRow {
        var widths = canvasWidths(panelWidth: panelWidth - reserve, gap: gap, aspects: aspects, inset: inset)
        var scrolls = false
        if let smallest = widths.min(), aspects.count > 1, smallest < minimum {
            let k = (minimum - 2 * inset) / max(smallest - 2 * inset, 1)
            widths = widths.map { ($0 - 2 * inset) * k + 2 * inset }
            scrolls = true
        }
        if !widths.isEmpty { widths[widths.count - 1] += reserve }
        return CanvasRow(widths: widths, scrolls: scrolls)
    }

    enum SecondChoice: Hashable {
        case automatic
        case display(String)
        /// A saved display that is unplugged stays visible and valid.
        case savedNotConnected(String)
    }

    /// The "Second ▾" menu on the second canvas's header: the display picker
    /// (Automatic, each connected non-main display, the saved one if it is
    /// away). "Remove second display" (`removeSecondTitle`) is a row the view adds under it.
    static func secondMenu(connectedNonMainIDs: [String], savedUUID: String) -> [SecondChoice] {
        var items: [SecondChoice] = [.automatic] + connectedNonMainIDs.map { SecondChoice.display($0) }
        if !savedUUID.isEmpty, !connectedNonMainIDs.contains(savedUUID) {
            items.append(.savedNotConnected(savedUUID))
        }
        return items
    }

    /// The caption under the cards only while no editor is open (None).
    static func captionUnderCards(hasActiveLayout: Bool) -> Bool { !hasActiveLayout }

    // MARK: Right-click on a piece

    enum PieceAction: Hashable {
        case moveToDisplay(LayoutSlot)
        case showOnMyScreen, hideOnMyScreen
        case remove
    }

    /// The rows of a piece's right-click menu, in order. A switch the rule has settled
    /// (the Chat is always on your screen) is not offered. There is no "hide from everyone" row: a
    /// workspace says nothing about what the meeting sees. Remove is always last.
    static func pieceMenu(piece: LayoutPiece, slot: LayoutSlot, otherSlots: [LayoutSlot]) -> [PieceAction] {
        var items: [PieceAction] = otherSlots.filter { $0 != slot }.map { .moveToDisplay($0) }
        let mine = Visibility.onMyScreen(piece: piece)
        if !mine.isFixed { items.append(mine.isOn ? .hideOnMyScreen : .showOnMyScreen) }
        items.append(.remove)
        return items
    }

    // MARK: A Meeting window that fills its display

    /// The piece after a hand edit puts it at `rect`. A Meeting window that fills its display is
    /// then an ordinary piece at that rect (`fillsDisplay` off); a rect that did not change
    /// leaves it as it was. One change, so undo restores the rect and the fill together.
    static func adjusting(_ piece: LayoutPiece, to rect: UnitRect) -> LayoutPiece {
        guard rect != piece.rect else { return piece }
        var p = piece
        p.rect = rect
        if case let .meeting(true, hidden) = p.kind { p.kind = .meeting(fillsDisplay: false, startsHidden: hidden) }
        return p
    }

    /// The "Fill this display" switch. On takes the whole display; off keeps the rect it has.
    static func settingFill(_ piece: LayoutPiece, on: Bool) -> LayoutPiece {
        guard case let .meeting(_, hidden) = piece.kind else { return piece }
        var p = piece
        p.kind = .meeting(fillsDisplay: on, startsHidden: hidden)
        if on { p.rect = .full }
        return p
    }

    /// The switch's hint. The people gallery follows a filled display, so say what off does.
    static func fillHint(othersOnDisplay: Bool) -> String {
        othersOnDisplay
            ? "Remove the other pieces on this display first."
            : "The whole display shows the meeting and the people in it. Off, this is an ordinary piece and the people gallery no longer opens on this display."
    }

    // MARK: After an undo or redo

    /// The editor's own state: which canvas is active, what is selected.
    struct EditorState: Equatable {
        var activeSlot: LayoutSlot
        var selection: UUID?
    }

    /// The editor state made true to the library: an undo or redo can add or remove the
    /// second display or a piece, and the state must not point at what is no longer there.
    static func reconciled(_ state: EditorState, in template: LayoutTemplate?) -> EditorState {
        var next = state
        guard let template else { return EditorState(activeSlot: .main, selection: nil) }
        if !template.slots.contains(next.activeSlot) { next.activeSlot = .main }
        if let id = state.selection, !template.placedPieces.contains(where: { $0.piece.id == id }) {
            next.selection = nil
        }
        return next
    }

    // MARK: What VoiceOver says

    /// "Chat, 3 of 12 columns"; a piece that starts hidden also says so.
    static func spokenPiece(name: String, columns: Int, onMyScreen: Bool) -> String {
        var words = "\(name), \(columns) of \(LayoutGeometry.divisions) columns"
        if !onMyScreen { words += ", " + VisibilitySymbol.startsHidden.words }
        return words
    }

    /// What dragging the camera in Home's preview does, said from the camera state (never a fixed "moves for everyone").
    static func cameraMoveNote(everyoneSees: Bool, onMyScreen: Bool) -> String {
        switch (everyoneSees, onMyScreen) {
        case (true, true): return "It moves for everyone."
        case (true, false): return "It moves for everyone, but is hidden on your screen."
        case (false, true): return "Only you see it, so it does not move for everyone."
        case (false, false): return "The camera is off, so nobody sees it."
        }
    }

    /// VoiceOver's "Starts hidden on my screen": only where the eye is a switch, the same filter as the right-click menu.
    static func offersMyScreenAction(piece: LayoutPiece) -> Bool {
        !Visibility.onMyScreen(piece: piece).isFixed
    }

    /// "Main display", "Second display": the canvas's spoken name.
    static func spokenCanvas(name: String) -> String { name }

    // MARK: "Add a window" (layouts-builder R50.7)

    /// The labelled button under each display's canvas. The old tiny "+" in the header read as adding a screen,
    /// or went unseen.
    static let addWindowTitle = "Add a window"
    /// Its tooltip; the Add panel it opens is unchanged.
    static let addWindowHelp = "Add an app or the meeting window to this display"
    /// Its spoken name, so a screen reader hears which display it acts on.
    static func addWindowSpoken(slot: LayoutSlot, displayCount: Int = 2) -> String {
        "\(addWindowTitle) to the \(canvasTitle(slot, displayCount: displayCount).lowercased())"
    }
    /// What an empty canvas says; it points at the button, which sits right under it.
    static let emptyCanvasText = "Drag a window here, or use Add a window below"
    static let leaveAloneCanvasText = "Your windows stay where they are"

    /// The words on a menu row. Another app's eye means where it opens.
    static func title(for action: PieceAction, isApp: Bool, displayCount: Int = 2) -> String {
        switch action {
        case let .moveToDisplay(slot): return "Move to \(canvasTitle(slot, displayCount: displayCount).lowercased())"
        case .showOnMyScreen: return isApp ? "Open on my screen" : "Starts on my screen"
        case .hideOnMyScreen: return isApp ? "Open minimised" : "Starts hidden on my screen"
        case .remove: return "Remove"
        }
    }

    // MARK: Keys, as help text

    /// What the old hint row said, now the canvas's tooltip.
    static func keyboardHelp(twoDisplays: Bool) -> String {
        "Select a piece, then arrows move it, \u{21E7}-arrows resize it, \u{232B} removes it"
            + (twoDisplays ? ", \u{2325}\u{2190} \u{2325}\u{2192} sends it to the display beside it." : ".")
    }

    // MARK: Controls at rest (for the count in the plan)

    /// Show on screen needs something to show.
    static func canShowOnScreen(pieceCount: Int) -> Bool { pieceCount > 0 }

    /// Apply now only while a meeting runs another layout.
    static func offersApplyNow(liveLayoutID: UUID?, templateID: UUID) -> Bool {
        liveLayoutID != nil && liveLayoutID != templateID
    }
}

// MARK: - The card strip (R39.1, R41, R42)

/// Pure rules of the layout cards strip in Settings > Layouts.
enum LayoutStripRules {
    enum Item: Equatable { case layout(UUID), newLayout }

    /// R39.1: every layout in its order, then the New layout card, always last.
    static func items(for library: LayoutLibrary) -> [Item] {
        library.templates.map { .layout($0.id) } + [.newLayout]
    }

    struct Fades: Equatable { var leading: Bool; var trailing: Bool }

    /// R42.1: a fade at an edge only when more is scrolled out that way. `offset` is how far the content
    /// has moved left (0 at rest).
    static func fades(offset: CGFloat, content: CGFloat, viewport: CGFloat) -> Fades {
        Fades(leading: offset > 1, trailing: content - viewport - offset > 1)
    }
}

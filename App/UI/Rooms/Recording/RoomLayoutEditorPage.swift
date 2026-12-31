//
//  RoomLayoutEditorPage.swift
//  Greenroom Rooms
//
//  The layout editor, a page of its own in the room's window: Cancel, the name, Undo, Redo, Save; the canvas; and
//  two rows under it: the layout's parts by name with "Add", always there; then the chosen part's shape, order and
//  Remove. It changes a draft only: the recording and the room's view stay as they are until Save.
//

import AppKit
import ImageIO
import SwiftUI

struct RoomLayoutEditorPage: View {
    @ObservedObject var editor: RoomLayoutEditorModel
    let actions: RoomActions
    /// The open room is this one: its engine draws the draft, and its presses keep it.
    var live: (() -> AnyView)? = nil
    let close: () -> Void

    @State private var window = RoomsWindowBox()
    @State private var keys: Any?
    @State private var glide = RoomLayoutGlide()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var typing: Bool

    private var editing: RoomLayoutEditing { editor.editing }
    private var own: RoomOwnActions {
        // For a room not made yet, nothing is drawn or written, in the open room either.
        if editor.request.keep != nil { return RoomOwnActions() }
        return live != nil || !editor.request.fromSettings ? actions.own : actions.setup.own
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: RoomsSpace.x3) {
                RoomLayoutCanvas(editor: editor, live: live, pressed: { typing = false })
                VStack(spacing: RoomsSpace.x2) {
                    partsRow
                    optionsRow
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(RoomsSpace.x4)
            // A press beside everything lets go of the part. Darker than the picture, so where that ends is seen.
            .background(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous).fill(Brand.quietDeep)
                .onTapGesture(perform: letGo))
            .environment(\.roomsOnCard, true)
            .padding(EdgeInsets(top: 0, leading: RoomsSpace.x4, bottom: RoomsSpace.x4, trailing: RoomsSpace.x4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.ground.onTapGesture(perform: letGo))
        .overlay {
            if editor.asking {
                RoomsDialog(RoomAskFirst.discardLayout(editing.draft.name).prompt) { pick in
                    editor.asking = false
                    // The first press is the one that discards.
                    if pick == 0 { close() }
                }
            }
        }
        .background(RoomsWindowReader(box: window))
        .onAppear {
            readShapes()
            draw(editing.draft)
            listen()
            // The window would else start in the name field, and the keys would be its own.
            DispatchQueue.main.async { window.window?.makeFirstResponder(nil) }
        }
        .onChange(of: typing) { _, on in
            if on { editor.editing.beginNaming() } else { editor.editing.endNaming() }
        }
        // While "Tidy up" moves the parts, the glide draws them on the way.
        .onChange(of: editing.draft) { _, draft in
            if glide.target != draft.parts {
                glide.stop()
                draw(draft)
            }
        }
        // A camera or a share that changes shape is followed; the layout keeps what it has.
        .task {
            while !Task.isCancelled {
                editor.refresh()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        // Closing the room says that this is lost. Not cleared as the page steps aside: the door keeps the draft.
        .onChange(of: editing.changed, initial: true) { _, on in actions.unsaved(editor.request.unsavedPlace, on) }
        .onDisappear {
            glide.stop()
            own.draft(nil)
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(editor.request.forAudience ? RoomAudienceLayouts.title : "Layout editor")
    }

    /// The room\u{2019}s own pictures and this display, for what nothing live says.
    private func readShapes() {
        for picture in editor.request.pictures {
            guard let source = CGImageSourceCreateWithURL(picture.url as CFURL, nil),
                  let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = facts[kCGImagePropertyPixelWidth] as? Double,
                  let height = facts[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { continue }
            let turned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            editor.shapes.pictures[RoomPictureRules.key(picture.id)] = turned ? height / width : width / height
        }
        if let screen = NSScreen.main?.frame, screen.height > 0 { editor.shapes.display = screen.width / screen.height }
        editor.refresh()
    }

    private var nothing: String {
        editor.request.nothingYet
    }

    /// My display is no part of the program\u{2019}s picture.
    private func draw(_ draft: RoomOwnLayout) {
        if !editor.request.forMine { own.draft(editor.request.drawn(draft)) }
    }

    /// The window's own bar, as on every page: its red, yellow and green buttons are in it, before Cancel.
    private var header: some View {
        RoomsTitleBar {
            HStack(spacing: RoomsSpace.x2) {
                QuietButton(RoomPrompt.cancel, size: .small, action: cancel)
                // The two editors are one page: this one says whose layout it is.
                if let heading = editor.request.heading {
                    Text(heading).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 200, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .padding(.leading, 12)
        } center: {
            nameField
        } trailing: {
            HStack(spacing: RoomsSpace.x2) {
                if editing.canUndo { QuietButton("Undo", size: .small) { editor.editing.undo() } }
                if editing.canRedo { QuietButton("Redo", size: .small) { editor.editing.redo() } }
                MainButton("Save", size: .small, unavailable: editing.hasParts ? nil : nothing,
                           action: save)
            }
        }
    }

    /// A field that looks like one. Left alone, a long name ends in an ellipsis, which a text field cannot do: the
    /// words lie over the field, which stays all but unseen so a press still lands in it.
    private var nameField: some View {
        ZStack {
            TextField("Layout name", text: Binding(get: { editing.draft.name }, set: { editor.editing.rename($0) }))
                .textFieldStyle(.plain)
                .focused($typing)
                .onSubmit { typing = false }
                .opacity(typing ? 1 : 0.011)
                .accessibilityLabel("Layout name")
            if !typing {
                Text(editing.draft.name).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .font(.rooms(.body, .semibold))
        .padding(.horizontal, 16)
        .frame(width: 280, height: 44)
        .background(Brand.quiet, in: Capsule())
    }

    // MARK: The rows under the canvas

    /// The parts by name, the one on top first, and "Add". Narrower as they grow in number; then they scroll.
    private var partsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RoomsSpace.x2) { chips(padding: 15, spacing: RoomsSpace.x2); addButton(padding: 15); tidyButton }
            HStack(spacing: 4) { chips(padding: 9, spacing: 4); addButton(padding: 9); tidyButton }
            HStack(spacing: 4) {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) { chips(padding: 9, spacing: 4) }
                        // Tab can choose a part that is scrolled out of sight.
                        .onChange(of: editing.chosen, initial: true) { _, id in if let id { scroll.scrollTo(id) } }
                }
                addButton(padding: 9)
                tidyButton
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
    }

    private func chips(padding: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(editing.listed) { part in
                let chosen = editing.chosen == part.id
                Button {
                    typing = false
                    editor.editing.pick(part.id)
                } label: {
                    Text(part.known.map(editor.request.title) ?? "").font(.rooms(.small, .semibold)).lineLimit(1).fixedSize()
                        .foregroundStyle(chosen ? Brand.onAct : Brand.ink)
                        .padding(.horizontal, padding).frame(height: 36)
                        .background(chosen ? Brand.act : Brand.surface, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .id(part.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Parts, the one on top first")
    }

    private var addable: [RoomLayoutRole] {
        editing.draft.addable(secondCamera: editor.request.secondCamera, audience: editor.request.forAudience)
            .filter { $0 != .picture || !editor.request.pictures.isEmpty }
            .filter { !editor.request.forMine || RoomMineLayouts.roles.contains($0) }
            .filter { !editor.request.forPicture || RoomPictureLayout.roles.contains($0) }
            .sorted { editor.request.forPicture && (RoomPictureLayout.roles.firstIndex(of: $0) ?? 0) < (RoomPictureLayout.roles.firstIndex(of: $1) ?? 0) }
    }

    /// Not there once everything is in.
    @ViewBuilder private func addButton(padding: CGFloat) -> some View {
        if !addable.isEmpty {
            RoomsMenuButton(name: "Add", rows: addRows) {
                HStack(spacing: 5) {
                    RoomsIcon("plus")
                    Text("Add")
                }
                .font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, padding).frame(height: 36)
                .overlay(Capsule(style: .circular).strokeBorder(Brand.ink.opacity(0.35), lineWidth: 1.5))
                .contentShape(Capsule())
            }
        }
    }

    private func addRows() -> [RoomsMenuRow] {
        addable.map { role in
            if role == .picture && editor.request.pictures.count > 1 {
                return RoomsMenuRow(id: role.rawValue, title: role.title, choices: .init(rows: pictureRows))
            }
            return RoomsMenuRow(id: role.rawValue, title: editor.request.title(role), action: { add(role) })
        }
    }

    /// Not there with nothing to arrange (`RoomLayoutTidy.offers`).
    @ViewBuilder private var tidyButton: some View {
        if RoomLayoutTidy.offers(editing.draft.parts, shapes: editor.shapes, canvasShape: editor.request.canvasShape,
                                 mine: editor.request.forMine) {
            QuietButton(editing.tidied ? "Try another" : "Tidy up", icon: "wand.and.stars", size: .small, action: tidy)
                .fixedSize()
                .roomsTip("Arrange the parts neatly (T)", above: true)
        }
    }

    private func tidy() {
        typing = false
        editor.refresh()
        let before = editing.draft.parts
        // With Reduce Motion the canvas only fades, and the engine\u{2019}s picture changes at once.
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : RoomLayoutGlide.spring) {
            editor.editing.tidy(editor.shapes, canvasShape: editor.request.canvasShape)
            editor.tidies += 1
        }
        let after = editor.editing.draft
        if live != nil, !reduceMotion, after.parts != before {
            glide.run(from: before, to: after.parts) { parts in
                var on = editor.editing.draft
                on.parts = parts
                draw(on)
            }
        }
    }

    /// Its height is always kept, so nothing moves as a part is chosen or let go.
    private var optionsRow: some View {
        ZStack {
            if let part = editing.part {
                partRow(part)
            } else {
                HStack(spacing: RoomsSpace.x3) {
                    hint
                    // My display is drawn by the app, part by part: there is nothing behind them to colour.
                    if !editor.request.forMine {
                        RoomLayoutGroundButton(chosen: RoomGround(word: editing.draft.ground)) { picked in
                            typing = false
                            editor.editing.paint(picked)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
    }

    /// Whether the screen can be used, then how to change a part. Narrow, only the first: never two lines.
    private var hint: some View {
        let use = editor.request.useLine
        let how = editing.hasParts ? "Choose a part to change it, or drag it on the picture." : nil
        return ViewThatFits(in: .horizontal) {
            Text([use, how].compactMap { $0 }.joined(separator: " ")).fixedSize()
            Text(use ?? how ?? "").lineLimit(1)
        }
        .font(.rooms(.small)).foregroundStyle(Brand.muted)
    }

    private func partRow(_ part: RoomLayoutPart) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            group {
                ForEach(part.known?.shapes ?? [], id: \.self) { shape in
                    item(RoomLayoutRole.title(of: shape), chosen: part.drawnShape == shape) {
                        editor.editing.change { $0.shape = shape.rawValue }
                    }
                }
            }
            // A cutout is the person alone, and chat and a question are drawn to their box: nothing to fill or keep whole.
            if part.drawnShape != .cutout && part.known?.isPanel != true {
                group {
                    item("Fill", chosen: !part.whole) { editor.editing.change { $0.whole = false } }
                    item("Whole", chosen: part.whole) { editor.editing.change { $0.whole = true } }
                }
            }
            if editing.canTakeOwnShape(editor.ownShape, canvasShape: editor.request.canvasShape) {
                group {
                    item("Original shape") {
                        editor.editing.takeOwnShape(editor.ownShape, canvasShape: editor.request.canvasShape)
                    }
                }
            }
            group {
                item("Bring up", off: editing.canOrder(1) ? nil : "Already on top") { editor.editing.order(1) }
                item("Send down", off: editing.canOrder(-1) ? nil : "Already at the bottom") { editor.editing.order(-1) }
                item("Remove") { editor.editing.remove() }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(part.known.map(editor.request.title) ?? "")
    }

    private func group<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
        HStack(spacing: 2, content: items).padding(3).background(Brand.surface, in: Capsule())
    }

    private func item(_ title: String, chosen: Bool = false, off: String? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.rooms(.small, .semibold)).lineLimit(1)
            .fixedSize()
            .foregroundStyle(chosen ? Brand.onAct : Brand.ink)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(chosen ? Brand.act : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .unavailable(because: off)
    }

    private func add(_ role: RoomLayoutRole) {
        editor.editing.add(role, picture: role == .picture ? editor.request.pictures.first.map { RoomPictureRules.key($0.id) } : nil)
    }

    private func pictureRows() -> [RoomsMenuRow] {
        editor.request.pictures.enumerated().map { index, picture in
            RoomsMenuRow(title: RoomPictureRules.name(index),
                         accessory: AnyView(RoomsPictureDrawing(url: picture.url).frame(width: 40, height: 22.5)
                            .clipShape(RoundedRectangle(cornerRadius: 4))),
                         action: { editor.editing.add(.picture, picture: RoomPictureRules.key(picture.id)) })
        }
    }

    // MARK: Leaving

    private func letGo() {
        typing = false
        editor.editing.choose(nil)
    }

    private func cancel() {
        typing = false
        editor.editing.endNaming()
        if editing.changed { editor.asking = true } else { close() }
    }

    private func save() {
        typing = false
        editor.editing.endNaming()
        guard editing.hasParts else { return }
        let made = editing.draft
        if let keep = editor.request.keep {
            keep(made)
            close()
            return
        }
        own.save(made)
        if editor.request.forPicture {
            // A new one is what One picture shows from now.
            if editor.request.isNew {
                let choose = live == nil && editor.request.fromSettings ? actions.setup.pictureLayout : actions.choosePictureLayout
                choose(RoomPictureLayout.word(own: made.id))
            }
            close()
            return
        }
        if editor.request.forMine, let screen = editor.request.screen {
            actions.audience.editScreen(.layout(screen, RoomMineLayouts.pieces(made), own: made.id))
            close()
            return
        }
        if editor.request.forMine {
            let use = editor.request.fromSettings ? actions.setup.pieces : actions.audience.pieces
            use(RoomMineLayouts.pieces(made), made.id)
            close()
            return
        }
        // A new one is what its screen uses from now; one that was changed stays chosen or not, as it was.
        if editor.request.isNew {
            let settings = live == nil && editor.request.fromSettings
            if editor.request.forAudience {
                if settings { actions.setup.audienceLayout(.own(made.id)) }
                else { actions.audience.choose(.own(made.id)) }
            } else if settings { actions.setup.layout(made.mode) }
            else { actions.chooseRecordingMode(made.mode) }
            // "Saved: \u{2026}" with its one button for the other side, over the room it is about.
            if !settings { actions.audience.savedLayout(made, editor.request.forAudience) }
        }
        close()
    }

    // MARK: Keys

    private func listen() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak editor] event in
            guard let editor, event.window === window.window, editor.takesKeys(menuOpen: RoomsMenus.shared.open != nil),
                  let key = RoomLayoutKey.of(code: event.keyCode, command: event.modifierFlags.contains(.command),
                                             shift: event.modifierFlags.contains(.shift))
            else { return event }
            // While the name is typed the keys are the field's; Escape only ends the typing, Tab goes on to the parts.
            if window.window?.firstResponder is NSText {
                guard key == .cancel || key == .next || key == .previous else { return event }
                typing = false
                window.window?.makeFirstResponder(nil)
                if key == .cancel { return nil }
            }
            switch key {
            case .move(let dx, let dy): editor.editing.nudge(dx: dx, dy: dy)
            case .resize(let dx, let dy): editor.editing.resize(dx: dx, dy: dy)
            case .next: editor.editing.step(1)
            case .previous: editor.editing.step(-1)
            case .remove: editor.editing.remove()
            case .undo: editor.editing.undo()
            case .redo: editor.editing.redo()
            case .tidy: tidy()
            case .cancel:
                if editor.editing.chosen != nil { editor.editing.choose(nil) } else { cancel() }
            }
            return nil
        }
    }
}

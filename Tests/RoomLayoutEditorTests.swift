import CoreGraphics
import XCTest

/// The layout editor's rules: what a press takes, dragging and corners with their guides, the keys, undo and redo,
/// sizing and stepping by key, a part's place in words, an emptied name, what the editor starts from, and which tiles the layouts are offered on.
final class RoomLayoutEditorTests: XCTestCase {
    private let canvas = CGSize(width: 800, height: 450)

    private func part(_ id: String, _ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RoomLayoutPart {
        RoomLayoutPart(id: id, role: role, rect: UnitRect(x: x, y: y, w: w, h: h))
    }

    private func editing() -> RoomLayoutEditing {
        RoomLayoutEditing(RoomOwnLayout(name: "My talk", parts: [
            part("screen", .screen, 0.05, 0.05, 0.9, 0.9), part("me", .me, 0.6, 0.5, 0.2, 0.3),
        ]))
    }

    func testTheLayoutInTheEditorCanNotBeRenamedOrDeleted() {
        XCTAssertFalse(RoomRecordingViewRules.canRenameOrDelete("mine", editing: "mine"))
        XCTAssertTrue(RoomRecordingViewRules.canRenameOrDelete("mine", editing: "other"))
        XCTAssertTrue(RoomRecordingViewRules.canRenameOrDelete("mine", editing: nil))
    }

    @MainActor func testASampleRoomSaysWhichLayoutTheEditorHas() {
        let store = SampleRoomStore()
        XCTAssertNil(store.actions.editedLayout())
        let layout = RoomOwnLayout(name: "My talk", parts: [part("screen", .screen, 0, 0, 1, 1)])
        store.actions.editLayout(.make(.edit(layout), room: UUID(), own: [layout], screen: true, others: 1, place: .recording,
                                       secondCamera: false, pictures: []))
        XCTAssertEqual(store.actions.editedLayout(), layout.id)
    }

    func testTheLineAboutLayoutsIsNotSaidOfYourOwn() {
        XCTAssertTrue(RoomRecordingViewRules.saysNoLayouts(alone: true, waits: false, chosen: .auto))
        XCTAssertTrue(RoomRecordingViewRules.saysNoLayouts(alone: true, waits: false, chosen: nil))
        XCTAssertFalse(RoomRecordingViewRules.saysNoLayouts(alone: true, waits: false, chosen: .own("mine")))
        XCTAssertFalse(RoomRecordingViewRules.saysNoLayouts(alone: false, waits: false, chosen: .auto))
        XCTAssertFalse(RoomRecordingViewRules.saysNoLayouts(alone: true, waits: true, chosen: .auto))
    }

    @MainActor func testTheEditorsKeysPassOnUnderAQuestion() {
        let layout = RoomOwnLayout(name: "My talk", parts: [part("screen", .screen, 0, 0, 1, 1)])
        let model = RoomLayoutEditorModel(.make(.edit(layout), room: UUID(), own: [layout], screen: true, others: 1, place: .recording,
                                                secondCamera: false, pictures: []))
        XCTAssertTrue(model.takesKeys(menuOpen: false))
        XCTAssertFalse(model.takesKeys(menuOpen: true))
        RoomAskingNow.up += 1
        XCTAssertFalse(model.takesKeys(menuOpen: false))
        RoomAskingNow.up -= 1
        model.asking = true
        XCTAssertFalse(model.takesKeys(menuOpen: false))
    }

    @MainActor func testEveryPressAsksForTheEditorAgain() {
        let door = RoomLayoutDoor()
        let layout = RoomOwnLayout(name: "My talk", parts: [part("screen", .screen, 0, 0, 1, 1)])
        let request = RoomLayoutEditRequest.make(.edit(layout), room: UUID(), own: [layout], screen: true, others: 1, place: .recording,
                                                 secondCamera: false, pictures: [])
        door.open(request)
        let first = door.editor
        door.open(request)
        XCTAssertEqual(door.asks, 2)
        XCTAssertTrue(door.editor === first)
    }

    func testEscapeEndsATypedNameBeforeItLeaves() {
        XCTAssertEqual(RoomSetupRules.escape(renaming: false, renamingLayout: true, hasBack: true), .endLayoutName)
        XCTAssertEqual(RoomSetupRules.escape(renaming: true, renamingLayout: false, hasBack: false), .endName)
        XCTAssertEqual(RoomSetupRules.escape(renaming: false, renamingLayout: false, hasBack: true), .back)
        XCTAssertEqual(RoomSetupRules.escape(renaming: false, renamingLayout: false, hasBack: false), .close)
    }

    func testAPressTakesThePartOnTop() {
        var e = editing()
        e.press(CGPoint(x: 0.7 * 800, y: 0.6 * 450), in: canvas)
        XCTAssertEqual(e.chosen, "me")
        e.release()
        e.press(CGPoint(x: 0.2 * 800, y: 0.2 * 450), in: canvas)
        XCTAssertEqual(e.chosen, "screen")
        e.release()
        e.press(CGPoint(x: 2, y: 2), in: canvas)
        XCTAssertNil(e.chosen)
        XCTAssertFalse(e.changed)
        XCTAssertFalse(e.canUndo)
    }

    func testThePartsAreListedTopFirstAndTheChosenOneLetsGo() {
        var e = editing()
        XCTAssertEqual(e.listed.map(\.id), ["me", "screen"])
        e.pick("screen")
        XCTAssertEqual(e.chosen, "screen")
        e.pick("me")
        XCTAssertEqual(e.chosen, "me")
        e.order(-1)
        XCTAssertEqual(e.listed.map(\.id), ["screen", "me"])
        e.pick("me")
        XCTAssertNil(e.chosen)
        var newer = part("later", .me, 0, 0, 1, 1)
        newer.role = "something newer"
        XCTAssertEqual(RoomLayoutEditing(RoomOwnLayout(name: "New", parts: [newer])).listed, [])
    }

    func testAPressThatOnlyTremblesChangesNothing() {
        var e = editing()
        e.press(CGPoint(x: 560, y: 270), in: canvas)
        e.drag(by: CGSize(width: 1, height: 1), in: canvas, snap: true)
        e.release()
        XCTAssertFalse(e.changed)
    }

    func testADragCatchesAnEdgeAndOptionLetsGo() {
        var e = editing()
        e.press(CGPoint(x: 560, y: 270), in: canvas)
        // To 3 points short of the canvas\u{2019}s right edge.
        e.drag(by: CGSize(width: 0.2 * 800 - 3, height: 0), in: canvas, snap: true)
        XCTAssertEqual(e.part!.rect.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(e.guidesX, [1])
        e.drag(by: CGSize(width: 0.2 * 800 - 3, height: 0), in: canvas, snap: false)
        XCTAssertEqual(e.part!.rect.maxX, 1 - 3.0 / 800, accuracy: 1e-9)
        XCTAssertEqual(e.guidesX, [])
        e.release()
        XCTAssertTrue(e.canUndo)
        e.undo()
        XCTAssertFalse(e.changed)
        e.redo()
        XCTAssertTrue(e.changed)
    }

    func testACornerOfTheChosenPartSizesIt() {
        var e = editing()
        e.choose("me")
        let corner = CGPoint(x: 0.8 * 800 + 4, y: 0.8 * 450 + 4)
        XCTAssertEqual(e.hit(corner, in: canvas)?.corner, .bottomRight)
        e.press(corner, in: canvas)
        e.drag(by: CGSize(width: 80, height: 45), in: canvas, snap: false)
        e.release()
        XCTAssertEqual(e.part!.rect.w, 0.3, accuracy: 1e-9)
        XCTAssertEqual(e.part!.rect.h, 0.4, accuracy: 1e-9)
        XCTAssertEqual(e.part!.rect.x, 0.6, accuracy: 1e-9)
    }

    func testAddOrderRemoveAndUndo() {
        var e = editing()
        e.add(.talking)
        let added = e.chosen
        XCTAssertEqual(e.draft.parts.last?.id, added)
        XCTAssertFalse(e.draft.addable(secondCamera: false).contains(.talking))
        XCTAssertFalse(e.canOrder(1))
        e.order(-1)
        XCTAssertEqual(e.draft.parts.map(\.id), ["screen", added!, "me"])
        e.remove()
        XCTAssertEqual(e.draft.parts.map(\.id), ["screen", "me"])
        XCTAssertEqual(e.chosen, "screen")
        e.undo()
        e.undo()
        e.undo()
        XCTAssertFalse(e.changed)
        XCTAssertNil(e.draft.part(added!))
    }

    func testUndoLeavesTheName() {
        var e = editing()
        e.choose("me")
        e.nudge(dx: 1, dy: 0)
        e.rename("Talk")
        e.undo()
        XCTAssertEqual(e.draft.name, "Talk")
        XCTAssertTrue(e.changed)
    }

    func testAChangeToTheSameValueIsNoStep() {
        var e = editing()
        e.choose("me")
        e.change { $0.shape = LayerShape.rounded.rawValue }
        XCTAssertFalse(e.canUndo)
        e.change { $0.shape = LayerShape.cutout.rawValue }
        XCTAssertTrue(e.canUndo)
    }

    @MainActor func testAPictureBroughtIsAddedThenChangedInItsPlace() {
        let layout = RoomOwnLayout(name: "Mine", parts: [RoomLayoutPart(role: .chat, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))])
        let model = RoomLayoutEditorModel(.make(.edit(layout), room: UUID(), own: [layout], screen: true, others: 1, place: .audience))
        XCTAssertTrue(model.request.addable(model.editing.draft).contains(.picture))
        let items = ["a1", "b2"].map { RoomPictureItem(id: $0, url: URL(fileURLWithPath: "/x/\($0).jpg")) }
        model.took(RoomPictureBrought(pictures: items, words: RoomPictureRules.unreadable))
        XCTAssertEqual(model.pictureNote, RoomPictureRules.unreadable)
        XCTAssertFalse(model.editing.changed)

        model.took(RoomPictureBrought(id: "a1", pictures: [items[0]]))
        XCTAssertNil(model.pictureNote)
        XCTAssertEqual(model.pictures, [items[0]])
        let added = model.editing.draft.parts.first { $0.known == .picture }
        XCTAssertEqual(added?.picture, RoomPictureRules.key("a1"))

        model.editing.choose(nil)
        model.took(RoomPictureBrought(id: "b2", pictures: items))
        let changed = model.editing.draft.parts.first { $0.known == .picture }
        XCTAssertEqual(changed?.picture, RoomPictureRules.key("b2"))
        XCTAssertEqual(changed?.rect, added?.rect)
        XCTAssertEqual(model.editing.chosen, changed?.id)
        XCTAssertEqual(model.editing.draft.parts.count, 2)
    }

    func testTheKeys() {
        XCTAssertEqual(RoomLayoutKey.of(code: 123, command: false, shift: false), .move(dx: -1, dy: 0))
        XCTAssertEqual(RoomLayoutKey.of(code: 126, command: false, shift: true), .resize(dx: 0, dy: -1))
        XCTAssertEqual(RoomLayoutKey.of(code: 48, command: false, shift: false), .next)
        XCTAssertEqual(RoomLayoutKey.of(code: 48, command: false, shift: true), .previous)
        XCTAssertEqual(RoomLayoutKey.of(code: 51, command: false, shift: false), .remove)
        XCTAssertEqual(RoomLayoutKey.of(code: 6, command: true, shift: false), .undo)
        XCTAssertEqual(RoomLayoutKey.of(code: 6, command: true, shift: true), .redo)
        XCTAssertEqual(RoomLayoutKey.of(code: 53, command: false, shift: false), .cancel)
        XCTAssertNil(RoomLayoutKey.of(code: 12, command: true, shift: false))
    }

    func testTabGoesRoundTheParts() {
        var e = editing()
        e.step(1)
        XCTAssertEqual(e.chosen, "screen")
        e.step(1)
        XCTAssertEqual(e.chosen, "me")
        e.step(1)
        XCTAssertEqual(e.chosen, "screen")
        e.step(-1)
        XCTAssertEqual(e.chosen, "me")
        e.choose(nil)
        e.step(-1)
        XCTAssertEqual(e.chosen, "me")
        var none = RoomLayoutEditing(RoomOwnLayout(name: "None"))
        none.step(1)
        XCTAssertNil(none.chosen)
        XCTAssertFalse(e.canUndo)
    }

    func testSizingByKeyStaysInThePicture() {
        var e = editing()
        e.choose("me")
        e.resize(dx: 1, dy: 0)
        XCTAssertEqual(e.part!.rect.w, 0.22, accuracy: 1e-9)
        XCTAssertEqual(e.part!.rect.x, 0.6, accuracy: 1e-9)
        for _ in 0..<60 { e.resize(dx: 1, dy: 1) }
        XCTAssertEqual(e.part!.rect, UnitRect(x: 0, y: 0, w: 1, h: 1))
        for _ in 0..<60 { e.resize(dx: -1, dy: -1) }
        XCTAssertEqual(e.part!.rect.w, ShotBox.minimum, accuracy: 1e-9)
        XCTAssertEqual(e.part!.rect.h, ShotBox.minimum, accuracy: 1e-9)
        e.undo()
        XCTAssertGreaterThan(e.part!.rect.w, ShotBox.minimum)
    }

    func testBiggerAndSmallerKeepTheShape() {
        var e = editing()
        e.choose("me")
        e.scale(bigger: true)
        let r = e.part!.rect
        XCTAssertEqual(r.w / r.h, 0.2 / 0.3, accuracy: 1e-9)
        XCTAssertEqual(r.x + r.w / 2, 0.7, accuracy: 1e-9)
        for _ in 0..<40 { e.scale(bigger: true) }
        XCTAssertEqual(e.part!.rect.h, 1, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(e.part!.rect.maxX, 1 + 1e-9)
        for _ in 0..<60 { e.scale(bigger: false) }
        XCTAssertEqual(e.part!.rect.w, ShotBox.minimum, accuracy: 1e-9)
    }

    func testWhereAPartIsInWords() {
        XCTAssertEqual(RoomLayoutWords.place(UnitRect(x: 0.5, y: 0, w: 0.5, h: 0.5)), "top right, a quarter of the picture")
        XCTAssertEqual(RoomLayoutWords.place(UnitRect(x: 0, y: 0, w: 1, h: 1)), "the whole picture")
        XCTAssertEqual(RoomLayoutWords.place(UnitRect(x: 0, y: 0, w: 0.5, h: 1)), "left, half of the picture")
        XCTAssertEqual(RoomLayoutWords.place(UnitRect(x: 0.4, y: 0.75, w: 0.2, h: 0.2)), "bottom, a small part of the picture")
        XCTAssertEqual(RoomLayoutWords.place(UnitRect(x: 0.2, y: 0.2, w: 0.6, h: 0.6)), "middle, a third of the picture")
    }

    func testAnEmptiedNameComesBack() {
        var e = editing()
        e.beginNaming()
        e.rename("  ")
        e.endNaming()
        XCTAssertEqual(e.draft.name, "My talk")
        XCTAssertFalse(e.changed)
        e.beginNaming()
        e.rename("Talk")
        e.endNaming()
        XCTAssertEqual(e.draft.name, "Talk")
    }

    func testSaveNeedsSomethingToRecord() {
        var e = editing()
        XCTAssertTrue(e.hasParts)
        e.choose("me")
        e.remove()
        e.remove()
        XCTAssertFalse(e.hasParts)
    }

    func testWhatTheEditorStartsFrom() {
        let kept = RoomOwnLayout(id: "k", name: "My layout", parts: [part("me", .me, 0.1, 0.1, 0.5, 0.5)])
        let made = RoomLayoutEditRequest.make(.make(.auto), room: UUID(), own: [kept], screen: true, others: 1, place: .recording)
        XCTAssertTrue(made.isNew)
        XCTAssertEqual(made.layout.name, "Screen + speaker + me")
        XCTAssertEqual(made.layout.parts.compactMap(\.known), [.screen, .talking, .me])
        let copy = RoomLayoutEditRequest.make(.copy(.justMe, "Just me"), room: UUID(), own: [kept], screen: true, others: 1, place: .recording)
        XCTAssertEqual(copy.layout.name, "Me only")
        XCTAssertEqual(copy.layout.parts.compactMap(\.known), [.me])
        let edit = RoomLayoutEditRequest.make(.edit(kept), room: UUID(), own: [kept], screen: true, others: 1, place: .recording)
        XCTAssertFalse(edit.isNew)
        XCTAssertEqual(edit.layout, kept)
    }

    /// Opened for the audience screen: a copy of a set of parts, with the code kept and offered in Add.
    func testWhatTheAudienceEditorStartsFrom() {
        let made = RoomLayoutEditRequest.make(.audience([.sharedScreen, .chat, .code], "Screen + chat"), room: UUID(),
                                              own: [], screen: true, others: 1, place: .audience)
        XCTAssertTrue(made.isNew && made.forAudience)
        XCTAssertEqual(Set(made.layout.parts.compactMap(\.known)), [.screen, .chat, .code])
        XCTAssertEqual(made.layout.name, "Screen + chat copy")
        XCTAssertNotEqual(made.layout.id, RoomAudienceLayouts.followID, "a layout of its own, not the followed one")
        // Nothing lit: still something to start from.
        let empty = RoomLayoutEditRequest.make(.audience([]), room: UUID(), own: [], screen: true, others: 1, place: .audience)
        XCTAssertEqual(empty.layout.parts.compactMap(\.known), [.screen])
        let recording = RoomLayoutEditRequest.make(.make(.auto), room: UUID(), own: [], screen: true, others: 1, place: .recording)
        XCTAssertFalse(recording.forAudience)
        XCTAssertFalse(recording.layout.addable(secondCamera: false).contains(.code))
        XCTAssertTrue(empty.layout.addable(secondCamera: false, audience: true).contains(.code))
    }

    /// The short menu line and Room settings\u{2019} line name an audience layout, as the recording\u{2019}s do.
    func testTheAudienceLinesNameTheLayout() {
        var setup = RoomSetup()
        setup.uses = RoomScreenUses()
        setup.uses?.audience = true
        setup.ownLayouts = [RoomOwnLayout(id: "s", name: "Slides", parts: [part("screen", .screen, 0, 0, 0.8, 0.8)])]
        setup.audience.layout = .own(setup.ownLayouts[0].id)
        XCTAssertEqual(RoomSetupRules.audienceLine(setup), "Slides")
        setup.audience.layout = .auto
        XCTAssertEqual(RoomSetupRules.audienceLine(setup), "Auto")
    }

    func testTheTilesOffered() {
        let own = [RoomOwnLayout(id: "k", name: "Auto", parts: [part("me", .me, 0.1, 0.1, 0.5, 0.5)])]
        let alone = RoomRecordingViewRules.offer(.init(others: 0, screen: false), chosen: nil, own: own)
        XCTAssertEqual(alone.cards.count, 0)
        XCTAssertFalse(alone.person)
        XCTAssertEqual(alone.own.map(\.title), ["Auto"])
        let full = RoomRecordingViewRules.offer(.init(others: 2, screen: true), chosen: .auto, own: own, people: 2)
        XCTAssertEqual(full.cards.map(\.title),
                       ["Auto", "Active speaker", "Screen + speaker", "Side by side", "Gallery", "Screen only", "Just me"])
        XCTAssertTrue(full.person)
        XCTAssertEqual(full.cells, 9)
        XCTAssertEqual(Set((full.cards + full.own).map(\.id)).count, 8)
        // A pick whose thing has gone keeps its tile, so it can be left.
        let gone = RoomRecordingViewRules.offer(.init(others: 0, screen: false), chosen: .screenOnly)
        XCTAssertEqual(gone.cards.map(\.mode), [.screenOnly])
    }

    func testAlwaysIncludeMeIsThereWhileItCanDoSomething() {
        let here = RoomRecordingViewRules.Facts(others: 1, screen: false)
        XCTAssertTrue(RoomRecordingViewRules.offersIncludeMe(here, mode: .activeSpeaker, on: false))
        XCTAssertFalse(RoomRecordingViewRules.offersIncludeMe(here, mode: .justMe, on: false))
        XCTAssertFalse(RoomRecordingViewRules.offersIncludeMe(here, mode: .own("k"), on: true))
        XCTAssertFalse(RoomRecordingViewRules.offersIncludeMe(.init(), mode: .auto, on: false))
    }

    /// An audience layout\u{2019}s canvas has its screen\u{2019}s shape; a recording\u{2019}s is 16:9 whatever is said.
    func testTheCanvasTakesTheAudienceScreensShape() {
        let room = UUID()
        let wide: CGFloat = 16.0 / 10
        let recording = RoomLayoutEditRequest.make(.make(.auto), room: room, own: [], screen: true, others: 1, place: .recording, shape: wide)
        XCTAssertEqual(recording.canvasShape, 16.0 / 9)
        XCTAssertEqual(recording.shaped(wide, openRoom: room).canvasShape, 16.0 / 9)
        XCTAssertNil(recording.drawn(recording.layout).canvasShape)

        let asked = RoomLayoutEditRequest.make(.audience([.sharedScreen, .chat]), room: room, own: [], screen: true, others: 1, place: .audience)
        XCTAssertEqual(asked.canvasShape, 16.0 / 9, "no screen known")
        XCTAssertEqual(asked.shaped(wide, openRoom: UUID()).canvasShape, 16.0 / 9, "another room\u{2019}s settings")
        let shaped = asked.shaped(wide, openRoom: room)
        XCTAssertEqual(shaped.canvasShape, wide)
        XCTAssertEqual(shaped.drawn(shaped.layout).canvasShape, Double(wide))
        XCTAssertNil(shaped.layout.canvasShape, "never kept")
        XCTAssertEqual(RoomStageLook.page(shape: Double(wide)), CGSize(width: 1728, height: 1080))
        XCTAssertEqual(RoomStageLook.page(shape: 16.0 / 9), DirectorRules.programSize)
        XCTAssertEqual(RoomStageLook.page(shape: 9.0 / 16), CGSize(width: 1080, height: 1920))
    }

    /// Dragging, snapping and the pieces drawn with no room open follow the canvas.
    func testDraggingAndSamplesFollowTheShape() {
        let part = RoomLayoutPart(id: "c", role: .chat, rect: UnitRect(x: 0.25, y: 0.25, w: 0.5, h: 0.5))
        var editing = RoomLayoutEditing(RoomOwnLayout(name: "A", parts: [part]))
        let canvas = CGSize(width: 480, height: 300)
        editing.press(CGPoint(x: 240, y: 150), in: canvas)
        editing.drag(by: CGSize(width: 48, height: 30), in: canvas, snap: false)
        editing.release()
        XCTAssertEqual(editing.draft.parts[0].rect.x, 0.35, accuracy: 1e-9)
        XCTAssertEqual(editing.draft.parts[0].rect.y, 0.35, accuracy: 1e-9)
        let drawn = RoomLayoutEditing.onProgram(part, shape: 16.0 / 10).rect
        XCTAssertEqual(drawn.w * 1920, 864, accuracy: 0.01)
        XCTAssertEqual(drawn.h * 1080, 540, accuracy: 0.01)
        XCTAssertEqual(RoomLayoutEditing.onProgram(part, shape: 16.0 / 9), part)
    }
}

final class RoomLayoutNameTests: XCTestCase {
    private func layout(_ roles: [(RoomLayoutRole, Double)], name: String = RoomOwnRules.newName) -> RoomOwnLayout {
        var made = RoomOwnLayout(name: name, parts: [])
        for (role, width) in roles {
            _ = made.add(role)
            made.parts[made.parts.count - 1].rect = UnitRect(x: 0, y: 0, w: width, h: 0.5)
        }
        return made
    }

    func testTheNameSaysWhatIsInItLargestFirst() {
        XCTAssertNil(RoomOwnRules.suggested(layout([])))
        XCTAssertEqual(RoomOwnRules.suggested(layout([(.screen, 0.8)])), "Screen only")
        XCTAssertEqual(RoomOwnRules.suggested(layout([(.chat, 0.2), (.screen, 0.8)])), "Screen + chat")
        XCTAssertEqual(RoomOwnRules.suggested(layout([(.talking, 0.6), (.chat, 0.2), (.me, 0.3)])), "Speaker + me + chat")
        XCTAssertEqual(RoomOwnRules.suggested(layout([(.screen, 0.6), (.chat, 0.2), (.me, 0.3), (.question, 0.1)])), "Screen + 3 more")
    }

    func testTheNameFollowsThePartsUntilOneIsTyped() {
        let start = layout([(.screen, 0.8)], name: "Screen only")
        var editing = RoomLayoutEditing(start)
        XCTAssertFalse(editing.changed)
        editing.add(.chat)
        XCTAssertEqual(editing.draft.name, "Screen + chat")
        editing.undo()
        XCTAssertEqual(editing.draft.name, "Screen only")
        editing.rename("Lesson")
        editing.add(.chat)
        XCTAssertEqual(editing.draft.name, "Lesson")
        editing.beginNaming(); editing.rename(""); editing.endNaming()
        XCTAssertEqual(editing.draft.name, "Lesson")
    }

    func testAnEmptiedOwnNameStillFollowsTheParts() {
        var editing = RoomLayoutEditing(layout([(.screen, 0.8)], name: "Screen only"))
        editing.beginNaming(); editing.rename(""); editing.endNaming()
        XCTAssertEqual(editing.draft.name, "Screen only")
        XCTAssertFalse(editing.changed)
        editing.add(.chat)
        XCTAssertEqual(editing.draft.name, "Screen + chat")
    }

    func testATypedNameIsKeptWhenOpenedAgain() {
        var editing = RoomLayoutEditing(layout([(.screen, 0.8)], name: "Lesson"))
        editing.add(.chat)
        XCTAssertEqual(editing.draft.name, "Lesson")
    }
}

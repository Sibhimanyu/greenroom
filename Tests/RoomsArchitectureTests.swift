import XCTest

/// The layers of Greenroom Rooms, checked by reading the source (plans/rooms/briefs/night-2-architecture.md).
///
/// Store/ holds values and pure rules; the screens draw a RoomModel and call RoomActions; Live/ and a few named files
/// wire both to the engine and its services. Each list below is what already breaks a rule, with why. The lists only
/// shrink: an entry that is no longer needed fails too.
final class RoomsArchitectureTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let rooms = "App/UI/Rooms/"
    private static let live = "App/UI/Rooms/Live/"
    private static let store = "App/UI/Rooms/Store/"

    // MARK: What screens may name

    /// Files outside Live/ that do the wiring, so may name the engine and services. Not for new screens.
    private static let wiring = [
        "RoomsRoot.swift": "puts the live store behind the screens",
        "RoomsOldUIWatcher.swift": "watches the engine for the everyday app's windows opening over a room",
        "RoomsPhonePairing.swift": "starts and stops the engine's phone pairing",
        "PeopleScreen/LiveAudiencePicture.swift": "the audience screen's live picture",
        "PeopleScreen/LiveAudiencePicture+Put.swift": "the same picture as it goes out, kept beside it for its size",
        "PeopleScreen/LiveAudiencePicture+Parts.swift": "the same picture's people, kept beside it for its size",
        "PeopleScreen/LiveRoomPeopleScreen.swift": "the store's side of the people screen",
        "PeopleScreen/RoomRecordingTap.swift": "takes the recording's picture from the engine",
    ]

    /// Shared objects that are only screen state (which menu is up, a colour per person): any screen may use them.
    private static let screenState: Set<String> = ["RoomsMenus", "RoomsOpening", "RoomsSuggestions", "RoomPersonColours",
                                                   "RoomFaceShelf"]

    private static let screenExceptions: [String: [String: String]] = [
        "After/RecordingCards.swift": ["RoomStills": "draws a recording's still; pass the picture in the model"],
        "After/RecordingRow.swift": ["RoomsEditorDoor": "asks whether the editor can open; put the answer in the model"],
        "After/RoomStills.swift": ["RoomStills": "is the still maker itself, kept beside the rows that draw it"],
        "Edit/RoomEditLive.swift": ["RoomsEditorDoor": "the editor's own wiring"],
        "Edit/RoomEditModel.swift": ["RoomsEditorDoor": "tells the door which recording is open"],
        "Kit/NewRoomStart.swift": ["coordinator": "starts a room from the everyday app; belongs in Live/"],
        "Kit/RoomsPeopleField.swift": ["ProfilePhotoStore": "faces beside suggested addresses"],
        "Watch/RoomWatchPage.swift": ["RoomsEditorDoor": "opens the editor; make it an action"],
    ]

    // MARK: What Store/ may import and name

    private static let storeImportExceptions = [
        "RoomAudienceLayout.swift": "measures and draws the audience screen's text with AppKit",
        "SamplePictures.swift": "draws the sample app's pictures in SwiftUI",
    ]
    private static let storeLiveExceptions: [String: [String: String]] = [
        "SampleRoomStore.swift": ["RoomCameraTrouble": "the sample shows the live store's camera words; move them to Store/"],
    ]

    // MARK: Singletons

    /// Every `shared` that rooms declares, as "file": why.
    private static let sharedDeclared = [
        "After/RoomStills.swift": "stills are made once and kept",
        "Kit/RoomsMenu.swift": "one menu up at a time",
        "Kit/RoomsOpening.swift": "one opening animation",
        "Kit/RoomsPeopleField.swift": "one list of suggestions",
        "Live/LiveRoomDevices.swift": "one watch on cameras and mics",
        "Live/LiveRoomPictureDemand.swift": "one count of who wants the picture",
        "Live/RoomShortcuts.swift": "macOS has one set of system-wide keys",
        "Store/RoomValues.swift": "a person keeps a colour everywhere",
        "Watch/RoomsEditorDoor.swift": "one editor",
    ]

    // MARK: File sizes

    private static let lineLimit = 500
    /// Today's larger files, at the most lines they may have. Lower a number when you like, never raise one.
    private static let larger = [
        "Edit/RoomEditModel.swift": 784,
    ]
    /// Being split into smaller parts: it may end up under the limit without its pin being touched.
    private static let beingSplit: Set<String> = []

    // MARK: One rule for a person's letters

    func testInitialsAreMadeInOnePlace() {
        XCTAssertEqual(["Maya Rao", "Omar", "Sam Ali Khan", ""].map(FaceTile.initials), ["MR", "OM", "SA", ""])
        let own = Self.sources.filter { $0.code.contains("compactMap(\\.first)") }.map { short($0.path) }
        XCTAssertEqual(own, [], "use FaceTile.initials: a person has the same letters everywhere")
    }

    // MARK: Reading

    /// Every rooms source file: path from the repo's root, and its text without comments.
    private static let sources: [(path: String, text: String, code: String)] = {
        let under = (FileManager.default.enumerator(atPath: root.appendingPathComponent(rooms).path)?
            .compactMap { $0 as? String } ?? []).map { rooms + $0 }
        let engine = ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("App").path)) ?? [])
            .filter { $0.hasPrefix("CoordinatorController+Room") }.map { "App/" + $0 }
        return (under + engine).filter { $0.hasSuffix(".swift") }.sorted().map { path in
            let text = (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
            return (path, text, text.replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression))
        }
    }()

    private func matches(_ pattern: String, in text: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else {
            XCTFail("bad pattern: \(pattern)")
            return []
        }
        return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: $0.numberOfRanges > 1 ? 1 : 0), in: text).map { String(text[$0]) }
        })
    }

    private func short(_ path: String) -> String { path.replacingOccurrences(of: Self.rooms, with: "") }

    /// Compares what each file does with what it is excused, both ways.
    private func check(_ found: [String: Set<String>], against excused: [String: [String: String]],
                       fix: (String) -> String, list: String) {
        for file in Set(found.keys).union(excused.keys).sorted() {
            let used = found[file] ?? [], allowed = Set((excused[file] ?? [:]).keys)
            for name in used.subtracting(allowed).sorted() { XCTFail("\(file) names \(name): \(fix(name))") }
            for name in allowed.subtracting(used).sorted() {
                XCTFail("\(file) no longer names \(name): delete that entry from \(list)")
            }
        }
    }

    // MARK: The rules

    func testScreensNameNoEngineOrService() {
        XCTAssertGreaterThan(Self.sources.count, 100, "the rooms sources were not found")
        var found: [String: Set<String>] = [:]
        var wired: Set<String> = []
        for file in Self.sources where file.path.hasPrefix(Self.rooms) && !file.path.hasPrefix(Self.live) {
            let names = matches(#"\b(coordinator|CoordinatorController|[A-Z]\w*Service|[A-Z]\w*(?=\.shared\b)|LiveRoom\w+)\b"#,
                                in: file.code).subtracting(Self.screenState)
            if Self.wiring[short(file.path)] != nil {
                if !names.isEmpty { wired.insert(short(file.path)) }
            } else if !names.isEmpty {
                found[short(file.path)] = names
            }
        }
        check(found, against: Self.screenExceptions, fix: { _ in
            "a screen draws RoomModel and calls RoomActions. Put the fact in the model, or add an action and do it in Live/"
        }, list: "screenExceptions")
        XCTAssertEqual(Set(Self.wiring.keys).subtracting(wired).sorted(), [], "no longer wiring: delete from `wiring`")
    }

    func testStoreImportsNoUserInterface() {
        let found = Set(Self.sources.filter { $0.path.hasPrefix(Self.store) }
            .filter { !matches(#"^\s*(?:@\w+ )?import (?:\w+ )?(SwiftUI|AppKit|Cocoa)\b"#, in: $0.code).isEmpty }
            .map { $0.path.replacingOccurrences(of: Self.store, with: "") })
        let excused = Set(Self.storeImportExceptions.keys)
        XCTAssertEqual(found.subtracting(excused).sorted(), [],
                       "Store/ is values and rules: use Foundation or CoreGraphics, and draw outside Store/")
        XCTAssertEqual(excused.subtracting(found).sorted(), [], "delete from storeImportExceptions")
    }

    func testStoreNamesNothingInLive() {
        let declaration = #"^(?:@\w+(?:\([^)]*\))? +)*(?:(?:public|private|fileprivate|internal|final|nonisolated|indirect) +)*"#
            + #"(?:struct|class|enum|protocol|actor|typealias) +([A-Z]\w+)"#
        func declared(_ folder: String) -> Set<String> {
            Self.sources.filter { $0.path.hasPrefix(folder) }.reduce(into: []) { $0.formUnion(matches(declaration, in: $1.code)) }
        }
        let liveOnly = declared(Self.live).subtracting(declared(Self.store))
        XCTAssertFalse(liveOnly.isEmpty)
        var found: [String: Set<String>] = [:]
        for file in Self.sources where file.path.hasPrefix(Self.store) {
            let names = matches(#"(?<![\w.])([A-Z]\w+)\b"#, in: file.code).intersection(liveOnly)
            if !names.isEmpty { found[file.path.replacingOccurrences(of: Self.store, with: "")] = names }
        }
        check(found, against: Self.storeLiveExceptions, fix: { name in
            "Store/ must build without Live/. Move \(name) into Store/, or pass in the plain value Store needs"
        }, list: "storeLiveExceptions")
    }

    func testNoNewShared() {
        let found = Set(Self.sources.filter { !matches(#"\b((?:static|class) +(?:private\(set\) +)?(?:let|var) +shared)\b"#, in: $0.code).isEmpty }
            .map { short($0.path) })
        let excused = Set(Self.sharedDeclared.keys)
        XCTAssertEqual(found.subtracting(excused).sorted(), [],
                       "no new singletons: let the store (or whoever needs it) own the object and hand it over")
        XCTAssertEqual(excused.subtracting(found).sorted(), [], "delete from sharedDeclared")
    }

    func testNoFileGrowsPastItsLimit() {
        var seen: Set<String> = []
        for file in Self.sources {
            let name = short(file.path)
            let lines = file.text.utf8.reduce(into: 0) { if $1 == UInt8(ascii: "\n") { $0 += 1 } }
            seen.insert(name)
            guard let pin = Self.larger[name] else {
                XCTAssertLessThanOrEqual(lines, Self.lineLimit,
                    "\(name) has \(lines) lines, limit \(Self.lineLimit): move one idea of it into its own file")
                continue
            }
            XCTAssertLessThanOrEqual(lines, pin,
                "\(name) has \(lines) lines and may only shrink from \(pin): put the new part in its own file")
            if lines <= Self.lineLimit && !Self.beingSplit.contains(name) {
                XCTFail("\(name) is now \(lines) lines, inside the limit: delete it from `larger`")
            }
        }
        XCTAssertEqual(Set(Self.larger.keys).subtracting(seen).subtracting(Self.beingSplit).sorted(), [],
                       "gone or renamed: delete from `larger`")
    }

    // MARK: One way to change a room

    /// Who writes a room beside `RoomChanger` (and the library itself), and what. A room\u{2019}s settings go through the
    /// changer; a line here that is a setting is one still to be moved (plans/rooms/reports/n3-F.md).
    private static let otherWriters = [
        "Live/RoomBarPresses.swift": "that it shared, not a setting",
        "Live/RoomLaptops.swift": "keeps which laptop had the audience screen",
        "Live/LiveRoomShareKept.swift": "keeps what was last shared",
        "Live/LiveRoomStore.swift": "sessions",
        "Live/LiveRoomStore+Areas.swift": "the screens\u{2019} answers (LiveRoomAudience\u{2019}s `keep`)",
        "Live/LiveRoomStore+Watch.swift": "the room\u{2019}s links",
        "Live/RoomVisit.swift": "a visit\u{2019}s own notes, and filling in a room as it opens",
        "Live/RoomCameraAccess.swift": "carrying on without a camera, not a setting",
        "Live/RoomBeat.swift": "that the room\u{2019}s link lets people in, not a setting",
    ]

    func testOnlyTheChangerWritesARoomsSettings() {
        let writers = Set(Self.sources.filter {
            !matches(#"(library\??\.(?:update|keep)\b)"#, in: $0.code).isEmpty
        }.map { short($0.path) }).subtracting(["Live/RoomChanger.swift", "Live/RoomLibrary.swift"])
        XCTAssertEqual(writers.subtracting(Self.otherWriters.keys).sorted(), [],
                       "change a room with RoomChanger.make; add a `RoomChange` if there is none for it")
        XCTAssertEqual(Set(Self.otherWriters.keys).subtracting(writers).sorted(), [], "delete from otherWriters")
    }

    // MARK: Live pictures apart from the buttons

    /// A page that takes its live pictures as plain values is drawn again for every frame, its buttons included, and a
    /// press between two frames can be lost (29 Dec, the Faces window). They come in a `RoomLivePictures`, which only
    /// `LivePeopleTile` watches.
    func testNoPageIsDrawnAgainForEveryFrame() {
        let pages = Self.sources.filter { short($0.path).hasPrefix("PeopleScreen/") }
        XCTAssertFalse(pages.isEmpty)
        let plain = pages.filter { $0.code.contains("var pictures: [String: CGImage]") }.map { short($0.path) }
        XCTAssertEqual(plain, [], "pass a RoomLivePictures on, and let LivePeopleTile watch it")
        let watching = pages.flatMap { matches(#"@(?:ObservedObject|StateObject) (var \w+: RoomLivePictures)"#, in: $0.code) }
        XCTAssertEqual(watching.count, 1, "only LivePeopleTile watches the pictures")
    }

    // MARK: A cut-off picture takes no press

    /// `clipShape` and `clipped` leave what they cut off pressable, so a filled picture lay over the buttons beside it.
    func testEveryFilledPictureIsARoomsFilledPicture() {
        let found = Self.sources.filter {
            $0.path.hasPrefix(Self.rooms) && !matches(#"(scaledToFill\b|contentMode: \.fill\b)"#, in: $0.code).isEmpty
        }.map { short($0.path) }
        XCTAssertEqual(found, ["Kit/RoomsFilledPicture.swift"], "use RoomsFilledPicture: it takes no press beyond its frame")
    }
}

import XCTest

/// A recording to YouTube (day 31): the row, the card, its presses, and that an edited recording goes edited or not
/// at all. The app's uploader is stood in for.
@MainActor final class RoomYouTubeTests: XCTestCase {
    private var folder: URL!
    private var take: URL!
    private var door: Door!
    private var uploads: RoomYouTubeUploads!
    private var asked: [RoomDeleteQuestion] = []
    private var copied: [String] = []

    private final class Door: RoomYouTubeDoor {
        var account = RoomYouTubeAccount(signedIn: true, known: true, channels: [.init(id: "UC1", name: "Maya Rao")],
                                         defaultID: "UC1")
        var jobs: [URL: RoomYouTubeJob] = [:]
        var videos: [URL: (videoID: String, url: URL)] = [:]
        var gone: String?
        var unlisted = false
        var madeForKids: Bool?
        var connects = 0
        var started: [(file: URL, form: RoomYouTubeForm, channel: String)] = []
        var stopped: [URL] = []
        var opened: [URL] = []
        func job(_ file: URL) -> RoomYouTubeJob? { jobs[file] }
        func uploaded(_ file: URL) -> (videoID: String, url: URL)? { videos[file] }
        func deletedVideoID(_ file: URL) -> String? { gone }
        func draft(_ file: URL, name: String) -> (title: String, description: String) { (name, "Recorded with Greenroom.") }
        func refresh() async {}
        func connect() async { connects += 1 }
        func start(_ file: URL, form: RoomYouTubeForm, channelName: String) { started.append((file, form, channelName)) }
        func stop(_ file: URL) { stopped.append(file) }
        func open(_ url: URL) { opened.append(url) }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("yt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        take = folder.appendingPathComponent("Hall.mp4")
        try Data("original".utf8).write(to: take)
        door = Door()
        uploads = RoomYouTubeUploads { [unowned self] in door }
        asked = []
        copied = []
        uploads.page.find = { [unowned self] _ in (take, "Hall talk") }
        uploads.page.ask = { [unowned self] question, then in asked.append(question); then() }
        uploads.page.copy = { [unowned self] in copied.append($0) }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func row(_ place: String = "On this Mac") -> RoomRecording {
        RoomRecording(id: take.path, name: "Hall talk", when: "Today, 10:16", place: place)
    }
    private var actions: RoomActions {
        var actions = RoomActions()
        uploads.fill(&actions)
        return actions
    }
    private func link(_ id: String) -> (videoID: String, url: URL) { (id, URL(string: "https://youtu.be/\(id)")!) }

    // MARK: The row

    func testTheRowSaysWhereItIsAndWhatAPressDoes() {
        var youtube = uploads.dress(row()).youtube
        XCTAssertEqual(youtube?.offers, [.upload])
        XCTAssertNil(youtube?.words)
        door.jobs[take] = .waiting
        XCTAssertEqual(uploads.dress(row()).youtube?.words, "Waiting for YouTube")
        door.jobs[take] = .running(0)
        XCTAssertEqual(uploads.dress(row()).youtube?.words, "Getting your video ready")
        door.jobs[take] = .running(0.4)
        youtube = uploads.dress(row()).youtube
        XCTAssertEqual(youtube?.words, "Uploading to YouTube, 40%")
        XCTAssertEqual(youtube?.press, .stop)
        XCTAssertEqual(youtube?.offers, [.stop])
        door.jobs[take] = .failed("Try again tomorrow, or use Upload in YouTube Studio.")
        youtube = uploads.dress(row()).youtube
        XCTAssertEqual(youtube?.state, .failed("Try again tomorrow."))
        XCTAssertEqual(youtube?.press, .tryAgain)
        door.jobs[take] = nil
        door.videos[take] = link("abc123")
        uploads.forget()
        youtube = uploads.dress(row()).youtube
        XCTAssertEqual(youtube?.words, "On YouTube")
        XCTAssertEqual(youtube?.press, .copyLink)
        XCTAssertEqual(youtube?.offers, [.open, .again])
    }

    func testWithNoChannelMoreOffersToConnect() {
        door.account.channels = []
        XCTAssertEqual(uploads.dress(row()).youtube?.offers, [.connect])
    }

    func testOnlyAWholeRecordingOfMineCanGo() {
        var cloud = row()
        cloud.cloudOnly = true
        var damaged = row()
        damaged.problem = .damaged
        var clips = row()
        clips.holds = "2 clips"
        for row in [cloud, damaged, clips, row(RoomRecordingPlace.sharedWithYou.words)] {
            XCTAssertNil(uploads.dress(row).youtube)
        }
    }

    func testDeletedFromYouTubeOffersUploadAgainAndANewVideoTakesItsPlace() {
        let gone = row(RoomGoneRules.youtubeWords)
        // Put there from the web: nothing of it is known here.
        var dressed = uploads.dress(gone)
        XCTAssertEqual(dressed.youtube?.press, .uploadAgain)
        XCTAssertEqual(dressed.place, RoomGoneRules.youtubeWords)
        // Uploaded from this Mac, and that one is gone.
        door.videos[take] = link("old111")
        door.gone = "old111"
        uploads.forget()
        XCTAssertEqual(uploads.dress(gone).youtube?.state, .deleted)
        // A new one went since.
        door.videos[take] = link("new222")
        uploads.forget()
        dressed = uploads.dress(gone)
        XCTAssertEqual(dressed.youtube?.state, .done(link("new222").url))
        XCTAssertEqual(dressed.place, "On this Mac")
    }

    // MARK: The card

    func testTheCardStartsPrivateAndAsksForKids() {
        actions.youtube.open(take.path)
        let card = uploads.card
        XCTAssertEqual(card?.stage, .ready)
        XCTAssertEqual(card?.title, "Hall talk")
        XCTAssertEqual(card?.unlisted, false)
        XCTAssertNil(card?.madeForKids)
        XCTAssertEqual(card?.edited, false)
    }

    func testUploadNeedsATitleAndTheKidsAnswerThenGoes() {
        actions.youtube.open(take.path)
        var form = RoomYouTubeForm(title: "Hall", description: "", unlisted: false, madeForKids: nil, channelID: "UC1")
        XCTAssertNotNil(form.missing)
        actions.youtube.upload(form)
        XCTAssertTrue(door.started.isEmpty)
        form.madeForKids = false
        form.title = " "
        XCTAssertNotNil(form.missing)
        form.title = "Hall"
        actions.youtube.upload(form)
        XCTAssertEqual(door.started.map(\.channel), ["Maya Rao"])
        XCTAssertNil(uploads.card)
        // Before the job is listed the row already says it is going.
        XCTAssertEqual(uploads.dress(row()).youtube?.state, .waiting)
    }

    func testNotSignedInAndNotConnectedSayTheOneStep() {
        door.account = RoomYouTubeAccount()
        actions.youtube.open(take.path)
        XCTAssertEqual(uploads.card?.stage, .signedOut)
        door.account = RoomYouTubeAccount(signedIn: true, known: true)
        actions.youtube.open(take.path)
        // Until the channels have been asked for again.
        XCTAssertEqual(uploads.card?.stage, .checking)
        door.account.connecting = true
        XCTAssertEqual(uploads.card?.stage, .connect(waiting: true))
    }

    func testOpeningWithNoChannelConnectsAtOnce() async {
        door.account = RoomYouTubeAccount(signedIn: true, known: true)
        actions.youtube.open(take.path)
        for _ in 0..<50 where door.connects == 0 { await Task.yield() }
        XCTAssertEqual(door.connects, 1)
    }

    func testStopAsksFirstAndCopyAndOpenUseTheLink() {
        door.videos[take] = link("abc123")
        actions.youtube.copyLink(take.path)
        actions.youtube.openVideo(take.path)
        XCTAssertEqual(copied, ["https://youtu.be/abc123"])
        XCTAssertEqual(door.opened, [link("abc123").url])
        actions.youtube.stop(take.path)
        XCTAssertEqual(asked.map(\.button), ["Stop"])
        XCTAssertEqual(door.stopped, [take])
    }

    // MARK: Which video goes

    private func edit() throws {
        var document = RoomEditDocument()
        document.changes = [.init(kind: .remove, spans: [.init(start: 1, end: 2)])]
        XCTAssertTrue(RoomEditStore.save(document, for: take))
    }

    func testAnUneditedRecordingIsNotMadeAgain() async throws {
        let made = try await RoomYouTubeVideo.made(for: take) { _, _ in XCTFail("nothing to make") }
        XCTAssertNil(made)
    }

    func testAnEditedRecordingGoesEdited() async throws {
        try edit()
        let made = try await RoomYouTubeVideo.made(for: take) { _, to in try Data("edited".utf8).write(to: to) }
        let url = try XCTUnwrap(made)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "edited")
        try FileManager.default.removeItem(at: url)
    }

    func testAnEditThatCannotBeMadeSendsNothing() async throws {
        try edit()
        struct Full: Error {}
        do {
            _ = try await RoomYouTubeVideo.made(for: take) { _, _ in throw Full() }
            XCTFail("the original must never stand in")
        } catch {}
    }

    func testAnEditThatCannotBeReadBlocksTheCardAndTheUpload() async throws {
        let at = RoomEditStore.url(for: take)
        try FileManager.default.createDirectory(at: at.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not an edit".utf8).write(to: at)
        do {
            _ = try await RoomYouTubeVideo.made(for: take) { _, _ in }
            XCTFail("nothing may go")
        } catch {}
        actions.youtube.open(take.path)
        guard case .blocked = uploads.card?.stage else { return XCTFail("\(String(describing: uploads.card?.stage))") }
    }

    func testAnEditSavedOnTheWayStopsTheUpload() async throws {
        let token = RoomYouTubeVideo.unchanged(take, since: RoomYouTubeVideo.stamp(take)) { "t" }
        let first = try await token()
        XCTAssertEqual(first, "t")
        try edit()
        do {
            _ = try await token()
            XCTFail("it was edited")
        } catch { XCTAssertTrue(error is RoomYouTubeVideo.Changed) }
    }
}

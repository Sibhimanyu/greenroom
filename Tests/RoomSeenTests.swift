import AppKit
import XCTest

/// "Glass is only you, solid is everyone": the pill's rules and words, the owner of the choice on a stand-in for the
/// capture's list, a seeded walk over both, and what leaves a window others see. That the capture really leaves the
/// sheets over a shown window out needs a real screen share.
@MainActor final class RoomSeenTests: XCTestCase {

    /// The Mac's side: the list asked for, and one capture that applies it when the test says so.
    private final class Screen: RoomSeenScreen {
        var now: TimeInterval = 100
        var list: Set<Int> = []
        var everLetIn: Set<Int> = []
        var lets: Set<Int> = []
        var trying: Set<Int> = []
        var mayLet: Set<Int> { lets.union(trying) }
        var asked = 0
        var log: [String] = []
        weak var seen: RoomShareSeen?
        private var waiting: [(at: TimeInterval, body: @MainActor () -> Void)] = []

        func letIn(_ window: Int) { list.insert(window); everLetIn.insert(window); log.append("in \(window)") }
        func leaveOut(_ window: Int) { list.remove(window); log.append("out \(window)") }
        func askAgain() { asked += 1 }
        func after(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) { waiting.append((now + seconds, body)) }

        /// The capture's look: it reads the list, and may not have answered yet.
        func begin() { trying = list; seen?.captureChanged() }
        /// ScreenCaptureKit took the filter it was given, or refused it.
        func finish(_ works: Bool = true) {
            if works { lets = trying }
            trying = []
            seen?.captureChanged()
        }
        func apply() { begin(); finish() }
        func fail() { begin(); finish(false) }
        func stopCapture() { lets = []; trying = []; seen?.captureChanged() }

        func pass(_ seconds: TimeInterval) {
            let end = now + seconds
            while let next = waiting.enumerated().filter({ $0.element.at <= end }).min(by: { $0.element.at < $1.element.at }) {
                waiting.remove(at: next.offset)
                now = next.element.at
                next.element.body()
            }
            now = end
        }
    }

    private let whole = RoomSeenShare(sharing: true, wholeDisplay: true, goingOut: true)
    private let oneWindow = RoomSeenShare(sharing: true, wholeDisplay: false, goingOut: true)
    private let off = RoomSeenShare()

    private func made() -> (RoomShareSeen, Screen) {
        let screen = Screen()
        let seen = RoomShareSeen(screen: screen)
        screen.seen = seen
        return (seen, screen)
    }

    private func open(_ seen: RoomShareSeen, _ number: Int, _ screen: Screen) {
        seen.opened(number) { screen.log.append("told \(number) \($0.out ? "out" : "in place")") }
    }

    // MARK: The rule

    func testThePillIsThereOnlyWhileAWholeScreenIsGoingOut() {
        for share in [off, oneWindow, RoomSeenShare(sharing: true, wholeDisplay: true, goingOut: false)] {
            let look = RoomSeenRules.look(share, .init())
            XCTAssertNil(look.pill)
            XCTAssertEqual(look.glass, share.sharing, "the glass stays")
        }
        XCTAssertEqual(RoomSeenRules.look(whole, .init()), RoomSeenLook(pill: .onlyYou, glass: true, out: false))
        XCTAssertEqual(RoomSeenRules.look(whole, .init(chosen: true)), RoomSeenLook(pill: .showing, out: true))
        XCTAssertEqual(RoomSeenRules.look(whole, .init(chosen: true, lets: true, held: true)),
                       RoomSeenLook(pill: .everyone, out: true))
        XCTAssertEqual(RoomSeenRules.look(whole, .init(held: true)), RoomSeenLook(pill: .hiding, out: true))
        XCTAssertEqual(RoomSeenRules.look(whole, .init(held: true, late: true)), RoomSeenLook(pill: .stillShowing, out: true))
        XCTAssertEqual(RoomSeenRules.look(whole, .init(offers: false, chosen: true)),
                       RoomSeenLook(pill: nil, glass: true, out: false), "no pill: always hidden, always glass")
    }

    /// Whatever the facts: a window the capture holds is never glass and never "Only you".
    func testAHeldWindowIsNeverGlass() {
        for share in [off, oneWindow, whole] {
            for chosen in [false, true] {
                for late in [false, true] {
                    let look = RoomSeenRules.look(share, .init(chosen: chosen, held: true, late: late))
                    XCTAssertFalse(look.glass)
                    XCTAssertNotEqual(look.pill, .onlyYou)
                }
            }
        }
    }

    func testTheWords() {
        let words = { RoomSeenRules.words($0, pointed: $1) }
        XCTAssertEqual([words(.onlyYou, false), words(.onlyYou, true)], ["Only you", "Show everyone"])
        XCTAssertEqual([words(.everyone, false), words(.everyone, true)], ["Everyone sees this", "Hide"])
        XCTAssertEqual([words(.showing, false), words(.showing, true)], ["Showing\u{2026}", "Hide"])
        XCTAssertEqual([words(.hiding, false), words(.hiding, true)], ["Hiding\u{2026}", "Hiding\u{2026}"])
        XCTAssertEqual([words(.stillShowing, false), words(.stillShowing, true)], ["Still showing", "Try again"])
        XCTAssertEqual(RoomSeenRules.spokenValue(.everyone), "Everyone sees this")
    }

    // MARK: The presses, against the capture

    private func shown(_ number: Int = 7) -> (RoomShareSeen, Screen) {
        let (seen, screen) = made()
        seen.follow(whole)
        open(seen, number, screen)
        seen.press(number)
        screen.pass(RoomSeenRules.before)
        screen.apply()
        return (seen, screen)
    }

    func testEveryoneSeesThisOnlyOnceTheCaptureHasIt() {
        let (seen, screen) = made()
        seen.follow(whole)
        open(seen, 7, screen)
        screen.log = []
        seen.press(7)
        XCTAssertEqual(screen.log, ["told 7 out"], "the controls leave the window first")
        XCTAssertTrue(screen.list.isEmpty)
        screen.pass(RoomSeenRules.before)
        XCTAssertEqual(screen.log, ["told 7 out", "in 7"])
        XCTAssertEqual(seen.look(7).pill, .showing)
        screen.begin()
        XCTAssertEqual(seen.look(7).pill, .showing)
        screen.finish()
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .everyone, out: true))
    }

    // MARK: What the room keeps

    func testAWindowGoesBackToWhatItWasAcrossHidingSharesAndMeetings() {
        let (seen, screen) = made()
        let room = UUID()
        var kept: Set<String> = []
        func enter() { seen.follow(room: room, kept: kept.sorted()) { kept = $0 } }
        func settle() { screen.pass(RoomSeenRules.before); screen.apply(); screen.pass(RoomSeenRules.settle) }
        enter()
        seen.follow(whole)
        seen.opened(1, name: "faces") { _ in }
        XCTAssertEqual(seen.look(1).pill, .onlyYou, "never answered")
        seen.press(1); settle()
        XCTAssertEqual(kept, ["faces"])

        seen.closed(1); screen.apply()
        seen.opened(2, name: "faces") { _ in }
        seen.opened(3, name: "chat") { _ in }
        settle()
        XCTAssertEqual(seen.look(2).pill, .everyone, "hidden and shown again")
        XCTAssertEqual(seen.look(3).pill, .onlyYou, "each window has its own")

        seen.follow(off); screen.apply(); screen.pass(RoomSeenRules.settle)
        XCTAssertTrue(screen.list.isEmpty, "nothing is out with no share")
        seen.follow(whole); settle()
        XCTAssertEqual(seen.look(2).pill, .everyone, "the next share")

        seen.closed(2); seen.closed(3)
        seen.follow(off); seen.follow(room: nil, kept: []) { _ in XCTFail("nobody's to keep") }
        screen.apply()
        enter()
        seen.follow(whole)
        seen.opened(4, name: "faces") { _ in }
        settle()
        XCTAssertEqual(seen.look(4).pill, .everyone, "the next meeting")

        seen.press(4); settle()
        XCTAssertEqual(kept, [])
        seen.closed(4)
        seen.opened(5, name: "faces") { _ in }
        settle()
        XCTAssertEqual(seen.look(5).pill, .onlyYou, "taken back is kept too")
    }

    func testAPrivateLineTakesTheChatOffWithoutChangingTheAnswer() {
        let (seen, screen) = made()
        var kept: Set<String> = ["chat"]
        seen.follow(room: UUID(), kept: ["chat"]) { kept = $0 }
        seen.follow(whole)
        seen.opened(1, name: "chat") { _ in }
        screen.pass(RoomSeenRules.before); screen.apply()
        XCTAssertEqual(seen.look(1).pill, .everyone)
        seen.setAside(1)
        screen.apply(); screen.pass(RoomSeenRules.settle)
        XCTAssertEqual(seen.look(1).pill, .onlyYou, "and it does not come back by itself")
        XCTAssertEqual(kept, ["chat"])
    }

    func testHidingIsSaidUntilTheCaptureHasLetItGo() {
        let (seen, screen) = shown()
        screen.log = []
        seen.press(7)
        XCTAssertEqual(screen.log, ["out 7", "told 7 out"])
        screen.pass(3)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true), "no clock turns it glass")
        screen.apply()
        XCTAssertEqual(seen.look(7).pill, .hiding, "frames still on their way")
        screen.pass(RoomSeenRules.settle)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .onlyYou, glass: true))
        XCTAssertEqual(screen.log.last, "told 7 in place")
    }

    func testAFailureThenSuccess() {
        let (seen, screen) = shown()
        seen.press(7)
        screen.fail()
        screen.pass(2)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
        screen.apply()
        screen.pass(RoomSeenRules.settle)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .onlyYou, glass: true))
    }

    func testFailingForGoodSaysStillShowingAndNeverGlass() {
        let (seen, screen) = shown()
        seen.press(7)
        for _ in 0..<5 { screen.fail(); screen.pass(1) }
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .stillShowing, out: true))
        seen.press(7)   // try again
        XCTAssertEqual(screen.asked, 1)
        XCTAssertEqual(seen.look(7).pill, .hiding)
        for _ in 0..<60 { screen.fail(); screen.pass(1); XCTAssertFalse(seen.look(7).glass) }
        XCTAssertEqual(seen.look(7).pill, .stillShowing)
        XCTAssertTrue(screen.list.isEmpty)
    }

    func testQuickDoublePresses() {
        let (seen, screen) = made()
        seen.follow(whole)
        open(seen, 7, screen)
        seen.press(7)
        seen.press(7)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .onlyYou, glass: true), "never asked for: nothing to wait for")
        screen.pass(10)
        XCTAssertTrue(screen.everLetIn.isEmpty)
        seen.press(7)
        screen.pass(0.1)
        seen.press(7)
        seen.press(7)
        screen.pass(RoomSeenRules.before - 0.1)
        XCTAssertTrue(screen.everLetIn.isEmpty, "the older press\u{2019}s wait does nothing")
        screen.pass(1)
        screen.apply()
        seen.press(7)
        seen.press(7)   // a double click on Hide must not show it again
        XCTAssertTrue(screen.list.isEmpty)
        XCTAssertEqual(seen.look(7).pill, .hiding)
    }

    /// Hidden while the capture was taking the filter that has it: never glass in between.
    func testHiddenWhileTheCaptureWasStillTakingIt() {
        let (seen, screen) = made()
        seen.follow(whole)
        open(seen, 7, screen)
        seen.press(7)
        screen.pass(1)
        screen.begin()
        seen.press(7)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
        screen.finish()
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
        screen.apply()
        screen.pass(RoomSeenRules.settle)
        XCTAssertTrue(seen.look(7).glass)
    }

    func testTheShareStoppingMidwayStaysSolidWhileACaptureHasIt() {
        let (seen, screen) = shown()
        seen.follow(oneWindow)
        XCTAssertTrue(screen.list.isEmpty)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
        screen.stopCapture()
        screen.pass(RoomSeenRules.settle)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: nil, glass: true))

        let (other, its) = shown()
        other.follow(off)
        XCTAssertFalse(other.look(7).glass)
        its.stopCapture()
        its.pass(RoomSeenRules.settle)
        XCTAssertEqual(other.look(7), RoomSeenLook())
        other.follow(whole)
        its.pass(10)
        XCTAssertEqual(other.look(7).pill, .onlyYou, "a new share starts at Only you")
        XCTAssertTrue(its.list.isEmpty)
    }

    /// A capture that read the list before the window was taken off comes up with it.
    func testANewCaptureStartingWithAnOldList() {
        let (seen, screen) = shown()
        screen.stopCapture()
        screen.trying = screen.list   // the new one has read the list
        seen.captureChanged()
        seen.press(7)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
        screen.finish()
        screen.pass(2)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
        screen.apply()
        screen.pass(RoomSeenRules.settle)
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .onlyYou, glass: true))

        // And one that turns up with it after the window was already glass turns it solid again.
        screen.lets = [7]
        seen.captureChanged()
        XCTAssertEqual(seen.look(7), RoomSeenLook(pill: .hiding, out: true))
    }

    func testClosingOrPuttingBackNeedsNoWait() {
        let (seen, screen) = shown()
        open(seen, 8, screen)
        seen.closed(7)
        XCTAssertTrue(screen.list.isEmpty)
        open(seen, 9, screen)
        XCTAssertEqual(seen.look(9), RoomSeenLook(pill: .onlyYou, glass: true))
        XCTAssertEqual(seen.look(8).pill, .onlyYou)
    }

    // MARK: Glass on pop-outs

    func testPopOutsAreGlassForTheWholeShareAndSolidAfterIt() {
        let (seen, screen) = made()
        open(seen, 1, screen)
        XCTAssertFalse(seen.look(1).glass, "no share: solid")
        seen.follow(whole)
        XCTAssertTrue(seen.look(1).glass, "opened before the share")
        XCTAssertTrue(seen.look(2).glass, "glass before it is even known, so from its first frame")
        open(seen, 2, screen)
        XCTAssertTrue(seen.look(2).glass)
        seen.closed(2)
        open(seen, 3, screen)
        XCTAssertTrue(seen.look(3).glass, "put back and popped out again")
        seen.follow(off)
        XCTAssertEqual([1, 3, 4].map { seen.look($0).glass }, [false, false, false])
    }

    // MARK: The walk

    /// Random opens, closes, presses, share changes, captures that answer, refuse or stop, and waits. After every
    /// step: only a window opened with a pill is ever let in (so never the sheets over it), and one the capture has or
    /// may have is solid, with its controls away, and never says "Only you".
    func testRandomPressesKeepTheRules() {
        for seed in 1...400 {
            var dice = UInt64(seed)
            func roll(_ sides: Int) -> Int {
                dice = dice &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((dice >> 33) % UInt64(sides))
            }
            let (seen, screen) = made()
            var open: Set<Int> = [], next = 0, pilled: Set<Int> = []
            var looks: [Int: RoomSeenLook] = [:], story: [String] = []
            for _ in 0..<80 {
                switch roll(7) {
                case 0:
                    next += 1
                    let n = next
                    open.insert(n); pilled.insert(n)
                    seen.opened(n) { looks[n] = $0 }
                    story.append("open \(n)")
                case 1:
                    if let n = open.sorted().first { seen.closed(n); open.remove(n); looks[n] = nil; story.append("close \(n)") }
                case 2:
                    if !open.isEmpty { let n = open.sorted()[roll(open.count)]; seen.press(n); story.append("press \(n)") }
                case 3:
                    let share = [off, whole, whole, whole, oneWindow][roll(5)]
                    seen.follow(share)
                    story.append("share \(share.sharing) \(share.wholeDisplay)")
                case 4:
                    screen.begin(); story.append("capture reads")
                case 5:
                    let how = roll(4)
                    if how == 0 { screen.stopCapture() } else { screen.finish(how > 1) }
                    story.append("capture \(how)")
                default:
                    let seconds = [0.1, 0.3, 1, 6][roll(4)]
                    screen.pass(seconds)
                    story.append("wait \(seconds)")
                }
                let told = story.suffix(14).joined(separator: ", ")
                XCTAssertTrue(screen.everLetIn.isSubset(of: pilled), told)
                XCTAssertTrue(screen.list.isSubset(of: open), told)
                if !seen.share.offered { XCTAssertTrue(screen.list.isEmpty, told) }
                for n in open {
                    let look = seen.look(n)
                    XCTAssertEqual(looks[n], look, "\(n) was not told: \(told)")
                    if screen.mayLet.contains(n) { XCTAssertTrue(!look.glass && look.out && look.pill != .onlyYou, told) }
                    if look.pill == .everyone { XCTAssertTrue(screen.lets.contains(n), told) }
                    XCTAssertEqual(look.glass, seen.share.sharing && !look.out, told)
                }
                if testRun?.failureCount ?? 0 > 0 { return XCTFail("seed \(seed)") }
            }
        }
    }

    // MARK: What the others never see

    func testAShownChatHasNothingPrivate() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        var open = RoomChatLine(id: "1", name: "Maya", text: "Can you show the last slide?")
        var secret = RoomChatLine(id: "2", name: "Omar", text: "Between us")
        secret.privateWith = "Omar"
        open.toEveryone = true
        open.canReply = true
        model.chat = [open, secret]
        model.chatPanel = RoomChatPanel(preview: "Omar, to you: Between us", to: RoomChatPerson(id: "zoom:1", name: "Omar"),
                                        people: [RoomChatPerson(id: "zoom:1", name: "Omar")],
                                        replyingTo: RoomChatReply(id: "2", name: "Omar", snippet: "Between us"),
                                        problem: RoomChatRules.refusedWords("Omar"))
        let shown = RoomSeenRules.forEveryone(model)
        XCTAssertEqual(shown.chat.map(\.id), ["1"])
        XCTAssertNil(shown.chatPanel.to)
        XCTAssertNil(shown.chatPanel.replyingTo)
        XCTAssertNil(shown.chatPanel.problem)
        XCTAssertNil(shown.chatPanel.preview)
        XCTAssertTrue(shown.chatPanel.people.isEmpty, "no menu to write to one person")

        model.chatPanel.replyingTo = RoomChatReply(id: "1", name: "Maya", snippet: "Can you")
        model.chatPanel.problem = RoomChatRules.notSentWords
        let kept = RoomSeenRules.forEveryone(model).chatPanel
        XCTAssertEqual(kept.replyingTo?.id, "1")
        XCTAssertEqual(kept.problem, RoomChatRules.notSentWords)
    }

    private func line(_ id: String, _ name: String, _ text: String, everyone: Bool? = nil, quote: String? = nil) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: name, text: text)
        if let everyone { line.toEveryone = everyone }
        line.quote = quote
        return line
    }

    /// Panelist-only and waiting-room messages name nobody in `privateWith`: only "to everyone" keeps a line.
    func testOnlyWhatIsKnownToBeForEveryoneStays() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        model.chat = [line("all", "Maya", "Good morning", everyone: true),
                      line("panel", "Co-host", "Panelists only: start in five", everyone: false),
                      line("waiting", "Ravi", "I am still waiting to come in", everyone: false),
                      line("unknown", "Omar", "Nobody said who this went to")]
        model.chatPanel.replyingTo = RoomChatReply(id: "panel", name: "Co-host", snippet: "Panelists only")
        let shown = RoomSeenRules.forEveryone(model)
        XCTAssertEqual(shown.chat.map(\.id), ["all"])
        XCTAssertNil(shown.chatPanel.replyingTo)
    }

    func testAQuoteStaysOnlyWhenEveryoneHasTheWords() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        let long = String(repeating: "slide ", count: 30)
        var mine = line("mine", "You", "We start at ten.", everyone: true)
        mine.mine = true
        model.chat = [line("a", "Maya", "Can you see them?\nThe last two", everyone: true), mine,
                      line("long", "Maya", long, everyone: true),
                      line("b", "Omar", "Yes", everyone: true, quote: "Maya: Can you see them? The last two"),
                      line("c", "Omar", "Ok", everyone: true, quote: "Host: We start at ten."),
                      line("d", "Omar", "Ok", everyone: true, quote: "Maya: " + String(long.prefix(79)) + "\u{2026}"),
                      line("e", "Omar", "Ok", everyone: true, quote: "Ravi: I am still waiting to come in"),
                      line("f", "Omar", "Ok", everyone: true, quote: "Ravi: We start at ten."),
                      line("p", "Ravi", "I am still waiting to come in", everyone: false)]
        let quotes = Dictionary(uniqueKeysWithValues: RoomSeenRules.forEveryone(model).chat.map { ($0.id, $0.quote) })
        XCTAssertNotNil(quotes["b"] ?? nil)
        XCTAssertNotNil(quotes["c"] ?? nil)
        XCTAssertNotNil(quotes["d"] ?? nil)
        XCTAssertNil(quotes["e"] ?? nil, "a hidden line\u{2019}s words and name")
        XCTAssertNil(quotes["f"] ?? nil, "the words are public, the name is not theirs")
    }

    /// Each source says which of its lines went to everyone.
    func testEverySourceSaysWhatWentToEveryone() throws {
        let chat = try source("Live/LiveRoomChat.swift") + source("Live/LiveRoomChat+Replies.swift")
        let call = try source("Live/RoomCallChat.swift")
        XCTAssertTrue(call.contains("line.toEveryone = message.toEveryone && message.privateTo == nil"), "the call")
        let files = try source("Live/RoomChatWays.swift")
        XCTAssertTrue(files.contains("line.toEveryone = item.to == nil"), "pictures and videos")
        XCTAssertEqual(chat.components(separatedBy: "line.toEveryone = true").count, 2, "your own line, kept here")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let direct = try String(contentsOf: root.appendingPathComponent("App/GuestLink/CoordinatorController+OneLink.swift"), encoding: .utf8)
        XCTAssertTrue(direct.contains("shown.toEveryone = !said.isPrivate"), "guests in the browser")
    }

    // MARK: Another display

    func testAnotherDisplayStartsEveryWindowAtOnlyYou() {
        let (seen, screen) = made()
        var share = whole
        share.display = "A|A"
        seen.follow(share)
        open(seen, 1, screen)
        open(seen, 2, screen)
        seen.press(1)
        seen.press(2)
        screen.pass(RoomSeenRules.before)
        screen.apply()
        XCTAssertEqual(seen.look(1).pill, .everyone)

        share.display = "B|A"
        seen.follow(share)
        XCTAssertTrue(seen.chosen.isEmpty)
        XCTAssertTrue(screen.list.isEmpty)
        XCTAssertEqual(seen.look(1).pill, .hiding, "the old capture still has it")
        XCTAssertFalse(seen.look(2).glass)
        screen.apply()
        screen.pass(RoomSeenRules.settle)
        XCTAssertEqual(seen.look(1).pill, .onlyYou)

        // The new capture comes on air: nothing to hide, and a window shown meanwhile is hidden again.
        seen.press(1)
        screen.pass(RoomSeenRules.before)
        share.display = "B|B"
        seen.follow(share)
        XCTAssertTrue(screen.list.isEmpty)
    }

    // MARK: The sheets follow their window without being its children

    /// Unshown windows, and stand-ins for ordering: nothing reaches the screen.
    @MainActor private final class Following {
        var pressed = false
        var visible = true
        var log: [String] = []
        private func window(_ rect: NSRect) -> NSPanel {
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            return panel
        }
        lazy var shown = window(NSRect(x: -5000, y: -5000, width: 300, height: 400))
        lazy var edge = window(.zero)
        lazy var controls = window(.zero)
        var names: [Int: String] { [shown.windowNumber: "window", edge.windowNumber: "edge", controls.windowNumber: "controls"] }
        lazy var follow = RoomSeenFollow(
            above: { [unowned self] sheet, under in log.append("\(names[sheet.windowNumber]!) over \(names[under]!)") },
            away: { [unowned self] sheet in log.append("\(names[sheet.windowNumber]!) away") },
            pressed: { [unowned self] in pressed }, visible: { [unowned self] _ in visible })
        func hold() {
            follow.hold(shown, sheets: [edge, controls]) { [unowned self] frame in edge.setFrame(frame, display: false) }
        }
        func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: shown) }
        func taken() -> [String] { defer { log = [] }; return log }
    }

    private let over = ["edge over window", "controls over edge"]
    private let gone = ["edge away", "controls away"]

    func testNoSheetOverAShownWindowHasAParent() {
        let f = Following()
        f.hold()
        XCTAssertEqual(f.taken(), over)
        for sheet in [f.edge, f.controls] {
            XCTAssertNil(sheet.parent)
            XCTAssertNil(sheet.sheetParent)
            XCTAssertNil(sheet.tabbedWindows)
        }
        XCTAssertTrue(f.shown.childWindows?.isEmpty ?? true)
        XCTAssertNil(f.shown.attachedSheet)
        XCTAssertEqual(f.edge.frame, f.shown.frame)
        f.follow.end()
    }

    func testTheSheetsArePutAwayWhileTheWindowIsDraggedOrResized() {
        let f = Following()
        f.hold()
        _ = f.taken()
        for start in [NSWindow.willMoveNotification, NSWindow.willStartLiveResizeNotification, NSWindow.didMoveNotification] {
            f.pressed = true
            f.post(start)
            XCTAssertEqual(f.taken(), gone, start.rawValue)
            f.post(NSWindow.didResizeNotification)
            f.follow.letGo()
            XCTAssertTrue(f.follow.dragging, "the button is still down")
            XCTAssertFalse(f.taken().contains("edge over window"))
            f.shown.setFrameOrigin(NSPoint(x: -4000, y: -4000))
            _ = f.taken()
            f.pressed = false
            f.follow.letGo()
            XCTAssertEqual(f.taken(), over)
            XCTAssertEqual(f.edge.frame, f.shown.frame)
        }
        // Moved by code, no button: they go along at once.
        f.post(NSWindow.didMoveNotification)
        XCTAssertEqual(f.taken(), over)
        f.follow.end()
    }

    func testTheSheetsGoWhenTheWindowDoes() {
        let f = Following()
        f.hold()
        _ = f.taken()
        f.visible = false
        f.post(NSWindow.didChangeOcclusionStateNotification)
        XCTAssertEqual(f.taken(), gone)
        f.visible = true
        f.post(NSWindow.didBecomeKeyNotification)
        XCTAssertEqual(f.taken(), over)
        f.post(NSWindow.willCloseNotification)
        XCTAssertEqual(f.taken(), gone)
        f.post(NSWindow.didMoveNotification)
        XCTAssertEqual(f.taken(), [], "no longer watched")
    }

    func testNothingTiesTheSheetsToTheWindow() throws {
        for file in ["Live/RoomSeenOverlay.swift", "Live/RoomSeenFollow.swift", "Live/RoomChatWindow.swift"] {
            let text = try source(file)
            for tie in ["addChildWindow", "beginSheet", "beginCriticalSheet", "addTabbedWindow", ".parent ="] {
                XCTAssertFalse(text.contains(tie), "\(file): \(tie)")
            }
        }
    }

    func testAShownListOfParticipantsHasOnlyWhoIsHere() {
        let knock = RoomKnock(id: "k", name: "Ravi", detail: "ravi@example.com")
        var model = SampleRoomStore(state: "room-remote-people").current!
        model.knocks = [knock]
        model.waiting = [knock]
        model.people.append(RoomPerson(id: "zoom:9", name: "Maya", tint: .wheat, place: "Moderator link sent", isRemote: true,
                                       menu: [.message, .remove]))
        model.people.append(RoomPerson(id: "zoom:10", name: "Gone", tint: .wheat, place: "Away", away: RoomPersonAway()))
        let shown = RoomSeenRules.listForEveryone(model)
        XCTAssertTrue(shown.knocks.isEmpty && shown.waiting.isEmpty && shown.invited.isEmpty)
        XCTAssertFalse(shown.nobodyHasJoined, "no link to copy")
        XCTAssertEqual(shown.people.first { $0.id == "zoom:9" }?.place, "Participant")
        XCTAssertNil(shown.people.first { $0.id == "zoom:10" })
        XCTAssertTrue(shown.people.allSatisfy { $0.menu == nil })
    }

    func testAPressOnGlassIsTheWindows() throws {
        XCTAssertTrue(try source("Live/RoomFrost.swift").contains("window.ignoresMouseEvents = false"))
    }

    func testAWindowMovesByItsTopRowAndAPictureWindowByAllOfIt() {
        let size = CGSize(width: 300, height: 400)
        func begins(_ x: CGFloat, _ y: CGFloat, _ anywhere: Bool = false) -> Bool {
            RoomWindowDragRules.begins(at: CGPoint(x: x, y: y), in: size, anywhere: anywhere)
        }
        XCTAssertTrue(begins(40, 371), "the title")
        XCTAssertFalse(begins(40, 200), "a list scrolls and its words are chosen")
        XCTAssertTrue(begins(40, 200, true))
        XCTAssertFalse(begins(40, 398), "the edge resizes it")
        XCTAssertFalse(begins(2, 200, true))
        XCTAssertFalse(begins(269, 371, true), "Close is only ever pressed, though the pointer slips")
        let pill = CGRect(x: 150, y: 12, width: 138, height: 34)
        XCTAssertFalse(RoomWindowDragRules.begins(at: CGPoint(x: 160, y: 371), in: size, anywhere: true, controls: pill))
        XCTAssertTrue(RoomWindowDragRules.begins(at: CGPoint(x: 140, y: 371), in: size, anywhere: true, controls: pill))
    }

    // MARK: Wiring, read from the source

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/" + path), encoding: .utf8)
    }

    /// The sheets over a shown window are never given to the owner, which alone adds to the capture's list.
    func testTheSheetsOverAShownWindowAreNeverOnTheList() throws {
        let overlay = try source("Live/RoomSeenOverlay.swift")
        XCTAssertFalse(overlay.contains("ShareVisibleWindows"))
        XCTAssertFalse(overlay.contains("RoomFrost"))
        let window = try source("Live/RoomChatWindow.swift")
        XCTAssertEqual(window.components(separatedBy: "seen.opened(").count, 2)
        XCTAssertTrue(window.contains("number = made.windowNumber"), "the window's own number, not a sheet's")
    }

    /// Which windows have the pill.
    func testOnlyPeopleChatQuestionsAndFacesHaveThePill() throws {
        let window = try source("Live/RoomChatWindow.swift")
        XCTAssertEqual(window.components(separatedBy: "offersSeen: true").count - 1, 4)
        for kind in ["static let chat ", "static let people ", "static let questions ", "static let faces "] {
            let from = try XCTUnwrap(window.range(of: kind))
            let upTo = window[from.upperBound...].range(of: "static let ")?.lowerBound ?? window.endIndex
            XCTAssertTrue(window[from.upperBound..<upTo].contains("offersSeen: true"), kind)
        }
        XCTAssertFalse(try source("Live/LiveRoomRecordingView.swift").contains("offersSeen"))
    }

    /// The capture says what it lets in at its start, after each change, and when it ends.
    func testTheCaptureRecordsWhatItLetsIn() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let capture = try String(contentsOf: root.appendingPathComponent("App/Stage/StageScreenSource.swift"), encoding: .utf8)
        let change = try XCTUnwrap(capture.range(of: "try await running.updateContentFilter(filter)"))
        XCTAssertTrue(capture[change.upperBound...].contains("setCapture($0, .init(lets: lets))"))
        XCTAssertEqual(capture.components(separatedBy: "forgetList()\n").count - 1, 4,
                       "failed start, stopped while starting, ended by macOS, released")
        XCTAssertTrue(capture.contains("ShareVisibleWindows.setCapture(key, nil) }\n        }"), "stopped")
    }

    func testOneGlassForEveryWindowAndTheBar() throws {
        XCTAssertTrue(try source("Kit/RoomsFrost.swift").contains(".opacity(0.04)"))
        XCTAssertTrue(try source("Live/RoomFrost.swift").contains("backdrop: backdrop(window)"))
    }
}

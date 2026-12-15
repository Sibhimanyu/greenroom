//
//  SourceScanTests.swift
//  GreenroomTests
//
//  Rules that live in DESIGN.md and AGENTS.md, checked against the App/ sources
//  on disk. Each failure names file:line. The scanner is deliberately small:
//  one lexer that splits a file into code (comments and string contents
//  blanked) and string-literal segments, then one regex per rule.
//
//  Allow-lists name a file and a snippet of the line, each with a reason. An
//  entry that no longer matches anything fails too, so the lists stay honest.
//  `knownDrift` entries are real violations found when the scan was added
//  (2026-11-26): they are listed so the scan can go green, and should be fixed
//  and removed, never added to.
//
import XCTest

final class SourceScanTests: XCTestCase {

    // MARK: Rule 1: raw RGB colours in App/UI

    /// DESIGN.md: colour comes from tokens. The tokens (`Brand`, `StageFrame.ink`)
    /// live outside App/UI, in App/GreenroomApp.swift and App/Stage/StageFrame.swift.
    func testNoRawRGBColoursInUI() throws {
        let rule = try NSRegularExpression(pattern: #"(?<![A-Za-z])(NS)?Color\((red|calibratedRed):"#)
        let allowed: [Allowance] = [
            Allowance("App/UI/PreviewModeViews.swift", "Color(red: StageFrame.ink.red",
                      "bridges the --ink token (StageFrame.ink) into SwiftUI; no raw value"),
        ]
        let knownDrift: [Allowance] = [
            Allowance("App/UI/WhiteboardViews.swift", "Color(red: 1, green: 0.29, blue: 0.31)",
                      "DRIFT: whiteboard close badge, a hand-picked red; should be a system red"),
            Allowance("App/UI/DockHint.swift", "static let stage = Color(red: 0.11",
                      "DRIFT: the hint pictures' dark stage, near but not --ink; should use StageFrame.ink"),
            Allowance("App/UI/DockHint.swift", "Color(red: 0.2, green: 0.25, blue: 0.3)",
                      "DRIFT: the hint whiteboard's ink stroke, a hand-picked grey"),
        ]
        try check(under: "App/UI", rule: rule, allowed: allowed + knownDrift, what: "raw RGB colour; use a token (DESIGN.md)") { $0.codeLines }
    }

    // MARK: Rule 2: "class" in UI strings

    /// UI words say meeting or everyone, never class (AGENTS.md, Rules that bite).
    func testNoClassInUIStrings() throws {
        let rule = try NSRegularExpression(pattern: #"\bclass(es)?\b"#, options: [.caseInsensitive])
        let allowed: [Allowance] = [
            Allowance("App/UI/SessionTitleSuggester.swift", #""class", "lesson""#,
                      "stopwords dropped from transcripts when suggesting a title; never shown"),
            Allowance("App/UI/Tiles.swift", #"ForEach(["Class", "Talk"]"#,
                      "sample labels in the #Preview canvas; not in the app"),
        ]
        try check(under: "App/UI", rule: rule, allowed: allowed, what: "\"class\" in a UI string; say meeting or everyone") { $0.literals }
    }

    // MARK: Rule 3: one place sets sharingType

    /// Nothing assigns `sharingType` (the camera bubble was the one window that did, R54).
    /// Client secrets never go into the public repo (GitHub push protection blocked 1.10.5's
    /// first push, 2026-11-26). The Google desktop secret comes from ~/.greenroom-google-oauth-secret
    /// at build time into Contents/Resources/GoogleOAuth.plist (project.yml).
    func testNoGoogleClientSecretInSources() throws {
        let rule = try NSRegularExpression(pattern: "GOCSPX-[A-Za-z0-9_-]{10,}")
        for dir in ["App", "Tests", "scripts", "docs"] {
            let base = Self.root.appendingPathComponent(dir)
            guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walk where ["swift", "sh", "plist", "html", "js", "md", "yml"].contains(url.pathExtension) {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                if rule.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                    XCTFail("a Google client secret is in \(url.path); it belongs in ~/.greenroom-google-oauth-secret")
                }
            }
        }
    }

    func testSharingTypeIsAssignedInOneFile() throws {
        let rule = try NSRegularExpression(pattern: #"\.sharingType\s*=(?!=)"#)
        // R54: nothing assigns it any more (the camera bubble was the one window that did). The Stage console is a page of
        // the main window now (stage-mode S10.7), which Greenroom's capture filter already leaves out.
        let allowed: [Allowance] = []
        try check(under: "App", rule: rule, allowed: allowed, what: "sharingType assigned") { $0.codeLines }
    }

    // MARK: Rule 4: exact rect equality in App/Layout

    /// Rects come out of floating-point arithmetic, so `==` on them is a trap.
    /// Use `isClose(to:)` (UnitRect), `LayoutGeometry.same` or
    /// `LayoutResolver.differs(_:from:)` (CGRect). Only `==` is scanned, where
    /// an operand's name ends in rect or frame; `!=` guards that skip a no-op
    /// write are exact on purpose and are not flagged.
    func testNoExactRectEqualityInLayout() throws {
        // A dotted path whose last part is `rect`/`frame` or ends in `Rect`/`Frame`
        // (so `isCorrect` and `frameCount` stay out).
        let operand = #"(?:[\w$]+[?!]?(?:\[[^\]]*\])?\.)*(?:\w*(?:Rect|Frame)|rect|frame)"#
        let rule = try NSRegularExpression(pattern:
            #"(?:(?<![\w.$])"# + operand + #"\s*==(?!=))|(?:(?<![=!<>])==\s*"# + operand + #"(?![\w.\[(]|[?!]\.))"#)
        let knownDrift: [Allowance] = [
        ]
        try check(under: "App/Layout", rule: rule, allowed: knownDrift, what: "exact == on rects; use a tolerance helper") { $0.codeLines }
    }

    // MARK: Rule 5: the owner's video changes only through the camera state

    /// One camera button (R6.6): every control that turns the owner's camera on or off goes through
    /// the camera state (`CoordinatorController.setLiveCameraState`). Zoom's own video mute for the
    /// owner (`setMyVideo`) left the state saying one thing and the meeting seeing another.
    ///
    /// R49 (owner, 2026-11-26, option A): exactly one call is allowed, Stop video's own path. Stop video
    /// is not a camera state: it is Zoom's full video off (nothing is sent, not even the screen), and
    /// the UI reads it back from Zoom's video-status callback, so the state and the meeting cannot
    /// disagree. Every other control still goes through the camera state.
    func testOwnVideoIsNeverMutedBehindTheCameraState() throws {
        let rule = try NSRegularExpression(pattern: #"\.setMyVideo\("#)
        let allowed: [Allowance] = [
            Allowance("App/CoordinatorController+StopVideo.swift", "zoomChatClient.setMyVideo(on:",
                      "Stop video (R49): Zoom's own video mute, read back from its video-status callback"),
        ]
        try check(under: "App", rule: rule, allowed: allowed, what: "Zoom's own video mute; use the camera state") { $0.codeLines }
        // Exactly one call site, not one file of them.
        var hits: [String] = []
        for (path, lexed) in try sources(under: "App") {
            for (line, chunk) in lexed.codeLines
            where rule.firstMatch(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)) != nil {
                hits.append("\(path):\(line)")
            }
        }
        XCTAssertEqual(hits.count, 1, "one Stop video call site, found: \(hits)")
    }

    // MARK: Rule 7: Center Stage is macOS's

    /// Spec: studio-recording R118 (owner, 2026-12-15): Center Stage is always off for Greenroom unless macOS (Control
    /// Centre) turns it on. Greenroom never writes `isCenterStageEnabled` or `centerStageControlMode`.
    func testGreenroomNeverSetsCenterStage() throws {
        let rule = try NSRegularExpression(pattern: #"\b(isCenterStageEnabled|centerStageControlMode)\s*=[^=]"#)
        try check(under: "App", rule: rule, allowed: [], what: "Center Stage is macOS's to turn on or off (R118)") { $0.codeLines }
        let probe = Lexed("AVCaptureDevice.centerStageControlMode = .app\nAVCaptureDevice.isCenterStageEnabled = true\nlet on = AVCaptureDevice.isCenterStageEnabled == true")
        let hits = probe.codeLines.filter { rule.firstMatch(in: $0.text, range: NSRange($0.text.startIndex..., in: $0.text)) != nil }
        XCTAssertEqual(hits.map(\.line), [1, 2], "the guard catches both writes and not a read")
    }

    /// Spec: studio-recording R124 (crash 2026-12-15): a switcher writes its choice with no animation and slides its
    /// own pill locally. A `withAnimation` around the write animated everything the choice changed, Home's window
    /// minimum included, and SwiftUI then animated the window against Greenroom's own resize until AppKit stopped the app.
    func testSwitchersWriteTheirChoiceUnanimated() throws {
        let rule = try NSRegularExpression(pattern: #"withAnimation[^{]*\{\s*selection\s*=[^=]"#)
        try check(under: "App", rule: rule, allowed: [
            Allowance("App/UI/LayoutSettingsTab.swift", "withAnimation(anim) { selection = existing.id }",
                      "the layout editor's own piece selection; it sizes nothing outside the editor"),
        ], what: "write the selection plainly and animate the pill with .animation(_:value:) (R124)") { $0.codeLines }
    }

    /// Spec: studio-recording R124: the main window's held minimum changes only through `holdMinimum`, which never
    /// animates, so SwiftUI never animates the window's size against `resizeWindow`.
    func testTheWindowMinimumIsHeldInOnePlace() throws {
        let rule = try NSRegularExpression(pattern: #"\bheldMin(Width|Height)\s*=[^=]"#)
        try check(under: "App", rule: rule, allowed: [
            Allowance("App/UI/ContentView.swift", "width != heldMinWidth { heldMinWidth = width }", "holdMinimum itself"),
            Allowance("App/UI/ContentView.swift", "height != heldMinHeight { heldMinHeight = height }", "holdMinimum itself"),
        ], what: "change the window minimum with holdMinimum, never directly (R124)") { $0.codeLines }
    }

    // MARK: Rule 6: secrets never go into UserDefaults

    /// Secrets live in the Keychain (SecretStore, owner 2026-11-26). Only the
    /// one-time migration in SecretStore.swift still names the old
    /// "secret_" slots, to read and delete them. Flags any UserDefaults write
    /// (`set`, `setValue`, `@AppStorage`) whose line names a key that looks like
    /// a secret, and any "secret_" string, anywhere else in App/.
    func testSecretsAreNeverWrittenToUserDefaults() throws {
        for (path, lexed) in try sources(under: "App") where path != "App/Zoom/SecretStore.swift" {
            let lines = lexed.source.components(separatedBy: "\n")
            for line in try Self.secretDefaultsWrites(lexed) {
                let raw = lines[line - 1].trimmingCharacters(in: .whitespaces)
                // The settings catalog names the old slots, to classify them.
                if path == "App/Settings/SettingsCatalog.swift" && raw.hasPrefix(#"excluded("secret_*""#) { continue }
                fail("\(path):\(line): a secret written to UserDefaults; use SecretStore: \(raw)", path: path, line: line)
            }
        }
    }

    /// The scan itself catches the old SecretStore and the usual spellings.
    func testSecretScanCatchesDefaultsWrites() throws {
        let src = """
        defaults.set(value, forKey: "secret_\\(key)")
        UserDefaults.standard.set(token, forKey: "youtubeRefreshToken")
        defaults.set(x, forKey: Self.clientSecretKey)
        @AppStorage("zoomClientSecret") var s = ""
        defaults.set(name, forKey: "userDisplayName")
        SecretStore.set(refresh, forKey: "youtubeRefreshToken")
        // defaults.set(v, forKey: "secret_x") in a comment
        """
        XCTAssertEqual(try Self.secretDefaultsWrites(Lexed(src)), [1, 2, 3, 4])
    }

    /// Lines that write a secret-looking key into UserDefaults, or name a
    /// "secret_" slot at all.
    static func secretDefaultsWrites(_ lexed: Lexed) throws -> [Int] {
        let secretName = try NSRegularExpression(pattern: #"secret_|refreshtoken|clientsecret"#, options: [.caseInsensitive])
        let defaultsWrite = try NSRegularExpression(
            pattern: #"(?:\bdefaults|UserDefaults\.standard|\bstandard|\bud)\s*\??\.\s*set(?:Value)?\(|@AppStorage\("#)
        let literals = Dictionary(grouping: lexed.literals, by: \.line)
        let range = { (s: String) in NSRange(s.startIndex..., in: s) }
        var out: [Int] = []
        for (line, code) in lexed.codeLines {
            let text = (literals[line] ?? []).map(\.text).joined(separator: " ")
            let both = code + " " + text
            let writes = defaultsWrite.firstMatch(in: code, range: range(code)) != nil
                && secretName.firstMatch(in: both, range: range(both)) != nil
            if writes || text.range(of: "secret_", options: .caseInsensitive) != nil { out.append(line) }
        }
        return out
    }

    // MARK: The lexer, tested on its own

    func testLexerSeparatesCodeCommentsAndStrings() {
        let src = """
        let a = "one class" // a class comment
        /* class Color(red: 1) */ class Foo {}
        let b = "x \\(f("inner class")) y"
        let c = #"raw "class" here"#
        let d = \"""
            many
            class lines
            \"""
        """
        let s = Lexed(src)
        XCTAssertEqual(s.literals.map(\.text), ["one class", "x ", "inner class", " y", #"raw "class" here"#, "    many", "    class lines"])
        XCTAssertEqual(s.literals.map(\.line), [1, 3, 3, 3, 4, 6, 7])
        XCTAssertFalse(s.code[0].contains("class"), s.code[0])
        XCTAssertFalse(s.code[1].contains("Color"), s.code[1])
        XCTAssertTrue(s.code[1].contains("class Foo"), s.code[1])
        XCTAssertTrue(s.code[2].contains("f("), s.code[2])
        XCTAssertEqual(s.code.count, 8)
    }

    // MARK: Rule: a faded button says what is missing

    /// DESIGN.md "A faded button says what is missing": a bare `.disabled(` swallows the press and tells the person
    /// nothing. A button that cannot run uses `.unavailable(because:)` with a reason from `ButtonReasons`. A
    /// `.disabled(` that stays needs an entry here saying why it is fine (busy with progress, a menu item, a field,
    /// the reason written beside it). `Unavailable.swift` is the one place that uses it for the modifier itself.
    func testADisabledButtonIsEitherUnavailableOrExplained() throws {
        let rule = try NSRegularExpression(pattern: #"\.disabled\("#)
        let allowed: [Allowance] = [
            Allowance("App/UI/Unavailable.swift", ".disabled(reason != nil)", "the modifier itself: the content stays inert under the press layer"),
            Allowance("App/UI/ZoomBarView.swift", ".disabled(!enabled)",
                      "meeting control outside a meeting: the whole bar is inert and Home says no meeting is up"),
            Allowance("App/UI/ZoomGuideStep.swift", ".disabled(isChecking)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/ZoomRecordingGroupView.swift", ".disabled(!model.voiceEnabled)",
                      "text field, picker, toggle or slider, not a button"),
            Allowance("App/UI/SettingsKit.swift", ".disabled(hidden)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/SessionDetailContent.swift", ".disabled(!canUndo)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/SessionDetailContent.swift", ".disabled(!canRedo)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/SessionDetailContent.swift", ".disabled(true)",
                      "toolbar item: a popover cannot anchor reliably on a toolbar button; its tooltip says Nothing to save yet"),
            Allowance("App/UI/SessionDetailContent.swift", ".disabled(!model.canRename)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/UI/SessionDetailContent.swift", ".disabled(!model.canTrash)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/UI/SessionDetailContent.swift", ".disabled(!model.youtubeConnected)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/UI/MeetingBarContent.swift", ".disabled(!s.inMeeting)",
                      "meeting control outside a meeting: the whole bar is inert and Home says no meeting is up"),
            Allowance("App/UI/AccountSettingsTab.swift", ".disabled(!allowed)",
                      "internal-only Thriveni button, shown to a few people"),
            Allowance("App/UI/Segmented.swift", "label(option).tag(option).disabled(!segmentEnabled(option))",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/UI/RecordingChrome.swift", ".disabled(coordinator.takeBusy)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/SessionFinishedCard.swift", ".disabled(coordinator.youtubeUploadProgress != nil)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/MeetingSheetKit.swift", ".disabled(!enabled)",
                      "the reason is already written right next to it"),
            Allowance("App/UI/MeetingSheetKit.swift", ".disabled(saving)",
                      "the reason is already written right next to it"),
            Allowance("App/UI/MeetingSheetKit.swift", ".disabled(!canSave)",
                      "the reason is already written right next to it"),
            Allowance("App/UI/ShotEditor/ShotEditorView.swift", ".disabled(!session.canSave)",
                      "the reason is already written right next to it"),
            Allowance("App/UI/ZoomCheckPanel.swift", "Button(\"Check again\", action: onAgain).disabled(againDisabled)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/ZoomCheckPanel.swift", ".disabled(againDisabled)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/ZoomCheckPanel.swift", ".disabled(action == .checkAgain && againDisabled)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/ZoomCheckPanel.swift", ".disabled(disabled)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/ChatWindow.swift", ".disabled(!chat.fileTransferEnabled)",
                      "the reason is already written right next to it"),
            Allowance("App/UI/ChatWindow.swift", ".disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/WhiteboardViews.swift", ".disabled(!board.canUndo)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/SessionTimelinePanel.swift", ".disabled(exporting != nil)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/MeetingEditContent.swift", "FittingScroll(maxHeight: scrollCap) { sections.padding(20).disabled(!usable).opacity(loaded || !existing ? 1 : 0.5) }",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/MeetingEditContent.swift", ".disabled(saving || loading)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/MeetingToolbar.swift", ".disabled(!state.inMeeting)",
                      "meeting control outside a meeting: the whole bar is inert and Home says no meeting is up"),
            Allowance("App/UI/MeetingToolbar.swift", ".disabled(state.recordingPhase == .saving)",
                      "meeting control outside a meeting: the whole bar is inert and Home says no meeting is up"),
            Allowance("App/UI/SessionsSidebar.swift", ".disabled(!SidebarCommands.canToggle(coordinator.mainPage))",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/UI/SessionMoments.swift", ".disabled(!enabled)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/SessionMoments.swift", ".disabled(isEmpty || !enabled)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/ParticipantConsole/WaitingRoomSection.swift", ".disabled(busy)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/HomeView+Action.swift", ".disabled(coordinator.isStopping)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/HomeView+Action.swift", ".disabled(coordinator.isSavingRecording || coordinator.phase.hasNoLiveMeetingOrTake)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/LayoutCanvas.swift", ".disabled(!enabled)",
                      "canvas tile, its caption says why"),
            Allowance("App/UI/AnnotationToolbar.swift", ".disabled(!model.canUndo)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/LayoutSettingsTab.swift", ".disabled(!WorkspaceSwitchRules.switchEnabled(locked: meetingLocked))",
                      "text field, picker, toggle or slider, not a button"),
            Allowance("App/UI/LayoutSettingsTab.swift", ".disabled(!LayoutEditorRules.canShowOnScreen(pieceCount: template.pieceCount))",
                      "text field, picker, toggle or slider, not a button"),
            Allowance("App/UI/LayoutSettingsTab.swift", ".disabled(!others.isEmpty && !fills)",
                      "text field, picker, toggle or slider, not a button"),
            Allowance("App/UI/HomeView+Chips.swift", ".disabled(disabled)",
                      "Home chip locked while a session is up: the live card above shows the session"),
            Allowance("App/UI/HomeView+Chips.swift", ".disabled(isLive)",
                      "Home chip locked while a session is up: the live card above shows the session"),
            Allowance("App/UI/HomeView+Setup.swift", ".disabled(isLive)",
                      "text field, picker, toggle or slider, not a button"),
            Allowance("App/UI/OnboardingView.swift", ".disabled(step == .welcome)",
                      "Back on the first step: nothing to go back to"),
            Allowance("App/UI/ContentView.swift", ".disabled(!chromeOnPage || onSingleSession || consoleChrome)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/UI/HomeView+Meetings.swift", ".disabled(isLive)",
                      "Home picker locked while a session is up: the live card above shows the session"),
            Allowance("App/UI/HomeView+Meetings.swift", ".disabled(disabled)",
                      "Home picker locked while a session is up: the live card above shows the session"),
            Allowance("App/UI/ZoomStartOverButton.swift", ".disabled(disabled)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(!whisperReady)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(inClass)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(!modelReady)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(inClass || !ready)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(bench.isListening || inClass)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(!CuesWhisperTranscriber.isAvailable)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/UI/CuesSettingsTab.swift", ".disabled(bench.trace.isEmpty)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/ShortcutsSettingsTab.swift", ".disabled(store.bindings.entries.isEmpty)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/UI/YouTubeUploadSheet.swift", ".disabled(signingIn)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/UI/AnalysisProgressViews.swift", ".disabled(progress.isStopping)",
                      "busy for a moment, with visible progress; nothing is missing"),
            Allowance("App/Browser/BrowserWindow.swift", ".disabled(!tab.canGoBack)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Browser/BrowserWindow.swift", ".disabled(!tab.canGoForward)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Browser/BrowserWindow.swift", ".disabled(model.recentlyClosed.isEmpty)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Browser/BrowserWindow.swift", ".disabled(tab.isBlank)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Browser/BrowserWindow.swift", ".disabled(tab.findText.isEmpty)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Browser/BrowserWindow.swift", ".disabled(history.entries.isEmpty)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Cues/CuesAvailability.swift", ".disabled(true)",
                      "a switch the Mac cannot turn on; its subtitle says why"),
            Allowance("App/Zoom/VideoProbe.swift", "Button(\"Start\") { probe.start() }.disabled(!probe.canStart)",
                      "debug probe window, not shipped UI"),
            Allowance("App/Zoom/VideoProbe.swift", "Button(\"Skip\") { probe.skip() }.disabled(!(probe.status == .running || probe.isWaiting))",
                      "debug probe window, not shipped UI"),
            Allowance("App/Zoom/VideoProbe.swift", "Button(\"Stop\") { probe.stop() }.disabled(!(probe.status == .running || probe.isWaiting))",
                      "debug probe window, not shipped UI"),
            Allowance("App/Screenroom/ScreenroomExportMenu.swift", ".disabled(review.selected?.hasRecording != true)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Screenroom/ScreenroomExportMenu.swift", ".disabled(review.selected == nil || working)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Screenroom/ScreenroomSettingsTab.swift", ".disabled(!commandIsEdited)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/Editor/EditorVoicesView.swift", ".disabled(!usable)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
            Allowance("App/Editor/EditorPage.swift", ".disabled(!vm.hasVideo)",
                      "editor control with no video loaded: the page shows the empty state"),
            Allowance("App/Editor/EditorPage.swift", ".disabled(!enabled)",
                      "editor control with no video loaded: the page shows the empty state"),
            Allowance("App/Editor/TimelineLanesView.swift", "Button(\"Move earlier\") { actions.moveJoin(chip.index, true) }.disabled(!chip.canMoveEarlier)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Editor/TimelineLanesView.swift", "Button(\"Move later\") { actions.moveJoin(chip.index, false) }.disabled(!chip.canMoveLater)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Editor/TimelineLanesView.swift", ".disabled(!separate)",
                      "menu item or command: macOS menus cannot receive a click when disabled"),
            Allowance("App/Editor/EditorView.swift", ".disabled(TimelineZoom.isFit(zoom))",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/Editor/EditorTakesViews.swift", ".disabled(!addable)",
                      "the reason is already written right next to it"),
            Allowance("App/Editor/EditorInspector.swift", ".disabled(!enabled)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/Editor/EditorInspector.swift", ".disabled(abs(factor - 1) < 0.01)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/Editor/EditorInspector.swift", ".disabled(abs(lane.volume - 1) < 0.005)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/Editor/EditorInspector.swift", ".disabled(!usable)",
                      "nothing to act on (undo, redo, clear, find next, reset): the greyed state is the whole message"),
            Allowance("App/Editor/EditorLayerEditViews.swift", ".disabled(!on)",
                      "dependent control: greyed or folded with its toggle or setup state (house rule), the setting beside it says why"),
        ]
        let knownDrift: [Allowance] = [
            Allowance("App/UI/RecordingPanel/RecordingPanelView.swift", ".disabled(!on)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/RecordingPanel/RecordingPanelView.swift", ".disabled(!enabled)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/RecordingPanel/RecordingPanelView.swift", ".disabled(!s.canAskAgain)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StudioPage.swift", ".disabled(!item.enabled)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(!enabled)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(model.takeBusy)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(bar.recordDisabled)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(!p.enabled)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(!tile.canPrevious).help(\"Previous slide\").accessibilityLabel(\"Previous slide\")",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(!tile.canNext).help(\"Next slide\").accessibilityLabel(\"Next slide\")",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/StageConsole/StageConsoleView.swift", ".disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)",
                      "DRIFT: another branch is editing this file; convert there, then remove this entry"),
            Allowance("App/UI/WorkspacePopout.swift", ".disabled(!WorkspaceSwitchRules.tilesEnabled(locked: locked))",
                      "DRIFT: a button a person could press and wonder about; convert to .unavailable next"),
            Allowance("App/UI/HomeTilePanels.swift", ".disabled(!choice.enabled)",
                      "DRIFT: a button a person could press and wonder about; convert to .unavailable next"),
            Allowance("App/UI/HomeTilePanels.swift", ".disabled(disabled)",
                      "DRIFT: a button a person could press and wonder about; convert to .unavailable next"),
            Allowance("App/UI/YouTubeAccountViews.swift", ".disabled(!choice.signInEnabled)",
                      "DRIFT: a button a person could press and wonder about; convert to .unavailable next"),
        ]
        try check(under: "App", rule: rule, allowed: allowed + knownDrift,
                  what: "bare .disabled; use .unavailable(because:) with a ButtonReasons reason, or allow-list it with why (DESIGN.md)") {
            $0.codeLines
        }
    }

    // MARK: Plumbing

    struct Allowance {
        let file: String, snippet: String, reason: String
        init(_ file: String, _ snippet: String, _ reason: String) {
            self.file = file; self.snippet = snippet; self.reason = reason
        }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// Each swift file under `dir` (relative to the repo root), lexed.
    private func sources(under dir: String) throws -> [(path: String, lexed: Lexed)] {
        let base = Self.root.appendingPathComponent(dir)
        guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else {
            XCTFail("cannot read \(base.path)"); return []
        }
        var out: [(String, Lexed)] = []
        for case let url as URL in walk where url.pathExtension == "swift" {
            let rel = String(url.standardizedFileURL.path.dropFirst(Self.root.standardizedFileURL.path.count + 1))
            out.append((rel, Lexed(try String(contentsOf: url, encoding: .utf8))))
        }
        XCTAssertFalse(out.isEmpty, "no sources under \(dir)")
        return out.sorted { $0.0 < $1.0 }
    }

    /// Runs `rule` over the chosen text of every file and records one failure
    /// per unallowed hit, located at the offending file:line.
    private func check(under dir: String, rule: NSRegularExpression, allowed: [Allowance], what: String,
                       text: (Lexed) -> [(line: Int, text: String)]) throws {
        var used = Set<Int>()
        for (path, lexed) in try sources(under: dir) {
            let lines = lexed.source.components(separatedBy: "\n")
            for (line, chunk) in text(lexed) {
                guard rule.firstMatch(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)) != nil else { continue }
                let raw = lines[line - 1]
                if let i = allowed.firstIndex(where: { $0.file == path && raw.contains($0.snippet) }) {
                    used.insert(i); continue
                }
                fail("\(path):\(line): \(what): \(raw.trimmingCharacters(in: .whitespaces))", path: path, line: line)
            }
        }
        for (i, a) in allowed.enumerated() where !used.contains(i) {
            fail("stale allow-list entry, nothing matches: \(a.file) \"\(a.snippet)\"", path: a.file, line: 1)
        }
    }

    private func fail(_ message: String, path: String, line: Int) {
        let location = XCTSourceCodeLocation(filePath: Self.root.appendingPathComponent(path).path, lineNumber: line)
        record(XCTIssue(type: .assertionFailure, compactDescription: message,
                        sourceCodeContext: XCTSourceCodeContext(location: location)))
    }
}

/// A Swift file split into code and string literals. `code` has one entry per
/// source line, with comments and string contents replaced by spaces (quotes
/// kept). `literals` holds each string's text, one segment per line and per
/// side of an interpolation, with its 1-based line. Handles escapes,
/// `\(...)` interpolation (nested strings included), raw `#"..."#` and
/// multi-line strings, and nested block comments. Not handled: regex literals.
struct Lexed {
    let source: String
    private(set) var code: [String] = []
    private(set) var literals: [(line: Int, text: String)] = []
    var codeLines: [(line: Int, text: String)] { code.enumerated().map { ($0.offset + 1, $0.element) } }

    init(_ source: String) {
        self.source = source
        let s = Array(source.unicodeScalars)
        enum Mode { case code, lineComment, blockComment(Int), string(multi: Bool, hashes: Int) }
        var mode = Mode.code
        var interps: [(multi: Bool, hashes: Int, depth: Int)] = []
        var codeLine = String.UnicodeScalarView(), literal = String.UnicodeScalarView()
        var line = 1, inLiteral = false
        var i = 0

        func at(_ k: Int) -> Unicode.Scalar? { k < s.count ? s[k] : nil }
        func run(of c: Unicode.Scalar, from k: Int) -> Int { var n = 0; while at(k + n) == c { n += 1 }; return n }
        func flushLiteral() {
            if inLiteral && !literal.isEmpty { literals.append((line, String(literal))) }
            literal = .init()
        }

        while i < s.count {
            let c = s[i]
            if c == "\n" {
                if case .string = mode { flushLiteral() }
                if case .lineComment = mode { mode = .code }
                code.append(String(codeLine)); codeLine = .init(); line += 1; i += 1
                continue
            }
            switch mode {
            case .code:
                if c == "/" && at(i + 1) == "/" { mode = .lineComment; codeLine.append(" "); i += 1; continue }
                if c == "/" && at(i + 1) == "*" { mode = .blockComment(1); codeLine.append(" "); i += 1; continue }
                let hashes = run(of: "#", from: i)
                if at(i + hashes) == "\"" {
                    let multi = run(of: "\"", from: i + hashes) >= 3
                    let open = hashes + (multi ? 3 : 1)
                    for _ in 0..<open { codeLine.append("\"") }
                    i += open
                    mode = .string(multi: multi, hashes: hashes); inLiteral = true
                    // A multi-line string's text starts on the next line.
                    if multi { while at(i) != nil && at(i) != "\n" { i += 1 } }
                    continue
                }
                if !interps.isEmpty {
                    if c == "(" { interps[interps.count - 1].depth += 1 }
                    if c == ")" {
                        if interps[interps.count - 1].depth == 0 {
                            let back = interps.removeLast()
                            mode = .string(multi: back.multi, hashes: back.hashes); inLiteral = true
                            codeLine.append(")"); i += 1; continue
                        }
                        interps[interps.count - 1].depth -= 1
                    }
                }
                codeLine.append(c); i += 1
            case .lineComment:
                codeLine.append(" "); i += 1
            case .blockComment(let depth):
                if c == "*" && at(i + 1) == "/" {
                    mode = depth == 1 ? .code : .blockComment(depth - 1); codeLine.append(" "); i += 2; continue
                }
                if c == "/" && at(i + 1) == "*" { mode = .blockComment(depth + 1); i += 2; continue }
                codeLine.append(" "); i += 1
            case .string(let multi, let hashes):
                if c == "\\" && run(of: "#", from: i + 1) >= hashes {
                    let after = i + 1 + hashes
                    if at(after) == "(" {
                        flushLiteral(); inLiteral = false
                        interps.append((multi, hashes, 0)); mode = .code
                        codeLine.append("("); i = after + 1; continue
                    }
                    if at(after) == "\n" { literal.append(c); i += 1; continue }
                    if hashes == 0 || run(of: "#", from: i + 1) == hashes {
                        literal.append(c); if let n = at(after) { literal.append(n) }
                        codeLine.append(" "); i = after + 1; continue
                    }
                }
                let quotes = multi ? 3 : 1
                if c == "\"" && run(of: "\"", from: i) >= quotes && run(of: "#", from: i + quotes) >= hashes {
                    // A multi-line string closes on a line of its own; its indent is not text.
                    if multi, String(literal).trimmingCharacters(in: .whitespaces).isEmpty { literal = .init() }
                    flushLiteral(); inLiteral = false
                    mode = .code
                    for _ in 0..<(quotes + hashes) { codeLine.append("\"") }
                    i += quotes + hashes; continue
                }
                literal.append(c); codeLine.append(" "); i += 1
            }
        }
        if case .string = mode { flushLiteral() }
        code.append(String(codeLine))
    }
}

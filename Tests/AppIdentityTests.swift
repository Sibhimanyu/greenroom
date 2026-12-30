//
//  AppIdentityTests.swift
//  GreenroomTests
//
//  The two sets of values a build can be (Greenroom in Release, Greenroom Rooms in Debug), both checked in one
//  run, project.yml against them, and a scan of App/ for either set spelled out anywhere else. Uses
//  SourceScanTests' lexer, so comments don't count.
//
import XCTest

final class AppIdentityTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL

    func testAReleaseBuildIsTheEverydayGreenroom() {
        let v = AppIdentity.everyday
        XCTAssertEqual(v, AppIdentity.Values(
            appName: "Greenroom", bundleID: "com.sibhimanyu.greenroom", linkScheme: "greenroom",
            recordingsFolderName: "Greenroom", supportFolderName: "Greenroom", logFolderName: "Greenroom",
            temporaryFolderName: "Greenroom", workDriveFolderName: "Greenroom",
            secretsService: "com.sibhimanyu.greenroom.secrets", e2eBackupService: "com.sibhimanyu.greenroom.e2e-backup",
            legacyZoomService: "com.sibhimanyu.greenroom.zoom", httpPort: 8742, httpsPort: 8743, deckPort: 8744,
            debugTourName: "com.sibhimanyu.greenroom.debug.tour", updatesEnabled: true, heresayEnabled: true,
            globalShortcutsEnabled: false, edgeRemovalEnabled: false, takesOver: true))
        XCTAssertEqual(AppIdentity.webCallbackScheme, v.linkScheme)
    }

    func testADevelopmentBuildSharesNothingWithIt() {
        let v = AppIdentity.development, real = AppIdentity.everyday
        XCTAssertEqual(v, AppIdentity.Values(
            appName: "Greenroom Rooms", bundleID: "com.sibhimanyu.greenroom.rooms", linkScheme: "greenroom-rooms",
            recordingsFolderName: "Greenroom Rooms", supportFolderName: "Greenroom Rooms", logFolderName: "Greenroom Rooms",
            temporaryFolderName: "GreenroomRooms", workDriveFolderName: "Greenroom Rooms",
            secretsService: "com.sibhimanyu.greenroom.rooms.secrets",
            e2eBackupService: "com.sibhimanyu.greenroom.rooms.e2e-backup", legacyZoomService: nil,
            httpPort: 8752, httpsPort: 8753, deckPort: 8754, debugTourName: "com.sibhimanyu.greenroom.rooms.debug.tour",
            updatesEnabled: false, heresayEnabled: false, globalShortcutsEnabled: false, edgeRemovalEnabled: false,
            takesOver: false))
        let mine = Set([v.httpPort, v.httpsPort, v.deckPort]), theirs = Set([real.httpPort, real.httpsPort, real.deckPort])
        XCTAssertTrue(mine.isDisjoint(with: theirs))
    }

    /// The tests are a Debug build.
    func testTheTestsRunAsADevelopmentBuild() {
        XCTAssertEqual(AppIdentity.current, AppIdentity.development)
        XCTAssertEqual(AppIdentity.bundleID, AppIdentity.development.bundleID)
        XCTAssertTrue(AppIdentity.recordingsFolder.path.hasSuffix("/Documents/Greenroom Rooms"))
        XCTAssertTrue(AppIdentity.supportFolder.path.hasSuffix("/Application Support/Greenroom Rooms"))
        XCTAssertTrue(AppIdentity.temporaryFolder("x").path.hasSuffix("/GreenroomRooms/x"))
        // Only the path: `logURL` would create the folder, outside the workspace.
        XCTAssertTrue(AppIdentity.logFolder.path.hasSuffix("/Library/Logs/Greenroom Rooms"))
    }

    func testTheProjectBuildsEachConfigurationAsItsOwnApp() throws {
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        for (configuration, v) in [("Release", AppIdentity.everyday), ("Debug", AppIdentity.development)] {
            XCTAssertTrue(project.contains("""
                    \(configuration):
                      PRODUCT_NAME: \(v.appName)
                      PRODUCT_BUNDLE_IDENTIFIER: \(v.bundleID)
                      GREENROOM_LINK_SCHEME: \(v.linkScheme)
            """), configuration)
        }
        let plist = try String(contentsOf: root.appendingPathComponent("App/Info.plist"), encoding: .utf8)
        XCTAssertTrue(plist.contains("<string>$(GREENROOM_LINK_SCHEME)</string>"))
        XCTAssertTrue(plist.contains("<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>"))
        XCTAssertTrue(plist.contains("<string>https://sibhimanyu.github.io/greenroom/appcast.xml</string>"))
    }

    // MARK: The source scan

    /// `snippet` must be on the offending line. `file` nil means any file.
    private struct Allowed {
        let file: String?, snippet: String, why: String
        init(_ file: String?, _ snippet: String, _ why: String) { self.file = file; self.snippet = snippet; self.why = why }
    }

    private static let allowed: [Allowed] = [
        Allowed(nil, #"NSError(domain: "Greenroom""#, "an error domain, not a path"),
        Allowed("App/UI/Rooms/FirstRun/RoomsSetupView.swift", #"Text("Greenroom")"#, "the logo's wordmark"),
        Allowed("App/UI/Rooms/Kit/RoomsHeaders.swift", #"Text("Greenroom")"#, "the logo's wordmark"),
        Allowed("App/UI/Rooms/Store/RoomRunsOn.swift", #"name: "Greenroom""#, "who the grey chat line is from, in words people read"),
        Allowed("App/GreenroomApp.swift", #"Window("Greenroom", id: "main")"#, "the window's title, which people read"),
        Allowed("App/Editor/EditorView.swift", #"window.title == "Greenroom""#, "finds that window by its title"),
        Allowed("App/MandatoryUpdateScreen.swift", #"panel.title = "Greenroom""#, "a title people read"),
        Allowed("App/ShortcutModel.swift", #"return "Greenroom""#, "a section heading in Settings"),
        Allowed("App/Jobs/JobRules.swift", #""Greenroom" : n == 1"#, "the menu bar's words"),
        Allowed("App/YouTube/YouTubeErrorRules.swift", #"sharedApp ? "Greenroom""#, "words in an error"),
        Allowed("App/Share/CarrierRules.swift", #"from.isEmpty ? "Greenroom""#, "who an invite is from, in words"),
        Allowed("App/Zoom/SecretStore.swift", #"kSecAttrLabel as String] = "Greenroom""#, "the item's display label; the service names it"),
        Allowed("App/UI/LaunchSplash.swift", #""Greenroom""#, "the wordmark"),
        Allowed("App/UI/MenuBarStatusItem.swift", #"setAccessibilityLabel("Greenroom")"#, "a VoiceOver label"),
        Allowed("App/UI/HomeView+Setup.swift", #"Text("Greenroom")"#, "the wordmark"),
        Allowed("App/Layout/Visibility.swift", "com.sibhimanyu.greenroom.browser", "a label inside saved layouts, not a bundle id"),
        Allowed("App/Layout/LayoutTemplate.swift", "com.sibhimanyu.greenroom.browser", "a label inside saved layouts"),
        Allowed("App/Layout/AppCatalog.swift", "com.sibhimanyu.greenroom.browser", "a label inside saved layouts"),
        Allowed("App/Stage/CutoutPublisher.swift", "DispatchQueue(label:", "a queue's name inside this process"),
        Allowed("App/Screenroom/ScreenroomAudio.swift", "DispatchQueue(label:", "a queue's name inside this process"),
        Allowed("App/Stage/CameraDeviceFilterRules.swift", #"hasPrefix("greenroom")"#, "hides virtual cameras by name"),
        Allowed("App/Cues/LinkResolver.swift", "static let userAgent", "the name sent to websites, not a path or id"),
        Allowed("App/UI/ScanToJoinSheet.swift", "http://192.168.0.7:8742", "sample address in a #Preview"),
    ]

    /// Matched against each string literal.
    private static let literalRules: [(String, String)] = [
        ("an everyday folder or name", #"^Greenroom(/.*)?$"#),
        ("an everyday path", #"^[~/]*(Library/)?(Documents|Application Support)/Greenroom(?! Rooms)"#),
        ("a log path outside AppIdentity.logURL", #"Library/Logs"#),
        ("an everyday id or Keychain name", #"com\.(sibhimanyu\.)?greenroom(?!\.rooms)"#),
        ("an everyday link", #"greenroom://|^greenroom$"#),
        ("an everyday port", #"(?<![0-9])874[234](?![0-9])"#),
        ("the everyday update feed", #"appcast"#),
        ("a name only a development build has", #"Greenroom ?Rooms|com\.sibhimanyu\.greenroom\.rooms"#),
    ]
    /// Matched against each source line whose code (not comment) has a string or a number.
    private static let lineRules: [(String, String)] = [
        // UUID-named temporary files are new on every use, so the two apps can't meet in them.
        ("a path component built from an everyday name", #"^(?!.*UUID\(\)).*appendingPathComponent\(\s*"\.?[Gg]reenroom(?! Rooms)"#),
    ]
    private static let codeRules: [(String, String)] = [
        ("an everyday port", #"(?<![0-9A-Za-z_.])874[234](?![0-9])"#),
    ]

    func testAppNeverSpellsOutTheEverydayApp() throws {
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent("App"), includingPropertiesForKeys: nil))
        func compile(_ rules: [(String, String)]) throws -> [(String, NSRegularExpression)] {
            try rules.map { ($0.0, try NSRegularExpression(pattern: $0.1)) }
        }
        let literalRules = try compile(Self.literalRules), lineRules = try compile(Self.lineRules), codeRules = try compile(Self.codeRules)
        func hit(_ rule: NSRegularExpression, _ text: String) -> Bool {
            rule.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        var used = Set<Int>(), files = 0
        for case let url as URL in walk where url.pathExtension == "swift" {
            let path = String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
            if path == "App/AppIdentity.swift" { continue }
            files += 1
            let lexed = Lexed(try String(contentsOf: url, encoding: .utf8))
            let lines = lexed.source.components(separatedBy: "\n")
            var found: [(Int, String)] = []
            for (line, text) in lexed.literals {
                for (what, rule) in literalRules where hit(rule, text) { found.append((line, what)) }
            }
            for (line, code) in lexed.codeLines {
                if code.contains("\"") {
                    for (what, rule) in lineRules where hit(rule, lines[line - 1]) { found.append((line, what)) }
                }
                for (what, rule) in codeRules where hit(rule, code) { found.append((line, what)) }
            }
            for (line, what) in found {
                let raw = lines[line - 1]
                if let i = Self.allowed.firstIndex(where: { ($0.file == nil || $0.file == path) && raw.contains($0.snippet) }) {
                    used.insert(i); continue
                }
                XCTFail("\(path):\(line): \(what); use AppIdentity: \(raw.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertGreaterThan(files, 100, "the scan found no sources")
        for (i, a) in Self.allowed.enumerated() where !used.contains(i) {
            XCTFail("stale allow-list entry, nothing matches: \(a.file ?? "any file") \"\(a.snippet)\" (\(a.why))")
        }
    }
}

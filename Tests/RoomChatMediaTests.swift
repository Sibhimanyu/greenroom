//
//  RoomChatMediaTests.swift
//  GreenroomTests
//

import ImageIO
import XCTest

final class RoomChatMediaTests: XCTestCase {
    private func head(_ bytes: [UInt8], _ text: String = "") -> Data { Data(bytes) + Data(text.utf8) }

    func testKindIsReadFromTheFirstBytes() {
        func type(_ data: Data) -> String? { RoomChatMediaRules.sniff(data)?.type }
        XCTAssertEqual(type(head([0xFF, 0xD8, 0xFF, 0xE0])), "image/jpeg")
        XCTAssertEqual(type(head([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), "image/png")
        XCTAssertEqual(type(head([], "GIF89a")), "image/gif")
        XCTAssertEqual(type(head([], "RIFF0000WEBPVP8 ")), "image/webp")
        XCTAssertEqual(type(head([0, 0, 0, 24], "ftypheic")), "image/heic")
        XCTAssertEqual(type(head([0, 0, 0, 24], "ftypisom")), "video/mp4")
        XCTAssertEqual(type(head([0, 0, 0, 20], "ftypqt  ")), "video/quicktime")
        XCTAssertEqual(type(head([0x1A, 0x45, 0xDF, 0xA3], "xxxxwebm")), "video/webm")
    }

    func testNothingThatCouldBeAPageIsAPicture() {
        for text in ["<svg xmlns=\"http://www.w3.org/2000/svg\">", "<!DOCTYPE html>", "<?xml?>", "%PDF-1.7", "", "RI"] {
            XCTAssertNil(RoomChatMediaRules.sniff(Data(text.utf8)), text)
        }
        XCTAssertNil(RoomChatMediaRules.sniff(head([0x1A, 0x45, 0xDF, 0xA3], "xxxxmatroska")))
    }

    func testTooLargeIsSaidWithTheLimit() {
        var media = RoomChatMedia(id: "1", name: "a.png", kind: .picture, type: "image/png", bytes: 10)
        XCTAssertNil(RoomChatMediaRules.refusal(media, limit: RoomChatMediaRules.pictureLimit))
        media.bytes = RoomChatMediaRules.pictureLimit + 1
        XCTAssertEqual(RoomChatMediaRules.refusal(media, limit: RoomChatMediaRules.pictureLimit),
                       "a.png is 21 MB. Pictures can be up to 20 MB.")
        media.bytes = 0
        XCTAssertNotNil(RoomChatMediaRules.refusal(media, limit: 1))
    }

    func testNamesHaveNoPathAndTheEndingOfWhatTheyAre() {
        XCTAssertEqual(RoomChatMediaRules.cleanName("../../etc/passwd"), "passwd")
        XCTAssertEqual(RoomChatMediaRules.cleanName(".hidden"), "hidden")
        XCTAssertEqual(RoomChatMediaRules.cleanName("a\u{202E}gpj.exe"), "agpj.exe")
        XCTAssertEqual(RoomChatMediaRules.cleanName("x.html", type: "image/png"), "x.html.png")
        XCTAssertEqual(RoomChatMediaRules.cleanName("///"), "file")
        XCTAssertLessThanOrEqual(RoomChatMediaRules.cleanName(String(repeating: "a", count: 300) + ".mp4").count, 80)
    }

    func testWordsAndSizes() {
        XCTAssertEqual(RoomChatMediaRules.said("Maya", .picture), "Maya sent a picture")
        XCTAssertEqual(RoomChatMediaRules.said("Maya", .video), "Maya sent a video")
        XCTAssertEqual(RoomChatMediaRules.length(42.4), "0:42")
        var media = RoomChatMedia(id: "1", name: "a", kind: .picture, type: "image/png", bytes: 1)
        (media.width, media.height) = (1000, 2000)
        XCTAssertEqual(RoomChatMediaRules.drawn(media, width: 300), CGSize(width: 120, height: 240))
        (media.width, media.height) = (3000, 1000)
        XCTAssertEqual(RoomChatMediaRules.drawn(media, width: 300), CGSize(width: 300, height: 100))
    }
}

/// A way that records what it was given.
@MainActor private final class Way: RoomChatCarrier {
    var people: Set<String>
    var everyone = true
    var given: [RoomChatOutgoing] = []
    var answer: String? = nil
    var fetched: [String] = []
    var arrived: ((RoomChatArrival) -> Void)?
    init(_ people: Set<String>) { self.people = people }
    func canSend(to person: String?) -> Bool { person.map(people.contains) ?? everyone }
    func send(_ out: RoomChatOutgoing, progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void) {
        given.append(out)
        done(answer)
    }
    func stop(line: String) {}
    func fetch(line: String) { fetched.append(line) }
}

@MainActor final class RoomChatWaysTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("chat-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    /// A real PNG, drawn here.
    private func png(_ side: Int = 8) -> Data {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let out = NSMutableData()
        let target = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        CGImageDestinationFinalize(target)
        return out as Data
    }

    private var folder: URL { root.appendingPathComponent("room") }
    private func onDisk() -> [String] {
        (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { ($0 as? URL) }.filter { !$0.hasDirectoryPath }.map(\.lastPathComponent)) ?? []
    }

    private func made(_ ways: [Way]) -> RoomChatWays {
        let chat = RoomChatWays(files: RoomChatFiles(folder: folder))
        ways.forEach { chat.add($0) }
        return chat
    }

    func testAPrivateOneIsNeverOnTheDisk() {
        let way = Way(["direct:a"])
        let chat = made([way])
        XCTAssertNil(chat.send(png(), name: "a.png", to: "direct:a"))
        XCTAssertEqual(onDisk(), [])
        guard case .data? = way.given.first?.content else { return XCTFail("in memory") }
        XCTAssertNil(chat.lines[0].file?.local)
        XCTAssertNotNil(chat.lines[0].file?.data)
        XCTAssertFalse(chat.lines[0].toEveryone)
    }

    func testEveryonesGoesAlongEveryWayOnceAndGoesWhenTheRoomCloses() {
        let call = Way([]), guests = Way([])
        let chat = made([call, guests])
        XCTAssertNil(chat.send(png(), name: "a.png", to: nil))
        XCTAssertEqual([call.given.count, guests.given.count], [1, 1])
        XCTAssertEqual(chat.lines.count, 1)
        XCTAssertEqual(chat.lines[0].file?.state, .sent)
        XCTAssertEqual(onDisk(), ["a.png"])
        chat.end()
        XCTAssertEqual(onDisk(), [])
        XCTAssertTrue(chat.lines.isEmpty)
    }

    func testOnesThatDidNotGoCanBeTriedAgainAlongThoseWaysOnly() {
        let good = Way([]), bad = Way([])
        bad.answer = "Not sent"
        let chat = made([good, bad])
        XCTAssertNil(chat.send(png(), name: "a.png", to: nil))
        XCTAssertEqual(chat.lines[0].file?.state, .failed("Not sent"))
        bad.answer = nil
        chat.retry(chat.lines[0].id)
        XCTAssertEqual([good.given.count, bad.given.count], [1, 2])
        XCTAssertEqual(chat.lines[0].file?.state, .sent)
    }

    func testWhatAGuestSendsToEveryoneGoesOnToTheOthersAndTheirPrivateOneStops() {
        let guests = Way([]), call = Way([])
        let chat = made([guests, call])
        var told: [String] = []
        chat.toldEveryone = { _, name, words, _ in told.append("\(name) \(words)") }
        func arrive(_ line: String, to: String?) {
            let data = png()
            let media = RoomChatMedia(id: line, name: "x.png", kind: .picture, type: "image/png", bytes: data.count)
            guests.arrived?(.coming(RoomChatIncoming(line: line, media: media, from: "direct:a", fromName: "Maya",
                                                     to: to, text: "")))
            guests.arrived?(.came(line: line, content: .data(data)))
        }
        arrive("one", to: nil)
        XCTAssertEqual(call.given.map(\.from), ["direct:a"])
        XCTAssertEqual(told, ["Maya Sent a picture"])
        let before = onDisk()
        arrive("two", to: "direct:a")
        XCTAssertEqual(call.given.count, 1)
        XCTAssertEqual(told.count, 1)
        XCTAssertEqual(onDisk(), before, "a private one is not written")
    }

    func testSaveIsTheOneThingThatKeepsAPrivateOne() throws {
        let way = Way([])
        let chat = made([way])
        let downloads = root.appendingPathComponent("downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        chat.saveFolder = { downloads }
        let data = png()
        let media = RoomChatMedia(id: "m", name: "x.png", kind: .picture, type: "image/png", bytes: data.count)
        way.arrived?(.offered(RoomChatIncoming(line: "l", media: media, from: "zoom:1", fromName: "Maya",
                                               to: "zoom:1", text: "")))
        XCTAssertEqual(chat.lines[0].file?.state, .offered)
        XCTAssertNil(chat.save("file:l"), "fetched first")
        XCTAssertEqual(way.fetched, ["l"])
        way.arrived?(.came(line: "l", content: .data(data)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads.path), ["x.png"])
        XCTAssertEqual(onDisk(), [])
    }

    func testOldPrivateOnesGoFirstPastTheLimit() {
        let files = RoomChatFiles(folder: folder, memoryLimit: png().count + 1)
        var gone: [String] = []
        files.dropped = { gone.append($0) }
        guard case .ready(let first) = files.take(png(), name: "1.png", isPrivate: true),
              case .ready(let second) = files.take(png(), name: "2.png", isPrivate: true) else { return XCTFail() }
        XCTAssertEqual(gone, [first.id])
        XCTAssertNil(files.content(first.id))
        XCTAssertNotNil(files.content(second.id))
    }

    func testAPieceThatIsNotWhatItSaidIsRefused() {
        let files = RoomChatFiles(folder: folder)
        let media = RoomChatMedia(id: "m", name: "x.png", kind: .picture, type: "image/png", bytes: 5)
        let coming = files.begin(media, isPrivate: true)!
        XCTAssertTrue(coming.add(Data("<svg>".utf8)))
        XCTAssertNil(coming.finish())
        XCTAssertFalse(files.begin(media, isPrivate: true)!.add(Data(repeating: 0, count: 6)))
    }

    func testFoldersOfACopyThatHasGoneAreCleared() throws {
        let dead = root.appendingPathComponent("999999"), mine = root.appendingPathComponent("\(getpid())")
        for url in [dead, mine] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        RoomChatFiles.cleanAtLaunch(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dead.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mine.path), "this launch starts empty")
    }
}

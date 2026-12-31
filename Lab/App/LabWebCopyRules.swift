//
//  LabWebCopyRules.swift
//
//  The pure half of the web copies (docs/specs/lab-web.md LW4): the sizes and bitrates, the names in `web/`, which
//  frames a copy of a given length has, and `lab-web.json` itself. `LabWebCopies` reads the session folder and
//  `LabWebCopyEncoder` writes the files. Foundation only; tested in LabWebCopyRulesTests.
//
import Foundation

/// `lab-web.json`. A missing thing is left out, never null (a nil optional is not encoded).
struct LabWebManifest: Codable, Equatable {
    struct Audio: Codable, Equatable {
        var path: String
        /// Seconds after the take's zero at which the file starts.
        var offset: Double
    }
    struct Device: Codable, Equatable {
        var name: String
        var screen: String?
        var camera: String?
        var mic: Audio?
        var sound: Audio?
        /// "pointer", "events", "web", "gaze", "screens", "activity", "newbie" to their files.
        var data: [String: String]?
        /// This laptop's sections in this take (LW9; the stored name is `tasks`), written only when it has some.
        var tasks: [LabSectionSpan]?

        var isEmpty: Bool { screen == nil && camera == nil && mic == nil && sound == nil && (data ?? [:]).isEmpty }
    }
    struct Take: Codable, Equatable {
        var no: Int
        var name: String
        var seconds: Double
        var log: String?
        var transcript: String?
        var controlRoom: Audio?
        var devices: [Device]

        var isEmpty: Bool { devices.isEmpty && log == nil && transcript == nil && controlRoom == nil }
    }

    var v = 1
    var takes: [Take]
    var notes: String?
}

enum LabWebCopyRules {
    static let fileName = "lab-web.json"
    static let thumbnailName = "thumbnail.jpg"
    static let folder = "web"
    static let cameraFolder = "web/cameras"
    /// What was made from what (inside `web/`; the upload leaves out names that start with a dot).
    static let stateName = ".lab-web-state.json"
    static let temporaryPrefix = ".tmp-"
    /// Raise it when the encoding changes, so that every copy is made again.
    static let recipe = 1

    static let frameRate = 30
    static let keyframeSeconds = 2.0
    static let screenMaxWidth = 1920
    static let cameraMaxWidth = 1280
    static let audioBitrate = 128_000
    static let sampleRate = 48_000
    /// A layer that ends this close to the take's end holds its last picture; one that ends earlier goes black.
    static let holdAtEndSeconds = 0.5

    struct Size: Equatable { var width: Int; var height: Int }

    /// At most `maxWidth` wide, never larger than the source, its shape kept, both sides even.
    static func size(sourceWidth: Int, sourceHeight: Int, maxWidth: Int) -> Size {
        let w = max(2, sourceWidth), h = max(2, sourceHeight)
        let scale = min(1, Double(maxWidth) / Double(w))
        // Rounded down to even, so a side is never larger than the source's.
        func even(_ v: Double) -> Int { max(2, Int((v + 0.001) / 2) * 2) }
        return Size(width: even(Double(w) * scale), height: even(Double(h) * scale))
    }

    enum Kind { case screen, camera }

    /// Average bits a second: 3 Mbit for a 1920 x 1080 screen (small text stays sharp; a still screen uses far less),
    /// 1.5 Mbit for a 1280 x 720 camera, by the number of pixels.
    static func bitrate(_ kind: Kind, size: Size) -> Int {
        let (full, reference, floor): (Int, Int, Int) = kind == .screen ? (3_000_000, 1920 * 1080, 800_000) : (1_500_000, 1280 * 720, 400_000)
        return max(floor, Int(Double(full) * min(1, Double(size.width * size.height) / Double(reference))))
    }

    /// The most in any one second.
    static func peakBitrate(_ kind: Kind) -> Int { kind == .screen ? 8_000_000 : 4_000_000 }

    /// Frames at `frameRate` that cover `seconds`.
    static func frameCount(seconds: Double) -> Int { max(1, Int((seconds * Double(frameRate) - 0.001).rounded(.up))) }

    // MARK: Names

    /// A device's name as part of a file name that WorkDrive takes and a URL can carry: letters, digits, spaces and
    /// `- _ . ( )`. An apostrophe goes; anything else (slashes, emoji, `# ? % &`) becomes "-".
    static func safeName(_ raw: String) -> String {
        var out = ""
        for c in raw.precomposedStringWithCanonicalMapping {
            if c.isLetter || c.isNumber || "-_.()".contains(c) { out.append(c) }
            else if c.isWhitespace { out.append(" ") }
            else if !"'\u{2019}".contains(c) { out.append("-") }
        }
        out = out.split(separator: " ").joined(separator: " ")
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return out.isEmpty ? "Device" : out
    }

    /// `safeName`, made unique without regard to case, in the order given.
    static func safeNames(_ raw: [String]) -> [String] {
        var used = Set<String>()
        return raw.map { name in
            let base = safeName(name)
            var candidate = base
            var n = 2
            while !used.insert(candidate.lowercased()).inserted { candidate = "\(base) (\(n))"; n += 1 }
            return candidate
        }
    }

    static func screenPath(take: String, safeName: String) -> String { "\(folder)/\(take) - \(safeName).mp4" }
    static func cameraPath(take: String, safeName: String) -> String { "\(cameraFolder)/\(take) - \(safeName).mp4" }

    // MARK: lab-web.json

    static func rounded(_ seconds: Double) -> Double { (seconds * 1000).rounded() / 1000 }

    /// Empty devices and takes are left out, takes are in number order, times are to the millisecond.
    static func manifest(takes: [LabWebManifest.Take], notes: String?) -> LabWebManifest {
        func clean(_ audio: LabWebManifest.Audio?) -> LabWebManifest.Audio? {
            audio.map { .init(path: $0.path, offset: rounded($0.offset)) }
        }
        let cleaned = takes.map { take -> LabWebManifest.Take in
            var take = take
            take.seconds = rounded(take.seconds)
            take.controlRoom = clean(take.controlRoom)
            take.devices = take.devices.compactMap { device in
                var device = device
                device.mic = clean(device.mic)
                device.sound = clean(device.sound)
                if device.data?.isEmpty == true { device.data = nil }
                let tasks = (device.tasks ?? []).map { LabSectionSpan(name: $0.name, n: $0.n, from: rounded($0.from), to: rounded($0.to)) }
                device.tasks = tasks.isEmpty ? nil : tasks
                return device.isEmpty ? nil : device
            }
            return take
        }
        return LabWebManifest(takes: cleaned.filter { !$0.isEmpty }.sorted { $0.no < $1.no }, notes: notes)
    }

    static func encode(_ manifest: LabWebManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(manifest)
    }
}

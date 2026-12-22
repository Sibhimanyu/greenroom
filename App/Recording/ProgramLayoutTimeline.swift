//
//  ProgramLayoutTimeline.swift
//  Greenroom
//
//  The take's layout and overlay timeline (docs/specs/studio-recording.md R63.6, R64.1, R64.2). The take's MP4 holds the program
//  picture WITHOUT chat and reactions, so this file (beside the MP4, with the chat and reactions logs) says what is needed to draw
//  them later: on every change of the program's configuration, where the Chat and Reactions boxes sat, whether each was on, and
//  the shot's boxes and camera shape; and when the owner showed or hid each chat message. Times are seconds from the take's first
//  frame, pauses removed (the chat log's clock).
//
//  Format (general and versioned; the media-layers work reads it too):
//    `<take>.layout.jsonl`  written while recording, crash-safe: line 1 is the header `{"version":1,"overlaysBurnedIn":false}`,
//                           every other line one `Entry`.
//    `<take>.layout.json`   written at stop: `{"version":1,"overlaysBurnedIn":false,"entries":[...]}`.
//  A take with no such file has its chat and reactions burned in (a take from before R63.6).
//  Adding a field later keeps `version`; a reader ignores what it does not know. Changing what a field means bumps `version`.
//
//  Foundation only; the tests compile this file as it is.
//

import Foundation

/// What the program was drawing at one moment, in plain words (every enum as its raw word).
struct ProgramLayoutSnapshot: Codable, Equatable {
    struct Box: Codable, Equatable {
        var role: String
        var sources: [String]
        var rect: LayerRect
        var radius: Double
        var border: Bool
        var fit: String
        var nameChip: Bool
        /// Never written by a recording. The editor puts the shape a person chose here (a `LayerShape` word), or the camera
        /// shape the recording had for this box, fixed, so moving a picture never changes how it is cut (docs/specs/editor-layers.md).
        var shape: String? = nil
        /// R148.10 (additive): the Zoom id of the person the scene fixed this box on; nil for a box that follows its role.
        var cast: UInt32? = nil
        /// Never written by a recording. The editor puts the box's `SceneBox` word here before it changes who is in it.
        var target: String? = nil
    }
    /// The shot's name, for people reading the file.
    var shot: String
    var cameraShape: String
    /// The choices that decide what is drawn .
    var chatOn: Bool
    var reactionsOn: Bool
    /// Where the Chat and Reactions boxes sat, program space (1920x1080, top-left origin); nil: the settings' corner of the picture.
    var chatRegion: LayerRect?
    var reactionsRegion: LayerRect?
    /// The shot's boxes, back to front (picture boxes and the two overlay boxes).
    var boxes: [Box] = []
    /// R64.3 (additive, absent in earlier files: nil): the camera look the take had (`CameraBackground` raw: "Normal", "Blur",
    /// "Image") with its picture's id, and the shot's backdrop (`ShotBackground` kind and colour raw words), so Edit mode draws
    /// the same picture from the layers.
    var look: String? = nil
    var lookImage: String? = nil
    var backgroundKind: String? = nil
    var backgroundColour: String? = nil
    /// R143 (additive, absent in earlier files: nil): the scene's Chat box held the chat panel; `chatOn` is then the live
    /// comments over the picture.
    var chatPanel: Bool? = nil
    /// Read only: takes made on 2026-12-22, before the panel, marked a Chat box this way (`chatOn` was its chat, not live
    /// comments). They get the panel too.
    var chatStays: Bool? = nil
    /// R148 (additive, absent in earlier files and with one camera: nil): how the two cameras sit in the camera picture
    /// (`CameraArrangement` raw word).
    var cameraArrangement: String? = nil

    var regions: OverlayRegions {
        OverlayRegions(chat: chatRegion.map(Self.rect), reactions: reactionsRegion.map(Self.rect))
    }
    var settings: OverlaySettings {
        var s = OverlaySettings()
        let before = chatPanel == nil && chatStays == true
        s.chatPanel = chatPanel ?? before
        s.chatOn = chatOn && !before
        s.reactionsChosen = reactionsOn
        return s
    }
    private static func rect(_ r: LayerRect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.width, height: r.height) }
}

struct ProgramLayoutEntry: Codable, Equatable {
    var t: Double
    /// A change of layout or overlay style: the whole snapshot from here on.
    var layout: ProgramLayoutSnapshot?
    /// This chat message went on the overlay (`ChatLogEntry.id`, with the sender and the words as the overlay
    /// draws them, so playback needs no chat log).
    var chatShown: String?
    /// Old takes only (chat moderation is gone and nothing writes this): the host took this message off the overlay here.
    /// Still decoded, so a message the host hid stays hidden in replays and exports.
    var chatHidden: String?
    var sender: String?
    var text: String?
    /// A Zoom reaction that arrived while Reactions were on (`ReactionLogEntry.id`, who, which emoji).
    var reaction: String?
    var glyph: String?
}

struct ProgramLayoutTimeline: Codable, Equatable {
    static let currentVersion = 1
    var version = ProgramLayoutTimeline.currentVersion
    /// False: the take's MP4 has no chat and no reactions in it.
    var overlaysBurnedIn = false
    var entries: [ProgramLayoutEntry] = []

    /// The layout in force at `t` (the last change at or before it; before the first change, the first one).
    func layout(at t: Double) -> ProgramLayoutSnapshot? {
        let layouts = entries.filter { $0.layout != nil }
        return (layouts.last { $0.t <= t } ?? layouts.first)?.layout
    }

    /// When each message went on the overlay, with who sent it and the words.
    /// An old take's `chatHidden` ends that message's window (`hidden`).
    func chatWindows() -> [(id: String, sender: String, text: String, shown: Double, hidden: Double?)] {
        var out: [(id: String, sender: String, text: String, shown: Double, hidden: Double?)] = []
        for e in entries {
            if let id = e.chatShown, !out.contains(where: { $0.id == id }) {
                out.append((id, e.sender ?? "", e.text ?? "", e.t, nil))
            }
            if let id = e.chatHidden, let i = out.firstIndex(where: { $0.id == id }), out[i].hidden == nil { out[i].hidden = e.t }
        }
        return out
    }

    /// Adds a layout entry only when it differs from the one in force (a change of nothing is not an event).
    mutating func noteLayout(_ snapshot: ProgramLayoutSnapshot, at t: Double) -> ProgramLayoutEntry? {
        if let last = entries.last(where: { $0.layout != nil })?.layout, last == snapshot { return nil }
        let e = ProgramLayoutEntry(t: t, layout: snapshot)
        entries.append(e)
        return e
    }
}

// MARK: What shows at time t (R63.6)

enum OverlayPlaybackRules {
    /// The overlay as the program would have drawn it at `t`, from the take's own timeline, leaving out what was removed
    /// (R63.4). Nil when nothing is on at `t`.
    static func frame(at t: Double, timeline: ProgramLayoutTimeline, edits: TimelineEdits)
        -> (frame: OverlayFrame, regions: OverlayRegions)? {
        guard let layout = timeline.layout(at: t) else { return nil }
        let settings = layout.settings
        guard !settings.isOff else { return nil }
        var messages: [OverlayMessage] = []
        if settings.chatOn || settings.chatPanel {
            for w in timeline.chatWindows() where w.shown <= t && !edits.hidesChat(w.id) && !(w.hidden.map { $0 <= t } ?? false) {
                messages.append(OverlayMessage(id: w.id, sender: w.sender, text: w.text, arrival: w.shown))
            }
            messages.sort { $0.arrival < $1.arrival }
            messages = Array(messages.suffix(40))
        }
        var shown: [OverlayReaction] = []
        if settings.reactionsOn {
            shown = timeline.entries.compactMap { e in
                guard let id = e.reaction, e.t <= t, !edits.hidesReaction(id) else { return nil }
                return OverlayReaction(id: id, sender: e.sender ?? "", glyph: e.glyph ?? "", arrival: e.t)
            }
            shown = Array(shown.suffix(40))
        }
        let frame = OverlayFrame(settings: settings, messages: messages, reactions: shown, now: t)
        guard OverlayRules.hasContent(frame) else { return nil }
        return (frame, layout.regions)
    }

    /// The same answer as `frame(at:timeline:edits:)`, from a timeline read ONCE. `frame` reads every entry on every call (and
    /// `chatWindows()` compares each message with all the ones before it), which is fine for a player asking now and then but
    /// was a growing cost per picture when a save asks for every frame of a long take with a busy chat. Here the layouts,
    /// the chat windows and the reactions are put in order once, and a frame finds its place by bisection and reads at most
    /// 40 of each. A timeline whose entries are not in time order (nothing writes one) falls back to `frame` itself.
    struct Prepared {
        let timeline: ProgramLayoutTimeline
        private let ordered: Bool
        private let layoutTimes: [Double]
        private let layouts: [ProgramLayoutSnapshot]
        private let windows: [(id: String, sender: String, text: String, shown: Double, hidden: Double?)]
        private let windowTimes: [Double]
        private let reactions: [OverlayReaction]
        private let reactionTimes: [Double]

        init(_ timeline: ProgramLayoutTimeline) {
            self.timeline = timeline
            var times: [Double] = [], snapshots: [ProgramLayoutSnapshot] = []
            var reactionList: [OverlayReaction] = []
            var inOrder = true, last = -Double.infinity
            for e in timeline.entries {
                // Chat is sorted below, and messages from before a take are logged with their age (negative times, R133).
                if e.layout != nil || e.reaction != nil {
                    if e.t < last { inOrder = false }
                    last = e.t
                }
                if let layout = e.layout { times.append(e.t); snapshots.append(layout) }
                if let id = e.reaction {
                    reactionList.append(OverlayReaction(id: id, sender: e.sender ?? "", glyph: e.glyph ?? "", arrival: e.t))
                }
            }
            ordered = inOrder
            layoutTimes = times; layouts = snapshots; reactions = reactionList; reactionTimes = reactionList.map(\.arrival)
            // Stable by arrival, as the sort in `frame` is (ties keep the order they were logged in).
            let sortedWindows = timeline.chatWindows().enumerated().sorted { ($0.element.shown, $0.offset) < ($1.element.shown, $1.offset) }.map(\.element)
            windows = sortedWindows; windowTimes = sortedWindows.map(\.shown)
        }

        /// How many of `times` are at or before `t`.
        private static func count(_ times: [Double], through t: Double) -> Int {
            var lo = 0, hi = times.count
            while lo < hi { let mid = (lo + hi) / 2; if times[mid] <= t { lo = mid + 1 } else { hi = mid } }
            return lo
        }

        func frame(at t: Double, edits: TimelineEdits) -> (frame: OverlayFrame, regions: OverlayRegions)? {
            guard ordered else { return OverlayPlaybackRules.frame(at: t, timeline: timeline, edits: edits) }
            let upTo = Self.count(layoutTimes, through: t)
            guard let layout = upTo > 0 ? layouts[upTo - 1] : layouts.first else { return nil }
            let settings = layout.settings
            guard !settings.isOff else { return nil }
            var messages: [OverlayMessage] = []
            if settings.chatOn || settings.chatPanel {
                var i = Self.count(windowTimes, through: t) - 1
                while i >= 0, messages.count < 40 {
                    let w = windows[i]
                    if !edits.hidesChat(w.id) && !(w.hidden.map { $0 <= t } ?? false) {
                        messages.append(OverlayMessage(id: w.id, sender: w.sender, text: w.text, arrival: w.shown))
                    }
                    i -= 1
                }
                messages.reverse()
            }
            var shown: [OverlayReaction] = []
            if settings.reactionsOn {
                var i = Self.count(reactionTimes, through: t) - 1
                while i >= 0, shown.count < 40 {
                    if !edits.hidesReaction(reactions[i].id) { shown.append(reactions[i]) }
                    i -= 1
                }
                shown.reverse()
            }
            let frame = OverlayFrame(settings: settings, messages: messages, reactions: shown, now: t)
            guard OverlayRules.hasContent(frame) else { return nil }
            return (frame, layout.regions)
        }
    }

    /// R63.6: Timeline rows for chat and reactions of a take with the overlays burned in cannot be removed.
    static func canRemove(burnedIn: Bool) -> Bool { !burnedIn }
    static func rowNote(burnedIn: Bool) -> String? { burnedIn ? "Already in this video" : nil }
    static let exportNote = "Chat and reactions are added when you export."

    /// The overlay messages now on the list, against what was logged before: the ones newly shown. `shown` holds what
    /// was logged and grows.
    static func chatEvents(messages: [OverlayMessage], shown: inout Set<String>) -> [OverlayMessage] {
        messages.filter { shown.insert($0.id).inserted }
    }

    /// R133: what a take that starts now logs: the messages that may still be on screen (a Chat box shows as many as
    /// fit), each with how long it has been up. `shown` starts over with everything held, so nothing older is
    /// logged later as if it were new.
    static func takeStartChatEvents(messages: [OverlayMessage], now: TimeInterval, shown: inout Set<String>)
        -> [(message: OverlayMessage, age: Double)] {
        shown = Set(messages.map(\.id))
        return messages.suffix(OverlayRules.feedHistory).map { ($0, max(0, now - $0.arrival)) }
    }
}

// MARK: Files

enum ProgramLayoutStore {
    static func jsonURL(for recording: URL) -> URL { TakeFiles.url(.layoutJSON, for: recording) }
    static func linesURL(for recording: URL) -> URL { TakeFiles.url(.layoutLines, for: recording) }

    private static func encoder(pretty: Bool = false) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return e
    }

    struct Header: Codable, Equatable {
        var version = ProgramLayoutTimeline.currentVersion
        var overlaysBurnedIn = false
    }

    static func headerLine() -> Data? { try? encoder().encode(Header()) }
    static func jsonLine(_ entry: ProgramLayoutEntry) -> Data? { try? encoder().encode(entry) }

    /// The timeline from `.jsonl` content: the header, then entries; a line that does not decode is skipped. Nil without a header.
    static func parseLines(_ data: Data) -> ProgramLayoutTimeline? {
        var lines = data.split(separator: UInt8(ascii: "\n")).makeIterator()
        guard let first = lines.next(), let header = try? JSONDecoder().decode(Header.self, from: Data(first)) else { return nil }
        var t = ProgramLayoutTimeline()
        t.version = header.version
        t.overlaysBurnedIn = header.overlaysBurnedIn
        while let line = lines.next() {
            if let e = try? JSONDecoder().decode(ProgramLayoutEntry.self, from: Data(line)) { t.entries.append(e) }
        }
        return t
    }

    /// Appends a line (the header first when the file is new); creates the file when needed.
    @discardableResult
    static func append(_ line: Data, for recording: URL) -> Bool {
        var data = line
        data.append(UInt8(ascii: "\n"))
        let url = linesURL(for: recording)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            return (try? handle.write(contentsOf: data)) != nil
        }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    /// Writes the header line so the take is marked before the first entry (a take with no change still says "not burned in").
    @discardableResult
    static func begin(for recording: URL) -> Bool {
        guard let header = headerLine() else { return false }
        return append(header, for: recording)
    }

    /// `.json` from what was kept (or from the `.jsonl` when nothing is held), then the `.jsonl` goes.
    static func finish(_ timeline: ProgramLayoutTimeline?, for recording: URL) {
        var final = timeline
        if final == nil || final?.entries.isEmpty == true,
           let data = try? Data(contentsOf: linesURL(for: recording)), let parsed = parseLines(data) { final = parsed }
        TakeFiles.finishLog(lines: linesURL(for: recording)) {
            guard let final, let data = try? encoder(pretty: true).encode(final) else { return false }
            return (try? data.write(to: jsonURL(for: recording), options: .atomic)) != nil
        }
    }

    /// The take's timeline; falls back to the `.jsonl` of a take that never finished. Nil: no marker, so the take has its overlays
    /// burned in (it is older than R63.6).
    static func load(for recording: URL) -> ProgramLayoutTimeline? {
        if let data = try? Data(contentsOf: jsonURL(for: recording)),
           let t = try? JSONDecoder().decode(ProgramLayoutTimeline.self, from: data) { return t }
        if let data = try? Data(contentsOf: linesURL(for: recording)) { return parseLines(data) }
        return nil
    }

    /// R63.6: true unless the take carries the marker saying they are not.
    static func overlaysBurnedIn(for recording: URL) -> Bool { load(for: recording)?.overlaysBurnedIn ?? true }
}

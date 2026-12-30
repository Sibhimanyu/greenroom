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
        /// Greenroom Rooms: how many more people there were than had a tile.
        var more: Int? = nil
        /// Greenroom Rooms (additive): the room picture an own layout put here, by its key.
        var picture: String? = nil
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
    /// R149.2 (additive, absent in earlier files: nil): how the scene's Chat box draws (`ChatLook` raw word).
    var chatLook: String? = nil
    /// R149.9 (additive, absent in earlier files: nil): how reactions move. Every entry of a take made since R149 has it.
    var reactionMotion: String? = nil

    static let risingMotion = "anywhere"
    /// Greenroom Rooms (additive, absent in earlier files and outside a room: nil): who had the camera off here and was
    /// drawn as initials on a colour, by participant id, so a take edited again draws the same tiles.
    struct Face: Codable, Equatable {
        var initials: String
        /// Red, green, blue, 0 to 1.
        var colour: [Double]
        var ink: [Double]
    }
    var faces: [String: Face]? = nil
    /// Greenroom Rooms (additive): the name on the second camera's own tile (`RoomSecondTile`).
    var secondName: String? = nil
    /// Greenroom Rooms (additive, absent in earlier files and outside a room: nil): the take was drawn with the room's look.
    struct Room: Codable, Equatable {
        /// Red, green, blue, 0 to 1.
        var ground: [Double]
        var deep: [Double]
        var ink: [Double]
        var owner: String
    }
    var roomLook: Room? = nil

    /// Greenroom Rooms (additive): true while the room\u{2019}s recording "Reactions" switch was on.
    var floats: Bool? = nil
    /// Greenroom Rooms (additive): which reactions the room let show at this time (`RoomShownReactions`); nil: all.
    var reactionsShown: RoomShownReactions? = nil

    /// What the boxes show, for a room\u{2019}s rising reactions.
    var floatParts: RoomFloatParts {
        var parts = RoomFloatParts()
        for box in boxes where box.role != "reactions" {
            let rect = Self.rect(box.rect)
            if box.role == "chat" || box.picture?.hasPrefix("panel:") == true { parts.words.append(rect) }
            else if box.sources.isEmpty { if box.picture != nil { parts.content.append(rect) } }
            else if box.sources.contains(where: { ["share", "ownerScreen", "stage"].contains($0) }) { parts.content.append(rect) }
            else { parts.cameras.append(rect) }
        }
        return parts
    }

    var regions: OverlayRegions {
        OverlayRegions(chat: chatRegion.map(Self.rect), reactions: reactionsRegion.map(Self.rect))
    }
    var settings: OverlaySettings {
        var s = OverlaySettings()
        s.reactionsChosen = reactionsOn
        if chatLook != nil || reactionMotion != nil {
            s.chatLook = chatLook.flatMap(ChatLook.init)
            s.chatTicker = s.chatLook == .seeThrough && chatRegion.map { ChatLookRules.isTicker(boxHeight: CGFloat($0.height)) } == true
            s.reactionsRise = reactionMotion == Self.risingMotion
        } else {
            // R149.10: a take from before R149 draws as it did: the panel, the comment column, the right-hand side.
            let before = chatPanel == nil && chatStays == true
            s.chatLook = (chatPanel ?? before) ? .solid : nil
            s.comments = chatOn && !before
            s.reactionsRise = false
        }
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
    /// R149.6 (additive): the shown message is a file with this name (`text` repeats it, for older builds).
    var file: String? = nil
    /// R149.7 (additive): the shortened links inside `text`.
    var links: [String]? = nil
    /// R149.8 (additive): a picture's file name in the take's chat folder; on the entry that shows the message, or on a later
    /// one with `pictureFor`.
    var picture: String? = nil
    var pictureFor: String? = nil

    /// The entry that says this message went on the recording.
    static func chat(_ m: OverlayMessage) -> ProgramLayoutEntry {
        ProgramLayoutEntry(t: 0, chatShown: m.id, sender: m.sender, text: m.file ?? m.text, file: m.file,
                           links: m.links.isEmpty ? nil : m.links, picture: m.picture?.name)
    }
}

/// One message's time on the recording, as the take's timeline tells it.
struct ChatShownWindow: Equatable {
    var id: String
    var sender: String
    var text: String
    var shown: Double
    var hidden: Double?
    var links: [String] = []
    var file: String?
    var picture: String?
    /// From when the picture was there.
    var pictureAt: Double = 0

    /// As the overlay draws it at `t`; a picture that is missing leaves the file row (R149.8).
    func message(at t: Double, pictures: [String: OverlayPicture]) -> OverlayMessage {
        OverlayMessage(id: id, sender: sender, text: file == nil ? text : "", arrival: shown, links: links, file: file,
                       picture: pictureAt <= t ? picture.flatMap { pictures[$0] } : nil)
    }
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

    /// When each message went on the overlay, with who sent it, the words and its picture.
    /// An old take's `chatHidden` ends that message's window (`hidden`).
    func chatWindows() -> [ChatShownWindow] {
        var out: [ChatShownWindow] = []
        var at: [String: Int] = [:]
        for e in entries {
            if let id = e.chatShown, at[id] == nil {
                at[id] = out.count
                out.append(ChatShownWindow(id: id, sender: e.sender ?? "", text: e.text ?? "", shown: e.t, links: e.links ?? [],
                                           file: e.file, picture: e.picture, pictureAt: e.t))
            }
            if let id = e.pictureFor, let i = at[id], out[i].picture == nil { out[i].picture = e.picture; out[i].pictureAt = e.t }
            if let id = e.chatHidden, let i = at[id], out[i].hidden == nil { out[i].hidden = e.t }
        }
        return out
    }

    /// The names of the pictures the take's chat draws.
    var pictureNames: Set<String> { Set(entries.compactMap(\.picture).filter(OverlayRules.isPictureFileName)) }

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
    /// `floats`: a room\u{2019}s rising reactions (`RoomTakeReactions`), which are never in the recorded picture.
    static func frame(at t: Double, timeline: ProgramLayoutTimeline, edits: TimelineEdits,
                      pictures: [String: OverlayPicture] = [:], floats: RoomFloats = RoomFloats())
        -> (frame: OverlayFrame, regions: OverlayRegions)? {
        guard let layout = timeline.layout(at: t) else { return nil }
        let settings = layout.settings
        let rising = rising(floats, at: t, layout: layout)
        guard !settings.isOff || !rising.isEmpty else { return nil }
        var messages: [OverlayMessage] = []
        if settings.showsChat {
            for w in timeline.chatWindows() where w.shown <= t && !edits.hidesChat(w.id) && !(w.hidden.map { $0 <= t } ?? false) {
                messages.append(w.message(at: t, pictures: pictures))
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
            shown = Array(shown.suffix(RisingReactionRules.history))
        }
        let frame = OverlayFrame(settings: settings, messages: messages, reactions: shown, now: t, rising: rising)
        guard OverlayRules.hasContent(frame) else { return nil }
        return (frame, layout.regions)
    }

    private static func rising(_ floats: RoomFloats, at t: Double, layout: ProgramLayoutSnapshot) -> [RoomFloatRules.Drawn] {
        guard !floats.risen.isEmpty else { return [] }
        return RoomFloatRules.shown(floats.risen, at: t, canvas: CGSize(width: 1920, height: 1080), parts: layout.floatParts)
    }

    /// The same answer as `frame(at:timeline:edits:)`, from a timeline read ONCE. `frame` reads every entry on every call (and
    /// `chatWindows()` compares each message with all the ones before it), which is fine for a player asking now and then but
    /// was a growing cost per picture when a save asks for every frame of a long take with a busy chat. Here the layouts,
    /// the chat windows and the reactions are put in order once, and a frame finds its place by bisection and reads at most
    /// 40 messages and `RisingReactionRules.history` reactions. A timeline whose entries are not in time order (nothing writes one) falls back to `frame` itself.
    struct Prepared {
        let timeline: ProgramLayoutTimeline
        private let ordered: Bool
        private let layoutTimes: [Double]
        private let layouts: [ProgramLayoutSnapshot]
        private let windows: [ChatShownWindow]
        private let windowTimes: [Double]
        private let reactions: [OverlayReaction]
        private let reactionTimes: [Double]
        private let floats: RoomFloats

        init(_ timeline: ProgramLayoutTimeline, floats: RoomFloats = RoomFloats()) {
            self.floats = floats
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

        func frame(at t: Double, edits: TimelineEdits, pictures: [String: OverlayPicture] = [:])
            -> (frame: OverlayFrame, regions: OverlayRegions)? {
            guard ordered else { return OverlayPlaybackRules.frame(at: t, timeline: timeline, edits: edits, pictures: pictures, floats: floats) }
            let upTo = Self.count(layoutTimes, through: t)
            guard let layout = upTo > 0 ? layouts[upTo - 1] : layouts.first else { return nil }
            let settings = layout.settings
            let up = OverlayPlaybackRules.rising(floats, at: t, layout: layout)
            guard !settings.isOff || !up.isEmpty else { return nil }
            var messages: [OverlayMessage] = []
            if settings.showsChat {
                var i = Self.count(windowTimes, through: t) - 1
                while i >= 0, messages.count < 40 {
                    let w = windows[i]
                    if !edits.hidesChat(w.id) && !(w.hidden.map { $0 <= t } ?? false) {
                        messages.append(w.message(at: t, pictures: pictures))
                    }
                    i -= 1
                }
                messages.reverse()
            }
            var shown: [OverlayReaction] = []
            if settings.reactionsOn {
                var i = Self.count(reactionTimes, through: t) - 1
                while i >= 0, shown.count < RisingReactionRules.history {
                    if !edits.hidesReaction(reactions[i].id) { shown.append(reactions[i]) }
                    i -= 1
                }
                shown.reverse()
            }
            let frame = OverlayFrame(settings: settings, messages: messages, reactions: shown, now: t, rising: up)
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

// MARK: A room\u{2019}s reactions in a take

/// A room\u{2019}s reactions are never in a take\u{2019}s MP4: they are drawn from the take\u{2019}s own log, with the limits the
/// room had live. Only entries a room wrote count (they say where from), so an everyday take draws as before.
enum RoomTakeReactions {
    /// The most of one kind taken from one moment, as in the room: the rest could only be dropped.
    static let most = 32

    /// What could be drawn: not a hand, not one from a pause.
    static func kept(_ entries: [ReactionLogEntry]) -> [ReactionLogEntry] {
        ReactionLogRules.drawn(entries).filter { $0.source != nil }
    }

    /// The ones to draw. `choice` nil: as the room\u{2019}s switch stood at each one\u{2019}s time; true or false: all or none.
    /// `shown`: the editor\u{2019}s own choice for the whole video; nil: as the room had it at each one\u{2019}s time. What is
    /// not shown is left out before the limits on screen, so it takes no place.
    static func floats(_ entries: [ReactionLogEntry], timeline: ProgramLayoutTimeline, choice: Bool?,
                       shown: RoomShownReactions? = nil, hidden: (String) -> Bool) -> RoomFloats {
        var floats = RoomFloats()
        guard choice != false else { return floats }
        let wanted = kept(entries).filter { entry in
            let then = timeline.layout(at: Double(entry.positionMs) / 1000)
            return !hidden(entry.id) && (choice == true || then?.floats == true)
                && (shown ?? then?.reactionsShown)?.shows(entry.glyph) != false
        }.enumerated().sorted { ($0.element.positionMs, $0.offset) < ($1.element.positionMs, $1.offset) }.map(\.element)
        var i = 0
        while i < wanted.count {
            // One moment\u{2019}s, one of each in turn, as the room took them in.
            var j = i
            while j < wanted.count, wanted[j].positionMs == wanted[i].positionMs { j += 1 }
            let moment = wanted[i..<j]
            let rounds = moment.map { min($0.number, most) }.max() ?? 0
            for round in 0..<rounds {
                for entry in moment where round < min(entry.number, most) {
                    floats.add(id: round == 0 ? entry.id : "\(entry.id)#\(round)", emoji: entry.glyph,
                               at: Double(entry.positionMs) / 1000)
                }
            }
            i = j
        }
        return floats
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

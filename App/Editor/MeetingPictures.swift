//
//  MeetingPictures.swift
//  Greenroom
//
//  What a meeting take saved of the other people and of the screen someone else shared (docs/specs/studio-recording.md R148),
//  read from `layers.json` for composing: each file with its status, and the events folded so that "was this person there at t,
//  and where is their picture in the file" is one lookup. Foundation and CoreGraphics only; the tests compile this file as it is.
//
//  These are lists beside `TakeLayerKind` and `ComposePiece`, not new cases of them: those two are closed sets whose words are
//  saved in people's edit files, and the people of a meeting are not a closed set (an id each).
//

import CoreGraphics
import Foundation

/// One person's file, or the shared screen's (`id` nil).
struct TakeMeetingTrack: Equatable {
    var id: UInt32?
    var name: String
    var file: String
    var startOffset: Double
    var status: TakeLayerStatus
    /// A file that stopped part way is good up to here; past it the person is their name card.
    var until: Double?
    /// Some recorded layout drew this picture while it was there (`TakeComposeRules.decide` fills it in).
    var onAir = false

    static let shareWord = "share"
    static func key(person id: UInt32) -> String { "person.\(id)" }
    /// `TakeComposeSource.File.key`.
    var key: String { id.map(Self.key(person:)) ?? Self.shareWord }

    /// The person a layout box's source word names; nil for every other word.
    static func personID(_ word: String) -> UInt32? {
        guard word.hasPrefix("person("), word.hasSuffix(")") else { return nil }
        return UInt32(word.dropFirst(7).dropLast())
    }
}

// MARK: Who was there, and where their picture is

struct MeetingPresence: Equatable {
    /// A stretch with a fresh picture. `rect`: where it sits in the file (pixels, top-left origin); nil: the whole file.
    struct Span: Equatable {
        var start: Double
        var end: Double
        var rect: LayerRect?
    }
    private struct Named: Equatable { var t: Double; var name: String }

    private(set) var people: [UInt32: [Span]] = [:]
    private(set) var share: [Span] = []
    private var names: [UInt32: [Named]] = [:]
    private var owner: [Named] = []

    init() {}

    init(events: [LayerEvent]) {
        for event in events.enumerated().sorted(by: { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }).map(\.element) {
            switch event.type {
            case MeetingLayerEvents.person:
                guard let id = Self.id(event) else { continue }
                Self.note(event, in: &people[id, default: []])
            case MeetingLayerEvents.share:
                Self.note(event, in: &share)
            case MeetingLayerEvents.personName:
                guard let id = Self.id(event), case .string(let name)? = event.fields["name"] else { continue }
                names[id, default: []].append(Named(t: event.t, name: name))
            case MeetingLayerEvents.ownerName:
                guard case .string(let name)? = event.fields["name"] else { continue }
                owner.append(Named(t: event.t, name: name))
            default: break
            }
        }
    }

    private static func id(_ event: LayerEvent) -> UInt32? {
        guard case .number(let v)? = event.fields["id"] else { return nil }
        return UInt32(exactly: v)
    }

    /// An `on` or `off` closes the span that was open; an `on` opens the next one (a new rectangle is a new `on`).
    private static func note(_ event: LayerEvent, in spans: inout [Span]) {
        if let last = spans.indices.last, spans[last].end == .infinity { spans[last].end = event.t }
        guard case .bool(true)? = event.fields["on"] else { return }
        var rect: LayerRect?
        if case .number(let x)? = event.fields["x"], case .number(let y)? = event.fields["y"],
           case .number(let w)? = event.fields["width"], case .number(let h)? = event.fields["height"], w > 0, h > 0 {
            rect = LayerRect(x: x, y: y, width: w, height: h)
        }
        spans.append(Span(start: event.t, end: .infinity, rect: rect))
    }

    private static func span(_ spans: [Span], at t: Double) -> Span? {
        var low = 0, high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if spans[mid].start <= t { low = mid + 1 } else { high = mid }
        }
        guard low > 0, t < spans[low - 1].end else { return nil }
        return spans[low - 1]
    }

    func person(_ id: UInt32, at t: Double) -> Span? { Self.span(people[id] ?? [], at: t) }
    func sharing(at t: Double) -> Span? { Self.span(share, at: t) }

    /// The name in force at `t`; before the first one, the first one.
    private static func name(_ list: [Named], at t: Double) -> String? { (list.last { $0.t <= t } ?? list.first)?.name }
    func name(of id: UInt32, at t: Double) -> String? { Self.name(names[id] ?? [], at: t) }
    func ownerName(at t: Double) -> String? { Self.name(owner, at: t) }
    var namedPeople: [UInt32] { Array(names.keys) }

    /// Every moment somebody came, went or moved in their file.
    var changes: [Double] { (people.values.flatMap { $0 } + share).flatMap { [$0.start, $0.end] }.filter(\.isFinite) }
}

// MARK: What a take has

struct MeetingPictures: Equatable {
    /// The take was recorded by the meeting-layers recorder (R148): it wrote one of the meeting's tracks or events. A take
    /// from before says nothing about the people in it, so it keeps the old answer (R148.12).
    var recorded = false
    var people: [TakeMeetingTrack] = []
    var share: TakeMeetingTrack?
    var presence = MeetingPresence()
    /// How long the take ran: the longest file that was saved whole. Nil when none says.
    var seconds: Double?

    init() {}

    init(document: LayerDocument?, fileExists: (String) -> Bool) {
        guard let document else { return }
        let words: Set = [MeetingLayerEvents.person, MeetingLayerEvents.share, MeetingLayerEvents.personName, MeetingLayerEvents.ownerName]
        recorded = document.tracks.people != nil || document.tracks.share != nil || document.events.contains { words.contains($0.type) }
        guard recorded else { return }
        presence = MeetingPresence(events: document.events)
        func track(id: UInt32?, name: String, _ info: LayerTrackInfo) -> TakeMeetingTrack {
            var status = TakeLayerStatus(rawValue: info.status) ?? .failed
            if status == .ok || status == .short, !fileExists(info.file) { status = .missing }
            return TakeMeetingTrack(id: id, name: name, file: info.file, startOffset: info.startOffset ?? 0, status: status,
                                    until: status == .short ? info.seconds ?? 0 : nil)
        }
        people = (document.tracks.people ?? []).map { track(id: $0.id, name: $0.name, $0.info) }
        share = document.tracks.share.map { track(id: nil, name: "", $0) }
        let whole = [document.tracks.screen, document.tracks.camera, document.tracks.camera2, document.tracks.share]
            + (document.tracks.people ?? []).map { Optional($0.info) }
        seconds = whole.compactMap { $0.flatMap { $0.status == TakeLayerStatus.ok.rawValue ? $0.seconds : nil } }.max()
    }

    var hasFiles: Bool { !people.isEmpty || share != nil }
}

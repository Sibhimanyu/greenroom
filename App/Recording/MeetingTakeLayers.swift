//
//  MeetingTakeLayers.swift
//  Greenroom
//
//  What a meeting take saves besides the owner's own layers (docs/specs/studio-recording.md R148): a file for each
//  other person the people feed holds, one for the screen someone else shares, and the events that say who had a
//  picture when and what they are called. `TakeLayers` owns it and offers it every tick; each file is a
//  `PictureLayerWriter` with its own queue. When the Mac is behind, people are stopped one at a time (R148.6).
//
//  Log lines say "a person", never a name.
//
//  Spec: studio-recording R148
//

import CoreMedia
import Foundation

final class MeetingTakeLayers {
    struct Result {
        var people: [PersonLayerTrack]
        var share: LayerTrackInfo?
        var frames: Int
        var failed: Bool
    }

    private struct Person {
        var id: UInt32
        var writer: PictureLayerWriter
        var lastOnAir: Double?
        var onAir = false
        var stopped = false
    }

    private let folder: URL
    private let frameRate: Int
    private let mp4Drops: () -> Int
    private let note: (String, [String: LayerValue], Double) -> Void
    private let log: (String) -> Void
    var onFailure: () -> Void = {}
    var onShed: () -> Void = {}

    // Under `lock`.
    private let lock = NSLock()
    private var people: [Person] = []
    private var share: PictureLayerWriter?
    /// The share file's shape, from its first picture, whether or not a file could be opened for it.
    private var shareSize: CGSize?
    private var names: [UInt32: String] = [:]
    private var presence = MeetingPresenceNotes()
    private var shedding = PeopleShedding()
    private var stopReason: String?
    private var finished = false
    private var shedSaid = false
    private var fullSaid = false
    private var handOffDrops = 0
    /// The newest tick's time and the take's first: where every file ends.
    private var latest: CMTime?

    init(folder: URL, frameRate: Int, mp4Drops: @escaping () -> Int,
         note: @escaping (String, [String: LayerValue], Double) -> Void, log: @escaping (String) -> Void) {
        self.folder = folder; self.frameRate = frameRate; self.mp4Drops = mp4Drops; self.note = note; self.log = log
    }

    /// One composed tick, from one queue. Nil pictures: the meeting is over, so nobody has one. A tick inside a pause
    /// (`mapped` nil) or before the take's first frame changes nothing.
    func offer(_ pictures: MeetingLayerPictures?, mapped: CMTime?, first: CMTime?) {
        guard let mapped, let first, mapped >= first else { return }
        let t = LayerTimeline.time(mapped: mapped, first: first)
        let pictures = pictures ?? MeetingLayerPictures()
        var frames: [UInt32: PeopleFrame] = [:]
        for frame in pictures.people { frames[frame.userID] = frame }

        lock.lock()
        guard !finished else { lock.unlock(); return }
        latest = mapped
        names.merge(pictures.names) { $1.isEmpty ? $0 : $1 }
        var refused = false
        let limit = PeopleLayerRules.thisMacsFileLimit
        let mp4Lost = mp4Drops()
        for id in PeopleLayerRules.fileOrder(Array(frames.keys), onAir: pictures.onAir)
        where stopReason == nil && !people.contains(where: { $0.id == id }) {
            if people.count >= limit { refused = true; continue }
            // Not this tick: asked again at the next, while they have a picture.
            guard shedding.mayOpen(open: people.count, limit: limit, at: t, mp4Dropped: mp4Lost) else { continue }
            let writer = PictureLayerWriter(label: "person \(people.count + 1)", folder: folder,
                                            profile: LayerEncoderRules.person(id),
                                            size: CGSize(width: MeetingLayerEvents.personSize.width,
                                                         height: MeetingLayerEvents.personSize.height),
                                            frameRate: frameRate, log: log)
            writer.onFailure = { [weak self] in self?.onFailure() }
            people.append(Person(id: id, writer: writer))
        }
        if shareSize == nil, let frame = pictures.share {
            shareSize = TakeLayerRules.screenFileSize(source: CGSize(width: frame.width, height: frame.height))
        }
        if share == nil, stopReason == nil, pictures.share != nil, let shareSize {
            share = PictureLayerWriter(label: "shared screen", folder: folder, profile: LayerEncoderRules.share,
                                       size: shareSize, frameRate: frameRate, log: log)
            share?.onFailure = { [weak self] in self?.onFailure() }
        }
        let sayFull = refused && !fullSaid
        if sayFull { fullSaid = true }

        // R148.4: presence and names are what the program had, ALSO for a file that failed, was stopped or was never
        // opened (low disk, too many): composing must see "on with no file" and use the recording, not a name card.
        let personFile = CGSize(width: MeetingLayerEvents.personSize.width, height: MeetingLayerEvents.personSize.height)
        let rects = frames.mapValues { PeopleLayerRules.pictureRect(source: CGSize(width: $0.width, height: $0.height), file: personFile) }
        var shareRect: CGRect?
        if let frame = pictures.share, let shareSize {
            shareRect = PeopleLayerRules.pictureRect(source: CGSize(width: frame.width, height: frame.height), file: shareSize)
        }
        let events = presence.events(people: rects, share: shareRect, names: pictures.names, ownerName: pictures.ownerName)

        for i in people.indices {
            people[i].onAir = pictures.onAir.contains(people[i].id)
            if people[i].onAir { people[i].lastOnAir = t }
        }
        let all = people
        let dropped = handOffDrops + all.reduce(0) { $0 + $1.writer.stats.dropped } + (share?.stats.dropped ?? 0)
        let candidates = all.enumerated().filter { !$0.element.stopped && $0.element.writer.stats.failure == nil }
            .map { PeopleShedding.Candidate(id: $0.element.id, onAir: $0.element.onAir, lastOnAir: $0.element.lastOnAir, order: $0.offset) }
        let shed = shedding.step(at: t, mp4Dropped: mp4Lost, peopleDropped: dropped, candidates: candidates)
        var shedWriter: PictureLayerWriter?
        var sayShed = false
        if let shed, let i = people.firstIndex(where: { $0.id == shed }) {
            people[i].stopped = true
            shedWriter = people[i].writer
            sayShed = !shedSaid
            shedSaid = true
        }
        let shareWriter = share
        lock.unlock()

        for event in events { note(event.type, event.fields, t) }
        if sayFull { log("\(limit) people's files are open, so later arrivals are not saved for editing; the recording carries on.") }
        shedWriter?.stopShort(reason: "this Mac was behind")
        if sayShed { log(LayerRules.peopleShedSentence); onShed() }
        if shedWriter != nil { log("Stopped saving one person's video, so the recording is not held up.") }
        for person in all where !person.stopped { person.writer.offer(frames[person.id], mapped: mapped, first: first) }
        shareWriter?.offer(pictures.share, mapped: mapped, first: first)
    }

    /// The recorder dropped a tick before it got here: part of "the Mac is behind".
    func noteHandOffDrop() {
        lock.lock(); handOffDrops += 1; lock.unlock()
    }

    private var writers: [PictureLayerWriter] {
        lock.lock(); defer { lock.unlock() }
        return people.map(\.writer) + (share.map { [$0] } ?? [])
    }

    var stats: [TakeLayers.LayerStats] { writers.map(\.stats) }

    /// Low disk: every file is finished and listed `short`, and no new one is opened.
    func stopShort(reason: String) {
        lock.lock(); stopReason = reason; lock.unlock()
        for writer in writers { writer.stopShort(reason: reason) }
    }

    func finish() async -> Result {
        lock.lock()
        finished = true
        let end = latest
        lock.unlock()
        let all = writers
        await withTaskGroup(of: Void.self) { group in
            for writer in all {
                group.addTask {
                    if !(await StageEncoder.within(StageEncoder.sideTimeout + 1) { await writer.finish(end: end) }) { writer.giveUp() }
                }
            }
        }
        all.forEach { $0.removeFileIfEmpty() }
        let (entries, shared): ([Person], PictureLayerWriter?) = lock.withLock { (people, share) }
        let known = lock.withLock { names }
        let tracks = entries.map { PersonLayerTrack(id: $0.id, name: known[$0.id] ?? "", info: $0.writer.track()) }
        let shareTrack = shared?.track()
        let infos = tracks.map(\.info) + (shareTrack.map { [$0] } ?? [])
        return Result(people: tracks, share: shareTrack, frames: infos.reduce(0) { $0 + ($1.frames ?? 0) },
                      failed: infos.contains { $0.reason != nil })
    }

    func discard() {
        lock.lock(); finished = true; lock.unlock()
        writers.forEach { $0.discard() }
    }
}

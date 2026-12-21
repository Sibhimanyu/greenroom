//
//  ChangeFeedRules.swift
//  Greenroom
//
//  The decisions behind `AccountChangeFeed` (one-truth Phase 3b): what a `GET /api/account/changes` snapshot or event says, which
//  topics are stale because of it, and which refetchers each topic runs. Versions are compared only for inequality. A new epoch
//  (the service restarted) makes every topic stale. Foundation only: the tests call it directly.
//
import Foundation

enum ChangeFeedRules {
    enum Topic: String, CaseIterable, Hashable {
        case sessions, trash, plans, connections, devices
    }

    /// One thing this Mac re-reads. A topic runs one or more of these.
    enum Refetcher: String, CaseIterable, Hashable {
        /// `LibrarySync.sync`: the outbox, both lists, then what the lists mean for this Mac's folders.
        case library
        /// The shared-with-me receiver list, built from the library's shared rows (runs after `library`).
        case sharedWithMe
        case trash
        /// `CrewInviteClient.refresh`, which also reads Home's merged upcoming (one plans store).
        case plans
        case connections
        case shareConnection
        case youtube
        /// Nothing on this Mac lists linked devices; kept so the topic is named and a later list has a place.
        case devices
    }

    static func refetchers(for topic: Topic) -> [Refetcher] {
        switch topic {
        case .sessions: return [.library, .sharedWithMe]
        case .trash: return [.trash]
        case .plans: return [.plans]
        case .connections: return [.connections, .shareConnection, .youtube]
        case .devices: return [.devices]
        }
    }

    /// The refetchers for a set of topics, each once, in a stable order (the library before what is built on it).
    static func refetchers(for topics: Set<Topic>) -> [Refetcher] {
        let wanted = Set(topics.flatMap(refetchers(for:)))
        return Refetcher.allCases.filter(wanted.contains)
    }

    // MARK: What the service says

    struct Snapshot: Equatable {
        var epoch: String
        var versions: [Topic: Double]
    }

    struct Change: Equatable {
        var topic: Topic
        var v: Double
        var ids: [String]?
    }

    enum Event: Equatable {
        case snapshot(Snapshot)
        case change(Change)
    }

    /// `{epoch, topics:{sessions: 1700…, …}}`: the JSON poll and the SSE `v` event are the same body. Unknown topics are ignored.
    static func decodeSnapshot(_ data: Data) -> Snapshot? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let epoch = o["epoch"] as? String, !epoch.isEmpty,
              let raw = o["topics"] as? [String: Any] else { return nil }
        var versions: [Topic: Double] = [:]
        for (key, value) in raw {
            if let t = Topic(rawValue: key), let n = value as? NSNumber { versions[t] = n.doubleValue }
        }
        return Snapshot(epoch: epoch, versions: versions)
    }

    /// One SSE event: `v` (the snapshot) or `change` (`{topic, v, ids?}`). Anything else (heartbeats, unknown names) is nil.
    static func decode(name: String, data: String) -> Event? {
        let body = Data(data.utf8)
        switch name {
        case "v": return decodeSnapshot(body).map(Event.snapshot)
        case "change":
            guard let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
                  let t = (o["topic"] as? String).flatMap(Topic.init(rawValue:)),
                  let v = (o["v"] as? NSNumber)?.doubleValue else { return nil }
            return .change(Change(topic: t, v: v, ids: o["ids"] as? [String]))
        default: return nil
        }
    }

    // MARK: What this Mac has seen

    struct Seen: Equatable {
        var epoch: String?
        var versions: [Topic: Double] = [:]
    }

    /// Takes a snapshot in and returns the topics to re-read. Nothing seen yet, or a new epoch: all of them. Otherwise the topics
    /// whose version differs from the one seen.
    static func apply(_ snapshot: Snapshot, to seen: inout Seen) -> Set<Topic> {
        let everything = seen.epoch != snapshot.epoch
        let stale: Set<Topic> = everything
            ? Set(Topic.allCases)
            : Set(Topic.allCases.filter { snapshot.versions[$0] != seen.versions[$0] })
        seen = Seen(epoch: snapshot.epoch, versions: snapshot.versions)
        return stale
    }

    /// Takes one change in. A version equal to the one seen is nothing new.
    static func apply(_ change: Change, to seen: inout Seen) -> Set<Topic> {
        guard seen.versions[change.topic] != change.v else { return [] }
        seen.versions[change.topic] = change.v
        return [change.topic]
    }

    static func apply(_ event: Event, to seen: inout Seen) -> Set<Topic> {
        switch event {
        case .snapshot(let s): return apply(s, to: &seen)
        case .change(let c): return apply(c, to: &seen)
        }
    }

    // MARK: Timing

    /// The only list timer left: everything is re-read this often, in case an event was lost.
    static let safetyRefresh: TimeInterval = 10 * 60

    /// Wait before reconnect number `attempt` (0 is the first retry): 1, 2, 4 … capped at 60 s. A close after a healthy stretch
    /// (the service closes at 15 minutes) reconnects at once.
    static func backoff(attempt: Int, openFor: TimeInterval = 0) -> TimeInterval {
        if openFor >= 60 { return 0 }
        return min(60, pow(2, Double(min(max(attempt, 0), 6))))
    }

    static let path = "/api/account/changes"
}

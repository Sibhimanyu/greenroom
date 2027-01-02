//
//  LabLaptopRules.swift
//
//  The lab's laptops beside the paired ones (docs/specs/lab-crew.md CR39): what the server says, what stands in the way
//  of each, and the one list, in which a laptop that is both paired and in the lab appears once. Foundation only.
//
import Foundation

/// A laptop of `GET /api/labs/live/mac/laptops`.
struct LabServerLaptop: Equatable, Decodable {
    var place: String
    var lab: String
    var laptop: String
    var name: String
    var kind: String
    var online: Bool
    var ready: Bool
    /// "", `offline`, `old_agent`, `permissions` or `busy`.
    var why: String
    /// The end of the person's booking, in ms; 0 when the owner or an admin has none.
    var until: Double
    /// The laptop's Bonjour id: the same id a paired device is kept under. "" when its agent never said.
    var bonjour: String
    /// With `why` `permissions`: which it does not have.
    var missing: [String]? = nil
}

/// Why a laptop cannot be used, or why its session is no more. The screens word these.
enum LabLaptopProblem: Equatable {
    case offline, notOnThisNetwork, looking, localNetworkOff, busy, oldAgent, bookingOver, accessTaken, serverUnreachable
    case permissions([String])
    case failed
}

/// How far a session on a lab laptop has got.
enum LabLaptopPhase: Equatable {
    case idle
    /// Asking the server, and waiting for the laptop to hear of it.
    case starting
    /// The laptop is in `LabDeviceHub.machines`; not linked yet.
    case connecting
    case connected
}

struct LabLaptopRow: Equatable, Identifiable {
    /// The id its `LabDeviceHub` machine has (the Bonjour id); the server's laptop id when there is none.
    var id: String
    var name: String
    /// Paired with a code on this Mac: it connects that way, with or without the lab.
    var paired: Bool
    /// The lab's laptop this is, nil for one that is only paired.
    var lab: LabServerLaptop?
    var phase: LabLaptopPhase = .idle
    var problem: LabLaptopProblem?
    var nearby = false

    /// Whether Start session applies. A problem the last try ended on does not stand in the way of the next.
    var canStart: Bool { !paired && phase == .idle && nearby && lab?.ready == true }
}

enum LabLaptopRules {
    /// The id a lab laptop's row and machine have.
    static func rowID(_ laptop: LabServerLaptop) -> String { laptop.bonjour.isEmpty ? laptop.laptop : laptop.bonjour }

    static func decodeList(_ data: Data) -> [LabServerLaptop]? {
        struct List: Decodable { var laptops: [LabServerLaptop] }
        return (try? JSONDecoder().decode(List.self, from: data))?.laptops
    }

    struct Started: Equatable {
        var session: String
        var permit: String
        var bonjour: String
        var fingerprint: String
        var name: String
    }

    static func decodeStart(_ data: Data) -> Started? {
        let o = json(data)
        let laptop = o["laptop"] as? [String: Any]
        guard let session = o["session"] as? String, isID(session), let permit = o["permit"] as? String,
              let bonjour = laptop?["bonjour"] as? String, !bonjour.isEmpty,
              let fp = laptop?["fingerprint"] as? String, fp.count == 64 else { return nil }
        return Started(session: session, permit: permit, bonjour: bonjour, fingerprint: fp, name: laptop?["name"] as? String ?? "Laptop")
    }

    static func json(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

    /// A session id goes into a route.
    static func isID(_ s: String) -> Bool { !s.isEmpty && s.count <= 40 && s.allSatisfy { $0.isASCII && ($0.isNumber || $0.isLetter) } }

    /// A refused start.
    static func problem(status: Int, data: Data) -> LabLaptopProblem {
        switch json(data)["code"] as? String {
        case "busy": return .busy
        case "offline": return .offline
        case "old_agent": return .oldAgent
        case "permissions": return .permissions(json(data)["missing"] as? [String] ?? [])
        case "no_access": return .bookingOver
        case "not_found", "labs_domain", "forbidden": return .accessTaken
        default: return status >= 500 || status == 429 ? .serverUnreachable : .failed
        }
    }

    /// A session the server says is over (`reason`). nil: it was ended, and nothing is wrong.
    static func problem(ended reason: String) -> LabLaptopProblem? {
        switch reason {
        case "time": return .bookingOver
        case "freed", "removed", "lab": return .accessTaken
        default: return nil
        }
    }

    /// What stands in the way of a lab laptop that has no session.
    static func idleProblem(_ laptop: LabServerLaptop, nearby: Bool, looking: Bool = false, refused: Bool = false) -> LabLaptopProblem? {
        switch laptop.why {
        case "offline": return .offline
        case "busy": return .busy
        case "old_agent": return .oldAgent
        case "permissions": return .permissions(laptop.missing ?? [])
        // Never "elsewhere" while a browse has only just begun.
        default: return nearby ? nil : refused ? .localNetworkOff : looking ? .looking : .notOnThisNetwork
        }
    }

    /// The lab's laptops, then those only paired. `nearby`: the ids Bonjour sees. `left`: what the last session of a row
    /// ended on, kept until the next try.
    static func rows(lab: [LabServerLaptop], paired: [LabPairedDevice], nearby: Set<String>,
                     phases: [String: LabLaptopPhase], left: [String: LabLaptopProblem], looking: Bool = false,
                     refused: Bool = false) -> [LabLaptopRow] {
        var seen = Set<String>()
        var rows: [LabLaptopRow] = []
        for laptop in lab {
            let id = rowID(laptop)
            guard seen.insert(id).inserted else { continue }
            let own = paired.first { $0.id == id }
            var row = LabLaptopRow(id: id, name: own?.name ?? laptop.name, paired: own != nil, lab: laptop)
            row.phase = phases[id] ?? .idle
            row.nearby = nearby.contains(id)
            // A paired laptop connects on its own; what the server says is not in its way.
            if own == nil { row.problem = left[id] ?? (row.phase == .idle ? idleProblem(laptop, nearby: row.nearby, looking: looking, refused: refused) : nil) }
            rows.append(row)
        }
        for device in paired where !seen.contains(device.id) {
            rows.append(LabLaptopRow(id: device.id, name: device.name, paired: true, lab: nil))
        }
        return rows
    }
}

/// What a laptop reached by a permit refuses (the agent's `agent_mac.rs` `forbidden`): left out of the menus.
enum LabPermitRules {
    static func refuses(_ command: LabCommand) -> Bool {
        switch command {
        case .sleep, .restart, .shutDown, .logOut: return true
        default: return false
        }
    }
}

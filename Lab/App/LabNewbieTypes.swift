//
//  LabNewbieTypes.swift
//
//  Newbie: an AI tester that is dropped on a machine knowing only a persona and a task (docs/specs/lab.md R53).
//  The shapes the engine, the window and the review share. No logic here.
//
import CoreGraphics
import Foundation

/// Which model plays the tester. Keys are never in here.
enum LabNewbieModel: Codable, Hashable, Sendable {
    case haiku
    /// A model Ollama has on this Mac, by its name ("gemma4:latest").
    case ollama(String)
}

/// Everything the tester is told, and nothing else.
struct LabNewbieBrief: Codable, Hashable, Sendable {
    var persona: String
    var task: String
}

struct LabNewbiePlan: Codable, Hashable, Sendable {
    var persona: String
    var tasks: [String]
    var model: LabNewbieModel
    var maxSteps = 40
    var maxMinutes = 10
    /// On This Mac only: the one app it may click and type in. Never told to the model.
    var app: LabNewbieApp? = nil
}

/// Points are 0...1 of the screen picture, from the top left, as in `LabControlInput`.
enum LabNewbieAction: Codable, Hashable, Sendable {
    case click(x: Double, y: Double, right: Bool, count: Int)
    case type(String)
    case key(String)
    case scroll(x: Double, y: Double, dx: Double, dy: Double)
    case wait(seconds: Double)
    case done(claim: String)
    case giveUp(reason: String)
}

struct LabNewbieStep: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var task: Int
    /// On the take's clock when a recording runs, else since the start of the run.
    var atMs: Int
    /// Said for the person watching: what it looks for and where it thinks that is.
    var thought: String
    var action: LabNewbieAction?
    /// What it thought would happen.
    var expect: String
    var screenChanged: Bool?
    /// Why the step did not work: a bad answer from the model, input paused.
    var problem: String?
}

enum LabNewbieOutcome: String, Codable, Sendable { case done, gaveUp, limit, stopped, failed }

struct LabNewbieTaskResult: Codable, Hashable, Sendable {
    var task: Int
    var outcome: LabNewbieOutcome
    var reason: String
}

/// `Take N.<Device>.newbie.json`. Always says it was an AI, so it is never counted as a person.
struct LabNewbieFile: Codable, Hashable, Sendable {
    var version = 1
    var plan: LabNewbiePlan
    var steps: [LabNewbieStep]
    var results: [LabNewbieTaskResult]
}

enum LabNewbiePhase: Equatable, Sendable {
    case idle, looking, thinking, acting
    case paused(why: String)
    case finished
}

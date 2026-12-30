// How smoothly the live page moves: a run word by word (with misheard words corrected, and a scripted assistant's
// answer after each sentence), every screen's and part's place in every frame, and what is counted from them.
// scripts/render/rooms-live.sh jitter   (ROOMS_TAG names the film and the numbers: .context/live-describe/n4/)
import AppKit
import SwiftUI

/// An assistant that writes its steps when the run says so. No process, no network.
@MainActor final class ScriptedAssistant: RoomAssistant {
    var status: RoomAssistantStatus
    var onStatus: (() -> Void)?
    private var waiting: (step: (RoomBuildStep) -> Void, done: CheckedContinuation<RoomAssistantOutcome, Never>)?

    init() { status = RoomAssistantStatus(); status.working = true }
    func open() {}
    func ask(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
        waiting?.done.resume(returning: .superseded)
        waiting = nil
        return await withCheckedContinuation { waiting = (step, $0) }
    }
    /// The second voice, which here agrees.
    func check(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
        .done(line: nil)
    }
    func write(_ line: String) {
        guard let step = RoomBuildStep(line: line) else { return print("bad scripted line: \(line)") }
        waiting?.step(step)
    }
    func finish() { waiting?.done.resume(returning: .done(line: nil)); waiting = nil }
    func cancel() { waiting?.done.resume(returning: .superseded); waiting = nil }
    func choose(_ choice: RoomAssistantChoice) {}
    func close() { cancel() }
}

/// What the run says, and the lines the assistant writes to each.
let jitterRun: [(said: String, answer: [String])] = [
    ("I want a room where the audience screen shows my screen share and the chat on the right.",
     ["hall slides", "hall chat right small"]),
    ("The recording is for my screen, the chat on the left and a cutout of my own face in the corner.",
     ["video slides", "video chat left small", "video me right bottom cutout"]),
    ("Make the chat a little bigger on the recording.", ["video chat left big"]),
    ("A presenter brings their own laptop and I also have a second monitor just for me with the chat.", []),
    ("Switch the sides of the audience screen.", ["hall chat left small", "hall slides right"]),
    ("Share my screen when it opens. Questions can stay off.", ["share on", "ask off"]),
    ("No audience screen.", ["hall off"]),
]

/// The last word as speech first has it, before it settles.
private let misheard = ["screen": "scream", "chat": "chad", "right.": "write", "recording": "record", "corner": "corn",
                        "audience": "audio", "face": "fake", "left": "lift", "laptop": "lap", "monitor": "money",
                        "share": "chair", "me": "mean", "bigger": "big", "sides": "side"]

@MainActor struct Jitter {
    struct Seen { var rect: CGRect; var target: CGRect; var opacity: Double }
    var frames: [[String: Seen]] = []
    var saying: [Int] = []
    /// The frame each sentence settles on.
    var finals: [Int] = []

    /// Every change of where something is going: the frame, the sentence, what, and the new place.
    func trace() -> String {
        var lines: [String] = []
        for n in 1..<frames.count {
            for (key, seen) in frames[n].sorted(by: { $0.key < $1.key }) {
                let was = frames[n - 1][key]?.target
                if was == nil || abs(was!.midX - seen.target.midX) > 2 || abs(was!.midY - seen.target.midY) > 2
                    || abs(was!.width - seen.target.width) > 2 || abs(was!.height - seen.target.height) > 2 {
                    let r = seen.target
                    lines.append(String(format: "%5d s%d %@%@ %.0f,%.0f %.0fx%.0f", n, saying[n], was == nil ? "+" : " ", key,
                                        r.minX, r.minY, r.width, r.height))
                }
            }
            for key in frames[n - 1].keys.sorted() where frames[n][key] == nil { lines.append(String(format: "%5d s%d -%@", n, saying[n], key)) }
        }
        return lines.joined(separator: "\n")
    }

    static func look(_ scene: RoomLiveScene) -> [String: Seen] {
        var out: [String: Seen] = [:]
        for card in scene.cards where card.wait <= 0 {
            out[card.screen.rawValue] = Seen(rect: card.rect, target: card.box.target, opacity: card.opacity)
            for part in card.parts where part.wait <= 0 {
                let drawn = part.drawn
                out["\(card.screen.rawValue).\(part.role.rawValue)"] = Seen(
                    rect: RoomLiveScene.Card.place(drawn.rect, in: card.rect),
                    target: RoomLiveScene.Card.place(part.box.target, in: card.box.target),
                    opacity: drawn.opacity * card.opacity)
            }
        }
        return out.filter { $0.value.opacity > 0.05 }
    }

    func report() -> String {
        let dt = 1.0 / 60, w = 2 * Double.pi / 0.38
        var jumps = 0, worstJump = 0.0, pops = 0, reversals = 0, restarts = 0, flashes = 0, movements = 0
        var perSaying: [String: Int] = [:], born: [String: Int] = [:]
        var direction: [String: (sign: Double, extreme: Double, saying: Int)] = [:]
        var who: [String: Int] = [:]
        func values(_ r: CGRect) -> [Double] { [r.midX, r.midY, r.width, r.height] }
        for n in 1..<frames.count {
            let now = frames[n], before = frames[n - 1], s = saying[n]
            for (key, seen) in now {
                guard let last = before[key] else {
                    if seen.opacity > 0.5 { pops += 1; who["pop \(key)", default: 0] += 1 }
                    born[key] = s
                    continue
                }
                if values(seen.target).indices.contains(where: { abs(values(seen.target)[$0] - values(last.target)[$0]) > 2 }) {
                    movements += 1
                    perSaying["\(s) \(key)", default: 0] += 1
                    if let earlier = n > 1 ? frames[n - 2][key] : nil,
                       zip(values(last.rect), values(earlier.rect)).contains(where: { abs($0 - $1) > 0.7 }) { restarts += 1 }
                }
                let a = values(seen.rect), b = values(last.rect), goal = values(seen.target)
                let c = (n > 1 ? frames[n - 2][key] : nil).map { values($0.rect) } ?? b
                for i in 0..<4 {
                    let step = abs(a[i] - b[i]), allowed = abs(b[i] - c[i]) + w * w * abs(goal[i] - b[i]) * dt * dt + 2
                    if step > allowed { jumps += 1; worstJump = max(worstJump, step - allowed + 2); who["jump \(key)", default: 0] += 1; break }
                }
                for i in 0..<4 {
                    let name = "\(key) \(i)"
                    guard var d = direction[name], d.saying == s else { direction[name] = (0, a[i], s); continue }
                    let moved = a[i] - d.extreme
                    if d.sign == 0 { if abs(moved) > 3 { d = (moved > 0 ? 1 : -1, a[i], s) } }
                    else if moved * d.sign > 0 { d.extreme = a[i] }
                    else if abs(moved) > 3 { reversals += 1; who["reverse \(key)", default: 0] += 1; d = (-d.sign, a[i], s) }
                    direction[name] = d
                }
            }
            for (key, last) in before where now[key] == nil {
                if last.opacity > 0.35 { pops += 1; who["gone \(key)", default: 0] += 1 }
                if born[key] == s { flashes += 1; who["flash \(key)", default: 0] += 1 }
            }
        }
        var waits: [Int] = []
        for f in finals where f < frames.count - 1 {
            for n in f..<min(f + 180, frames.count - 1) {
                let a = frames[n], b = frames[n + 1]
                let moved = Set(a.keys) != Set(b.keys) || b.contains { key, v in
                    zip(values(v.rect), values(a[key]!.rect)).contains { abs($0 - $1) > 0.4 }
                }
                if moved { waits.append((n - f) * 1000 / 60); break }
            }
        }
        let twice = perSaying.values.filter { $0 > 1 }.count
        let top = who.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return """
        frames \(frames.count), sentences \(finals.count)
        jumps over 2 pt beyond the spring: \(jumps) (largest \(String(format: "%.0f", worstJump)) pt)
        appearing or vanishing at once: \(pops)
        changes of direction within a sentence: \(reversals)
        came and went within one sentence: \(flashes)
        new movements started: \(movements); of them redirected while still moving: \(restarts)
        things moved in a sentence: \(perSaying.count); moved more than once in it: \(twice); most for one: \(perSaying.values.max() ?? 0)
        settled words to first movement, ms (0: at once): \(waits.map(String.init).joined(separator: " "))
        mostly: \(top)
        """
    }
}

@MainActor func jitter() async {
    let alone = ProcessInfo.processInfo.environment["ROOMS_ALONE"] == "1"
    let tag = (ProcessInfo.processInfo.environment["ROOMS_TAG"] ?? "run") + (alone ? "-words" : "")
    let folder = out.deletingLastPathComponent().appendingPathComponent("n4")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let assistant = ScriptedAssistant()
    let page = Page(assistant: alone ? nil : assistant)
    let film = ProcessInfo.processInfo.environment["ROOMS_FILM"] == "0" ? nil : Film("../n4/\(tag)", size: page.size)
    var seen = Jitter(), sentence = 0
    func pass(_ frames: Int) async {
        for _ in 0..<frames {
            page.model.step(1.0 / 60)
            page.spin(0.001)
            try? await Task.sleep(nanoseconds: 1_000_000)
            seen.frames.append(Jitter.look(page.model.scene))
            seen.saying.append(sentence)
            if seen.frames.count % 2 == 0 { film?.add(page.image()) }
        }
    }
    await page.listen()
    await pass(30)
    for (n, turn) in jitterRun.enumerated() {
        sentence = n
        let words = turn.said.split(separator: " ").map(String.init)
        for i in words.indices {
            let done = words[0..<i]
            if let wrong = misheard[words[i].lowercased()] {
                page.model.hear(.partial((done + [wrong]).joined(separator: " ")))
                await pass(7)
                page.model.hear(.partial(words[0...i].joined(separator: " ")))
                await pass(7)
            } else {
                page.model.hear(.partial(words[0...i].joined(separator: " ")))
                await pass(14)
            }
        }
        seen.finals.append(seen.frames.count)
        page.model.hear(.final(turn.said))
        await pass(54)
        // The first step 0.9 s after the words, then one each tenth of a second.
        for line in turn.answer { assistant.write(line); await pass(6) }
        assistant.finish()
        await pass(120)
    }
    film?.end()
    let text = seen.report()
    try! text.write(to: folder.appendingPathComponent(tag + ".txt"), atomically: true, encoding: .utf8)
    print(text)
    try! seen.trace().write(to: folder.appendingPathComponent(tag + "-trace.txt"), atomically: true, encoding: .utf8)
    page.save("../n4/\(tag)-end")
}

//
//  RoomAssistantRunning.swift
//  Greenroom Rooms
//
//  Runs the assistant on this Mac for the "Describe it" page: one process kept open while the page is up (Claude
//  Code, or Codex\u{2019}s app server). Started only here, ended when the page closes, when the app quits and when it
//  fails: nothing is left running. Arguments go as an array, what was said goes in on stdin. Only times and failures
//  are logged.
//

import AppKit
import os

@MainActor final class RoomAssistantRunner: RoomAssistant {
    private(set) var found: [RoomAssistantFound] = [] { didSet { onStatus?() } }
    private(set) var choice = RoomAssistantChoice.onThisMac { didSet { onStatus?() } }
    /// Asked and not yet answered: the quiet sign by the box.
    private(set) var thinking = false { didSet { onStatus?() } }
    var onStatus: (() -> Void)?
    var status: RoomAssistantStatus {
        .init(models: found.map(\.model), second: settler?.chosen?.model, choice: choice, thinking: thinking,
              working: chosen != nil && broken == nil)
    }

    private let defaults: UserDefaults
    /// The model in this Mac\u{2019}s Ollama, if the page looks for one.
    private let local: RoomAssistantLocal?
    private var looking: Task<Void, Never>?
    /// The call to it that is out, and whether it is to be let go of when the page closes.
    private var call: Task<Void, Never>?
    private var loaded = false
    private var warming: Task<Void, Never>?
    private(set) var letting: Task<Void, Never>?
    /// Codex, beside a chosen Claude: asked once they stop, being the one that was right more often.
    private var settler: RoomAssistantRunner?
    /// A settling voice does not have one of its own.
    private let settles: Bool
    private let home: String
    private let base: URL
    private let patience: (first: Duration, later: Duration)
    /// Codex: where to ask once it is ready, and what waits for that.
    private var thread: String?
    private var held: String?
    private let center: NotificationCenter
    private var quit: NSObjectProtocol?
    private var up = false
    private var process: RoomAssistantProcess?
    /// Turns the kept process has had; it is changed before it has too much behind it.
    private var turns = 0
    /// It carries what was said before along: changed for a fresh one now and then.
    private static let enough = 8
    private var failures = 0
    /// It will not work on this page: signed out, out of usage, or failing again and again.
    private var broken: RoomAssistantTrouble? { didSet { onStatus?() } }
    /// A turn is being answered; its lines are no longer wanted, and the next message waits for its end.
    private var stale = false
    private var next: (model: RoomAssistantFound, message: String)?
    private var listener: ((String) -> Void)?
    /// How many of the answer\u{2019}s lines have been handed over.
    private var given = 0
    private var waiting: CheckedContinuation<Reply, Never>?
    private var ticket = 0
    private var reply = ""
    private(set) var lastSeconds = 0.0
    private(set) var lastFirst: Double?
    /// For the tests: every process there has been.
    private(set) var started: [pid_t] = []
    private static let log = Logger(subsystem: AppIdentity.bundleID, category: "RoomAssistant")

    private enum Reply { case done, trouble(RoomAssistantTrouble), superseded }

    init(found: [RoomAssistantFound]? = nil, defaults: UserDefaults = .standard, home: String = NSHomeDirectory(),
         patience: (first: Duration, later: Duration) = (RoomAssistantRules.firstPatience, RoomAssistantRules.patience),
         center: NotificationCenter = .default, settles: Bool = true, local: RoomAssistantLocal? = nil) {
        self.local = local
        self.settles = settles
        self.defaults = defaults
        self.home = home
        self.patience = patience
        self.center = center
        base = FileManager.default.temporaryDirectory.appendingPathComponent("room-assistant-\(UUID().uuidString)")
        self.found = found ?? RoomAssistantRules.find(home: home)
        choice = RoomAssistantChoice.from(defaults.string(forKey: RoomAssistantRules.choiceKey), found: self.found)
    }

    deinit {
        if let quit { center.removeObserver(quit) }
    }

    /// The one chosen; nil with "Only on this Mac".
    var chosen: RoomAssistantFound? {
        choice.kind.flatMap { kind in found.first { $0.model.kind == kind } }
    }

    var line: String { chosen.map { RoomAssistantRules.line($0.model, settler?.chosen?.model) } ?? RoomAssistantRules.noneLine }

    func choose(_ new: RoomAssistantChoice) {
        defaults.set(new.kept, forKey: RoomAssistantRules.choiceKey)
        guard new != choice else { return }
        cancel()
        end()
        letGo()
        choice = new
        failures = 0
        broken = nil
        if up {
            warm()
            second()
        }
    }

    // MARK: The page

    func open() {
        guard !up else { return }
        up = true
        broken = nil
        failures = 0
        quit = center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        warm()
        second()
        look()
    }

    /// Whether this Mac has the model to offer. Nothing is started for it.
    private func look() {
        guard let local, settles else { return }
        looking = Task { [weak self] in
            let there = await local.present()
            guard let self, self.up, !Task.isCancelled else { return }
            self.found.removeAll { $0.model.kind == .local }
            guard there else { return }
            self.found.append(.init(model: .local, path: ""))
            if self.defaults.string(forKey: RoomAssistantRules.choiceKey) == RoomAssistantKind.local.rawValue {
                self.choice = .assistant(.local)
                self.warm()
            }
        }
    }

    private func letGo() {
        guard loaded, let local else { return }
        loaded = false
        // After the load, if it is still loading: an unload that got there first would be undone by it.
        let warming = warming
        letting = Task {
            await warming?.value
            await local.unload()
        }
    }

    func close() {
        up = false
        looking?.cancel()
        settler?.close()
        settler = nil
        cancel()
        end()
        letGo()
        if let quit { center.removeObserver(quit) }
        quit = nil
        try? FileManager.default.removeItem(at: base)
    }

    func cancel() {
        settler?.cancel()
        finish(.superseded)
    }

    /// The other voice, ready or not, as the choice now stands.
    private func second() {
        settler?.close()
        settler = nil
        defer { onStatus?() }
        guard settles, choice == .assistant(.claude), let other = found.first(where: { $0.model.kind == .codex }) else { return }
        let made = RoomAssistantRunner(found: [other], defaults: defaults, home: home, patience: patience, center: center,
                                       settles: false)
        made.choice = .assistant(.codex)
        made.onStatus = { [weak self] in self?.onStatus?() }
        made.open()
        settler = made
    }

    func check(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
        guard let settler, settler.chosen != nil else { return .superseded }
        return await settler.ask(words, room: room, step: step)
    }

    func ask(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
        guard up, let chosen else { return .superseded }
        if let broken { return .trouble(broken, line: broken.line(chosen.model)) }
        finish(.superseded)
        ticket += 1
        let mine = ticket, sent = String(words.suffix(RoomAssistantRules.longest)), began = Date()
        var unused: String?
        var first: Double?
        thinking = true
        let got: Reply = await withCheckedContinuation { continuation in
            waiting = continuation
            listener = { [weak self] line in
                guard let made = RoomBuildStep(line: line), made.grounded(in: sent, room: room) else { return }
                if first == nil { first = Date().timeIntervalSince(began) }
                self?.lastFirst = first
                if case .unclear(let words) = made { unused = "I didn\u{2019}t get: \(words)." }
                step(made)
            }
            start(chosen, message: RoomAssistantRules.message(words: sent, room: room))
            let patience = turns <= 1 ? patience.first : patience.later
            Task { [weak self] in
                try? await Task.sleep(for: patience)
                guard let self, self.ticket == mine, self.waiting != nil else { return }
                self.end()
                self.finish(.trouble(.slow))
                self.warm()
            }
        }
        guard ticket == mine else { return .superseded }
        thinking = false
        lastSeconds = Date().timeIntervalSince(began)
        switch got {
        case .superseded: return .superseded
        case .trouble(let trouble):
            note("failed \(trouble)", chosen.model)
            failures += 1
            if trouble.lasts || failures >= 3 {
                broken = trouble
                end()
            }
            return .trouble(trouble, line: trouble.line(chosen.model))
        case .done:
            failures = 0
            note("answered", chosen.model)
            return .done(line: unused)
        }
    }

    // MARK: The process

    private var folder: URL { base.appendingPathComponent("empty") }

    /// Ready before the first pause. Nothing is sent by starting it.
    private func warm() {
        guard up, process == nil, broken == nil, let chosen else { return }
        if chosen.model.kind == .local {
            guard let local, !loaded else { return }
            loaded = true
            warming = Task { await local.warm() }
            return
        }
        _ = make(chosen)
    }

    private func make(_ found: RoomAssistantFound) -> RoomAssistantProcess? {
        do {
            let arguments = found.model.kind == .claude ? RoomAssistantRules.claudeArguments(found.model)
                : RoomAssistantRules.codexArguments
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let made = try RoomAssistantProcess(path: found.path, arguments: arguments,
                environment: RoomAssistantRules.environment(ProcessInfo.processInfo.environment, home: home), folder: folder)
            let kind = found.model.kind
            made.onLine = { [weak self] in self?.hear($0, kind) }
            made.onEnd = { [weak self, weak made] in
                guard let self, let made, self.process === made else { return }
                let why = RoomAssistantTrouble.reading(made.errorText)
                // Gone before it was ready: not the app server this knows.
                if kind == .codex && self.thread == nil && !why.lasts { return self.unfit() }
                self.end()
                self.finish(.trouble(why))
            }
            process = made
            turns = 0
            thread = nil
            held = nil
            stale = false
            next = nil
            started.append(made.pid)
            if kind == .codex { try made.write(RoomAssistantRules.codexHello) }
            return made
        } catch {
            note("could not start", found.model)
            return nil
        }
    }

    private func start(_ found: RoomAssistantFound, message: String) {
        reply = ""
        given = 0
        if found.model.kind == .local { return call(message) }
        guard process != nil || make(found) != nil else { return finish(.trouble(.failed)) }
        // It is still writing an answer nobody wants: this goes as soon as that ends.
        if stale { next = (found, message); return }
        turns += 1
        switch found.model.kind {
        case .claude: send(RoomAssistantRules.claudeLine(message))
        case .codex:
            guard let thread else { held = message; return }
            send(RoomAssistantRules.codexTurn(found.model, thread: thread, number: turns, message: message))
        case .local: break
        }
    }

    private func call(_ message: String) {
        guard let local else { return finish(.trouble(.failed)) }
        loaded = true
        let mine = ticket
        call = Task { [weak self] in
            do {
                try await local.ask(message) { piece in
                    guard let self, self.ticket == mine else { return }
                    self.reply += piece
                    self.hand(all: false)
                }
                guard let self, self.ticket == mine else { return }
                self.hand(all: true)
                self.finish(.done)
            } catch {
                guard let self, self.ticket == mine, !Task.isCancelled else { return }
                self.finish(.trouble(.failed))
            }
        }
    }

    private func send(_ line: String) {
        do { try process?.write(line) }
        catch {
            end()
            finish(.trouble(.failed))
        }
    }

    private func hear(_ line: String, _ kind: RoomAssistantKind) {
        let heard = RoomAssistantRules.heard(line, from: kind)
        // Codex gets ready whether or not anything is waiting.
        switch heard {
        case .hello:
            guard let chosen else { return }
            RoomAssistantRules.codexThread(chosen.model, folder: folder.path).forEach(send)
        case .ready(let id):
            thread = id
            if let held, let chosen {
                self.held = nil
                send(RoomAssistantRules.codexTurn(chosen.model, thread: id, number: turns, message: held))
            }
        case .unfit: unfit()
        default: break
        }
        if stale {
            // Only its end matters.
            switch heard {
            case .done, .failed:
                stale = false
                if let next {
                    self.next = nil
                    start(next.model, message: next.message)
                } else if turns >= Self.enough { end(); warm() }
            default: break
            }
            return
        }
        guard waiting != nil else { return }
        switch heard {
        case .piece(let piece):
            reply += piece
            hand(all: false)
        case .text(let text):
            if reply.isEmpty { reply = text }
        case .done(let text):
            if let text, reply.isEmpty { reply = text }
            hand(all: true)
            finish(.done)
            if turns >= Self.enough { end(); warm() }
        case .failed(let trouble):
            end()
            finish(.trouble(trouble))
        default: break
        }
    }

    /// Every line that is finished, once each.
    private func hand(all: Bool) {
        var lines = reply.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if !all { lines.removeLast() }
        while given < lines.count, let listener {
            given += 1
            listener(lines[given - 1])
        }
    }

    /// It does not answer as this knows it: simply not offered, for as long as this page is up.
    private func unfit() {
        guard let gone = chosen else { return }
        note("not offered", gone.model)
        end()
        found.removeAll { $0 == gone }
        choice = RoomAssistantChoice.from(defaults.string(forKey: RoomAssistantRules.choiceKey), found: found)
        finish(.trouble(.failed))
        warm()
    }

    private func finish(_ reply: Reply) {
        let old = waiting
        waiting = nil
        listener = nil
        if case .superseded = reply {
            ticket += 1
            thinking = false
            // Ollama stops writing when the call is dropped.
            call?.cancel()
            call = nil
            // A tool is mid-answer, which takes less than starting a fresh one.
            if old != nil && process != nil {
                if next == nil && held == nil { stale = true }
                next = nil
                held = nil
            }
        }
        old?.resume(returning: reply)
    }

    private func end() {
        call?.cancel()
        call = nil
        process?.kill()
        process = nil
        stale = false
        next = nil
        held = nil
    }

    private func note(_ what: String, _ model: RoomAssistantModel) {
        let seconds = String(format: "%.1f", lastSeconds)
        Self.log.info("\(model.kind.rawValue, privacy: .public): \(what, privacy: .public) after \(seconds, privacy: .public)s")
    }
}

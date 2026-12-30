//
//  RoomWebLink.swift
//  Greenroom Rooms
//
//  The one owner of "Control from the web": does what `RoomWebMachine` says, beside the room. Nothing here is waited
//  for by opening, recording or closing, and no failure is shown in the room. The Mac behind it is
//  `CoordinatorController+RoomWeb.swift`; the tests give it a made-up Mac and service.
//

import Foundation

@MainActor protocol RoomWebService: AnyObject {
    func send(_ body: Data, account: String) async -> RoomWebAnswer
}

@MainActor protocol RoomWebHost: AnyObject {
    var webFacts: RoomWebFacts { get }
    /// The owner's web console is in the room now.
    var webOwnerHere: Bool { get }
    /// Whether the open room lets its owner's console in; nil with no room.
    func webAllowsOwner(_ allowed: Bool?)
    /// What an invite does, up to the console being ready. Nil: done; else why not, in one sentence.
    func webConnect() async -> String?
    func webSayControlled()
    /// Closes the console and questions made for this row, so the next connecting makes a new one, started now.
    func webForget(session: String)
    func webLog(_ words: String)
}

@MainActor final class RoomWebLink {
    static let controlledWords = "This room is being controlled from the web."

    private weak var host: RoomWebHost?
    private let service: RoomWebService
    private let now: () -> TimeInterval
    private var machine: RoomWebMachine
    private var held: Task<Void, Never>?
    private var connecting: Task<Void, Never>?
    private var goodbyes: Task<Void, Never>?
    private var saidFor: Int?

    init(host: RoomWebHost, service: RoomWebService, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         newID: @escaping () -> String = { UUID().uuidString }) {
        self.host = host
        self.service = service
        self.now = now
        machine = RoomWebMachine(newID: newID)
    }

    /// The id the open room is told under, once the service has taken it.
    var heardRoom: String? { machine.heardRoom }

    /// Twice a second while a room is open, and once after it closes.
    func beat() {
        guard let host else { return }
        let facts = host.webFacts
        host.webAllowsOwner(facts.opening == nil ? nil : facts.allowed)
        run(machine.step(facts, now: now()))
        if let opening = facts.opening, facts.allowed, saidFor != opening, host.webOwnerHere {
            saidFor = opening
            host.webSayControlled()
        }
    }

    func wake() {
        run(machine.wake())
        beat()
    }

    /// Sign-out and quit: the room leaves the web now. The task ends once the service has been told.
    @discardableResult
    func goodbye() -> Task<Void, Never>? {
        run(machine.close())
        return goodbyes
    }

    private func run(_ effects: [RoomWebMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let call, let body, let account):
                held = Task { [weak self, service] in
                    let answer = await service.send(body, account: account)
                    guard let self, !Task.isCancelled else { return }
                    self.answered(call, answer)
                }
            case .cancel:
                held?.cancel()
                held = nil
            case .close(let body, let account):
                let before = goodbyes
                goodbyes = Task { [service] in
                    async let sent = service.send(body, account: account)
                    await before?.value
                    _ = await sent
                }
            case .connect(let opening):
                connecting?.cancel()
                connecting = Task { [weak self] in
                    let why = await self?.host?.webConnect()
                    guard let self, !Task.isCancelled else { return }
                    if let why {
                        self.host?.webLog("Control from the web: \(why)")
                        self.machine.connectFailed(opening: opening, why)
                    }
                    self.beat()
                }
            case .stopConnect:
                connecting?.cancel()
                connecting = nil
            case .forget(let session):
                host?.webForget(session: session)
            }
        }
    }

    private func answered(_ call: Int, _ answer: RoomWebAnswer) {
        if answer == .bad { host?.webLog("The web did not take what the room told it.") }
        run(machine.answered(call, answer, now: now()))
    }
}

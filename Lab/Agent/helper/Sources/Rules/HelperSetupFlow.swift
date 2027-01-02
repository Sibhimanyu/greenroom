//
//  HelperSetupFlow.swift
//
//  The tester's set-up window as a state machine (drawings 01-20, lab-web.md LW10): name, permissions, joining a lab,
//  ready; opened again; leaving; a permission lost afterwards. Pure: facts and presses come in, the page changes and
//  the effects to carry out go out. `HelperSetupCoordinator` carries them out, `HelperSetupView` draws the page.
//
//  Joining and leaving are never decided here: the window only asks. The service takes the administrator's password.
//
import Foundation

/// Why a lab could not be joined (`lab` `failed.reason`).
enum SetupTrouble: String, Equatable {
    case offline, clock, tooMany = "too_many", refused, server, unavailable, busy

    init(reason: String?) { self = reason.flatMap(SetupTrouble.init(rawValue:)) ?? .server }

    var title: String {
        switch self {
        case .offline: "Can\u{2019}t reach your lab"
        default: "Can\u{2019}t join right now"
        }
    }

    var words: String {
        switch self {
        case .offline: "Check that this laptop is on the internet."
        case .clock: "Set this laptop\u{2019}s date and time right, then try again."
        case .tooMany: "Too many tries. Wait a few minutes, then try again."
        case .refused: "The lab\u{2019}s server did not accept this laptop."
        case .server: "The lab\u{2019}s server could not do that. Try again later."
        case .unavailable: "Labs are not available yet."
        case .busy: "This laptop is being joined in Terminal. Try again in a few minutes."
        }
    }

    /// Worth trying again by itself.
    var retries: Bool { self == .offline || self == .server }
}

enum SetupPage: Equatable {
    case name
    /// One permission is being asked for (drawings 02-04, 06, 07).
    case permission(SetupPermission)
    /// Camera or microphone was refused: only System Settings can give it now (14).
    case refused(SetupPermission)
    /// Back after the restart that screen recording needs (05).
    case screenDone
    /// macOS's other questions, raised here so that none comes up during a test.
    case questions
    case addToLab
    case code
    case expired
    case problem(SetupTrouble)
    case question
    case ready
    case later
    /// Opened again on a laptop that is set up (17; its sheet 18).
    case overview
    /// Set up before, and something a test needs has been switched off since (20).
    case lost(SetupPermission)

    /// Where the four steps across the top stand; nil: no steps. 3 with all done is Ready.
    var step: Int? {
        switch self {
        case .name: 0
        case .permission, .refused, .screenDone, .questions: 1
        case .addToLab, .code, .expired, .problem, .question, .later: 2
        case .ready: 3
        case .overview, .lost: nil
        }
    }
}

/// What the Mac and the service say now.
struct SetupFacts: Equatable {
    var permissions = HelperPermissions()
    /// Camera or microphone that macOS will not ask about again.
    var denied: Set<SetupPermission> = []
    /// The lab this laptop is in. Means nothing until `labKnown`.
    var lab: String?
    var labKnown = false
    /// A control room is paired with this Mac the old way (nil: the agent has not said).
    var paired: Bool?
    var deviceName = ""
}

/// What is kept from one run of the helper to the next.
struct SetupMemory: Equatable {
    /// The set-up has been gone through: from now on only a lost permission opens the window by itself.
    var done = false
    /// "Later" or "No" to the lab.
    var later = false
    /// Continue has been pressed on the name.
    var named = false
    /// macOS's other questions have been raised and answered.
    var asked = false
}

enum SetupOpening: Equatable {
    /// The helper started.
    case start
    /// It started again by itself to pick up this permission.
    case resumed(SetupPermission?)
    /// A person opened Greenroom Lab.
    case person
    /// The control room or `grlab setup` asked.
    case agent
    /// A session has just ended.
    case sessionOver
}

enum SetupPress: Equatable {
    case name(String)
    case openSettings, skip, checkAgain, answer
    case getCode, later, tryNow, join(Bool)
    case done, addToLab, notNow
    case leave, cancelLeave, confirmLeave
}

enum SetupEffect: Equatable {
    /// macOS's own box for the camera or microphone.
    case prompt(SetupPermission)
    /// macOS's other boxes, one after another; `questionsAnswered` follows.
    case askQuestions
    case openSettings(SetupPermission)
    case restart
    case rename(String)
    case askCode, checkCode, cancelJoin, decline
    /// Make an authorisation for the service to ask the administrator's password with.
    case confirmJoin, confirmLeave
    case close
}

struct SetupFlow: Equatable {
    static let checkEvery: TimeInterval = 3
    static let retryEvery: TimeInterval = 10
    static let screenDoneFor: TimeInterval = 2.5
    /// A code or a check the service never answered (it restarted) is given up.
    static let answerWithin: TimeInterval = 60

    /// The control-room Mac's own helper: permissions only, no name and no lab.
    var thisMac = false
    var facts = SetupFacts()
    var memory = SetupMemory()
    /// The window's page; nil: no window.
    private(set) var page: SetupPage?
    private(set) var skipped: Set<SetupPermission> = []
    private(set) var code = ""
    private(set) var codeEnds = Date.distantPast
    /// The lab an admin's code entry named.
    private(set) var claimed = ""
    /// A request is out: its button waits.
    private(set) var busy = false
    private var busySince = Date.distantPast
    private var checking = false
    private var lastAsked = Date.distantPast
    private var pageSince = Date.distantPast
    /// A line under the buttons, for what did not work.
    private(set) var note: String?
    /// "Leave lab?" is over the overview.
    private(set) var leaving = false
    var restarting = false
    /// A test is running: the window opens for nothing until it is over.
    var inSession = false

    static let needsPassword = "That needs an administrator\u{2019}s password."
    static let didNotWork = "That did not work. Try again."
    static let notTold = "Your lab could not be told. Ask its admin to remove this laptop."
    static let serverQuiet = "The lab\u{2019}s server is not answering. Still trying."

    private var requiredMissing: [SetupPermission] { SetupRules.requiredMissing(facts.permissions, thisMac: thisMac) }
    private var nextPermission: SetupPermission? { SetupRules.missing(facts.permissions).first { !skipped.contains($0) } }

    /// Whether the laptop has been through this before, however it got there.
    private var wasSetUp: Bool { memory.done || facts.lab != nil || (!thisMac && facts.paired == true) }

    // MARK: Opening

    /// Whether the facts are enough to decide what a start opens.
    var canDecide: Bool { thisMac || memory.done || (facts.labKnown && facts.paired != nil) }

    mutating func open(_ why: SetupOpening, now: Date = Date()) -> [SetupEffect] {
        guard !inSession else { return [] }
        let missing = requiredMissing.first
        switch why {
        case .start:
            if let missing { return wasSetUp ? go(.lost(missing), now) : begin(now) }
            if wasSetUp || memory.later || thisMac { return settled(now) }
            return go(afterPermissions, now)
        case .resumed(let permission):
            if permission == .screen, facts.permissions.screen { return go(.screenDone, now) }
            if let missing, memory.done { return go(.lost(missing), now) }
            return go(next, now)
        case .sessionOver:
            if page != nil { return [] }
            if let missing { return wasSetUp ? go(.lost(missing), now) : begin(now) }
            return wasSetUp ? settled(now) : []
        case .person:
            if page != nil { return [] }
            if memory.done || wasSetUp || memory.later {
                if let missing { return go(.lost(missing), now) }
                if thisMac { return go(.ready, now) }
                if !memory.asked { return go(.questions, now) }
                return go(facts.lab == nil ? .later : .overview, now)
            }
            return begin(now)
        case .agent:
            if page != nil { return [] }
            if let missing { return wasSetUp ? go(.lost(missing), now) : begin(now) }
            if let optional = SetupRules.missing(facts.permissions).first {
                skipped = []
                return go(.permission(optional), now)
            }
            if thisMac { return [] }
            if !memory.asked { return go(.questions, now) }
            return wasSetUp ? [] : go(afterPermissions, now)
        }
    }

    /// A laptop that is set up and allowed: no window, unless macOS's other questions were never raised.
    private mutating func settled(_ now: Date) -> [SetupEffect] {
        memory.done = true
        return thisMac || memory.asked ? [] : go(.questions, now)
    }

    /// A set-up from the start: the name first, unless that is done or something is already allowed.
    private mutating func begin(_ now: Date) -> [SetupEffect] {
        let untouched = SetupRules.missing(facts.permissions).filter(\.essential).count == 3
        if !thisMac, !memory.named, untouched { return go(.name, now) }
        return go(next, now)
    }

    private var next: SetupPage {
        guard let permission = nextPermission else { return afterPermissions }
        return asking(permission)
    }

    private func asking(_ permission: SetupPermission) -> SetupPage {
        facts.denied.contains(permission) ? .refused(permission) : .permission(permission)
    }

    private var afterPermissions: SetupPage {
        if thisMac { return .ready }
        if !memory.asked { return .questions }
        if facts.lab != nil { return .ready }
        return memory.later ? .later : .addToLab
    }

    /// The pages past the permissions: none of them is shown while one is missing.
    private static func needsAll(_ page: SetupPage) -> Bool {
        switch page {
        case .questions, .addToLab, .code, .expired, .problem, .question, .ready, .later, .overview: true
        case .name, .permission, .refused, .screenDone, .lost: false
        }
    }

    private mutating func go(_ wanted: SetupPage, _ now: Date) -> [SetupEffect] {
        var to = wanted
        if Self.needsAll(wanted), let missing = requiredMissing.first { to = wasSetUp ? .lost(missing) : asking(missing) }
        guard page != to else { return [] }
        page = to
        pageSince = now
        note = nil
        busy = false
        checking = false
        leaving = false
        switch to {
        case .permission(let p):
            return p.needsSwitch ? [] : [.prompt(p)]
        case .ready, .later, .overview:
            memory.done = true
            return []
        default:
            return []
        }
    }

    // MARK: Facts

    /// New facts from the Mac or the service.
    mutating func update(_ new: SetupFacts, now: Date = Date()) -> [SetupEffect] {
        let old = facts
        facts = new
        // Granted, then taken away, while no window is open.
        let revoked = requiredMissing.first { $0.allowed(old.permissions) }
        // Joined from Terminal with something still missing.
        let joined = old.labKnown && old.lab == nil && new.lab != nil
        switch page {
        case nil:
            guard !inSession else { return [] }
            if joined, let missing = requiredMissing.first { return go(.lost(missing), now) }
            return memory.done ? revoked.map { go(.lost($0), now) } ?? [] : []
        case .permission(let p), .refused(let p):
            if p.allowed(new.permissions) { restarting = false; return go(next, now) }
            if new.denied.contains(p) { return go(.refused(p), now) }
            return []
        case .lost(let p):
            guard p.allowed(new.permissions) else { return [] }
            restarting = false
            if let other = requiredMissing.first { return go(.lost(other), now) }
            return thisMac || memory.asked ? close() : go(.questions, now)
        case .questions:
            return requiredMissing.isEmpty ? [] : go(.questions, now)
        case .addToLab, .later, .expired, .problem, .code, .question:
            if !requiredMissing.isEmpty {
                let joining = page == .code || page == .question
                return (joining ? [.cancelJoin] : []) + go(.addToLab, now)
            }
            return new.lab != nil && old.lab != new.lab ? go(.ready, now) : []
        case .ready, .overview:
            if !requiredMissing.isEmpty { return go(.ready, now) }
            // The lab removed this laptop, or somebody left in Terminal.
            if !thisMac, new.labKnown, new.lab == nil, old.lab != nil {
                memory.later = true
                return go(.later, now)
            }
            return []
        case .name, .screenDone:
            return []
        }
    }

    // MARK: Presses

    /// Only the control-room Mac may leave one out, and only one it does not need.
    func canSkip(_ permission: SetupPermission) -> Bool { thisMac && !permission.essential }

    /// Every one of macOS's other boxes has been answered, one way or the other.
    mutating func questionsAnswered(now: Date = Date()) -> [SetupEffect] {
        memory.asked = true
        return page == .questions ? go(afterPermissions, now) : []
    }

    mutating func press(_ press: SetupPress, now: Date = Date()) -> [SetupEffect] {
        switch (press, page) {
        case (.name(let raw), .name):
            memory.named = true
            let rename = SetupRules.cleanName(raw, current: facts.deviceName).map { [SetupEffect.rename($0)] } ?? []
            if let name = SetupRules.cleanName(raw, current: facts.deviceName) { facts.deviceName = name }
            return rename + go(next, now)
        case (.name(let raw), .overview):
            guard let name = SetupRules.cleanName(raw, current: facts.deviceName) else { return [] }
            facts.deviceName = name
            return [.rename(name)]
        case (.openSettings, .permission(let p)), (.openSettings, .refused(let p)), (.openSettings, .lost(let p)):
            return [.openSettings(p)]
        case (.skip, .permission(let p)):
            guard canSkip(p) else { return [] }
            skipped.insert(p)
            return go(next, now)
        case (.checkAgain, .permission), (.checkAgain, .lost):
            return [.restart]
        case (.getCode, .addToLab), (.getCode, .expired), (.tryNow, .problem):
            guard !busy else { return [] }
            start(now)
            return [.askCode]
        case (.later, .addToLab), (.later, .expired), (.later, .problem):
            memory.later = true
            return [.cancelJoin] + go(.later, now)
        case (.later, .code):
            memory.later = true
            return [.cancelJoin] + go(.later, now)
        case (.join(let yes), .question):
            guard !busy else { return [] }
            if yes { start(now); return [.confirmJoin] }
            memory.later = true
            return [.decline] + go(.later, now)
        case (.addToLab, .later):
            memory.later = false
            return go(.addToLab, now)
        case (.answer, .questions):
            guard !busy else { return [] }
            start(now)
            return [.askQuestions]
        case (.leave, .overview):
            leaving = true
            note = nil
            return []
        case (.cancelLeave, .overview):
            guard !busy else { return [] }
            leaving = false
            note = nil
            return []
        case (.confirmLeave, .overview):
            guard leaving, !busy else { return [] }
            start(now)
            return [.confirmLeave]
        case (.done, .ready), (.done, .later), (.done, .overview), (.notNow, .lost):
            return close()
        default:
            return []
        }
    }

    private mutating func start(_ now: Date) {
        busy = true
        busySince = now
        lastAsked = now
        note = nil
    }

    /// The window is going: by its red button, a session, or a press.
    mutating func close() -> [SetupEffect] {
        let joining = page == .code || page == .question
        guard page != nil else { return [] }
        page = nil
        busy = false
        leaving = false
        restarting = false
        note = nil
        return (joining ? [.cancelJoin] : []) + [.close]
    }

    // MARK: News from the service

    mutating func news(_ news: HelperLabNews, now: Date = Date()) -> [SetupEffect] {
        switch (news.event, page) {
        case ("state", _):
            var new = facts
            new.lab = news.lab
            new.labKnown = true
            return update(new, now: now)
        case ("code", .addToLab), ("code", .expired), ("code", .problem):
            guard let digits = news.code else { return [] }
            let effects = go(.code, now)
            code = digits
            codeEnds = now.addingTimeInterval(TimeInterval(news.expiresInS ?? 600))
            lastAsked = now
            return effects
        case ("waiting", .code):
            checking = false
            note = news.trouble == true ? Self.serverQuiet : nil
            return []
        case ("claimed", .code):
            guard let lab = news.lab else { return [] }
            claimed = lab
            return go(.question, now)
        case ("expired", .code):
            return go(.expired, now)
        case ("joined", .addToLab), ("joined", .expired), ("joined", .problem), ("joined", .code), ("joined", .question):
            facts.lab = news.lab
            facts.labKnown = true
            return go(.ready, now)
        case ("left", _):
            facts.lab = nil
            facts.labKnown = true
            memory.later = true
            let effects = page == nil ? [] : go(.later, now)
            note = news.told == false && page != nil ? Self.notTold : nil
            return effects
        case ("failed", _):
            return failed(news, now)
        default:
            return []
        }
    }

    private mutating func failed(_ news: HelperLabNews, _ now: Date) -> [SetupEffect] {
        checking = false
        switch (news.what, page) {
        case ("leave", .overview):
            busy = false
            note = news.reason == "not_allowed" ? Self.needsPassword : Self.didNotWork
            return []
        case ("confirm", .question):
            busy = false
            switch news.reason {
            case "not_allowed": note = Self.needsPassword; return []
            case "busy": note = Self.didNotWork; return []
            case "expired": return go(.expired, now)
            default: return go(.problem(SetupTrouble(reason: news.reason)), now)
            }
        case ("join", .addToLab), ("join", .expired), ("join", .problem):
            busy = false
            lastAsked = now
            return go(.problem(SetupTrouble(reason: news.reason)), now)
        default:
            return []
        }
    }

    // MARK: Time

    mutating func tick(now: Date = Date()) -> [SetupEffect] {
        switch page {
        case .screenDone:
            return now.timeIntervalSince(pageSince) >= Self.screenDoneFor ? go(next, now) : []
        case .code:
            if now >= codeEnds { return [.cancelJoin] + go(.expired, now) }
            if checking, now.timeIntervalSince(lastAsked) < Self.answerWithin { return [] }
            guard now.timeIntervalSince(lastAsked) >= Self.checkEvery else { return [] }
            checking = true
            lastAsked = now
            return [.checkCode]
        case .problem(let trouble):
            if busy { if now.timeIntervalSince(busySince) >= Self.answerWithin { busy = false } }
            guard trouble.retries, !busy, now.timeIntervalSince(lastAsked) >= Self.retryEvery else { return [] }
            start(now)
            return [.askCode]
        case .addToLab, .expired:
            guard busy, now.timeIntervalSince(busySince) >= Self.answerWithin else { return [] }
            return go(.problem(.server), now)
        default:
            return []
        }
    }

    /// Seconds of the code that are left.
    func codeSecondsLeft(now: Date) -> Int { max(0, Int(codeEnds.timeIntervalSince(now).rounded(.up))) }

    /// What the "restarted" page leads to.
    var nextName: String { nextPermission?.name ?? "your lab" }
}

extension SetupFlow {
    /// The off-screen renders' and tests': any page with its state, without walking there.
    static func showing(_ page: SetupPage, facts: SetupFacts, code: String = "482913", codeEnds: Date = .distantPast,
                        claimed: String = "", leaving: Bool = false, busy: Bool = false, note: String? = nil, skipped: Set<SetupPermission> = []) -> SetupFlow {
        var f = SetupFlow()
        f.page = page
        f.facts = facts
        f.code = code
        f.codeEnds = codeEnds
        f.claimed = claimed
        f.leaving = leaving
        f.busy = busy
        f.note = note
        f.skipped = skipped
        f.memory.asked = true
        return f
    }
}

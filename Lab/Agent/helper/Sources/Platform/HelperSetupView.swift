//
//  HelperSetupView.swift
//
//  What is inside the set-up window (drawings 01-20): a fixed 560 × 442 under the title bar. It only draws a
//  `SetupFlow` and sends back what was pressed, so `--render-cards` can draw every page off-screen (HelperSetupRender).
//  The look is the Lab app's (Lab/App/Style, `HelperKit`). Light only. `PermissionCardView`, the one-permission card of
//  a test, is the same drawing as the window's "switched off" page (20).
//
import SwiftUI

struct HelperSetupView: View {
    static let width: CGFloat = 560
    static let height: CGFloat = 442

    var flow: SetupFlow
    var press: (SetupPress) -> Void = { _ in }
    var clock: CardClock = .live
    /// The off-screen render's: the rename field open, as after "Rename".
    var startsRenaming = false

    @State private var draft: String?
    @State private var renaming = false
    @FocusState private var typing: Bool

    private var facts: SetupFacts { flow.facts }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let step = flow.page?.step { steps(step).padding(.top, 4) }
                VStack(spacing: 12) { content }
                    .padding(.horizontal, 44).padding(.top, 14).padding(.bottom, 22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if flow.page == .overview, flow.leaving { leaveSheet }
        }
        .frame(width: Self.width, height: Self.height)
        .background(LabColor.surface)
        .labBase()
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var content: some View {
        switch flow.page {
        case .name: namePage
        case .permission(let p): permissionPage(p)
        case .refused(let p): refusedPage(p)
        case .screenDone: screenDonePage
        case .questions: questionsPage
        case .addToLab: addToLabPage
        case .code: codePage
        case .expired: expiredPage
        case .problem(let trouble): problemPage(trouble)
        case .question: questionPage
        case .ready: readyPage
        case .later: laterPage
        case .overview: overviewPage
        case .lost(let p):
            LabBrandMark(height: 25)
            LostContent(permission: p, restarting: flow.restarting, open: { press(.openSettings) },
                        notNow: { press(.notNow) }, checkAgain: { press(.checkAgain) })
        case nil: EmptyView()
        }
    }

    // MARK: Steps

    private static let stepNames = ["Name", "Allow", "Lab", "Ready"]

    private func steps(_ now: Int) -> some View {
        // The control-room Mac's own helper has no name to give and no lab to join.
        let shown = flow.thisMac ? [1, 3] : [0, 1, 2, 3]
        return HStack(spacing: 12) {
            LabBrandMark(height: 25)
            HStack(spacing: 4) {
                ForEach(shown, id: \.self) { i in
                    let done = i < now || now == 3
                    let current = i == now && !done
                    HStack(spacing: 7) {
                        if done { Image(systemName: "checkmark").labIcon(11, .semibold) }
                        Text(Self.stepNames[i]).font(.lab(size: 13.5, .semibold))
                    }
                    .foregroundStyle(current ? LabColor.onAct : done ? LabColor.ink : LabColor.muted)
                    .padding(.horizontal, 15)
                    .frame(height: 30)
                    .background(current ? LabColor.act : .clear, in: Capsule())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Self.stepNames[i])\(done ? ", done" : current ? ", now" : "")")
                }
            }
            .padding(4)
            .background(LabColor.quiet, in: Capsule())
        }
    }

    // MARK: 01 Name

    private var name: Binding<String> { Binding(get: { draft ?? facts.deviceName }, set: { draft = String($0.prefix(60)) }) }

    @ViewBuilder private var namePage: some View {
        BigIcon(symbol: "laptopcomputer")
        SetupTitle("Name this laptop")
        SetupWords("This is the name your lab sees.")
        nameField(width: 340, height: 46) { press(.name(name.wrappedValue)) }
        SetupSmall(SetupRules.localNetworkHint)
        Gap()
        Button("Continue") { press(.name(name.wrappedValue)) }
            .buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
    }

    private func nameField(width: CGFloat?, height: CGFloat, submit: @escaping () -> Void) -> some View {
        TextField("Name", text: name)
            .textFieldStyle(.plain)
            .font(.lab(size: 15))
            .multilineTextAlignment(.leading)
            .focused($typing)
            .onSubmit(submit)
            .onAppear { typing = true }
            .padding(.horizontal, 16)
            .frame(width: width, height: height)
            .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: min(LabRadius.field, height / 2.5), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: min(LabRadius.field, height / 2.5), style: .continuous).strokeBorder(LabColor.act, lineWidth: 2))
            .accessibilityLabel("This laptop\u{2019}s name")
    }

    // MARK: 02-07 Permissions

    private func dots(current: SetupPermission?, off: SetupPermission? = nil) -> some View {
        HStack(spacing: 10) {
            ForEach(SetupPermission.allCases, id: \.self) { p in
                PermissionDot(permission: p, state: p == off ? .off : p.allowed(facts.permissions) ? .done : p == current ? .now : .waiting)
            }
        }
    }

    @ViewBuilder private func permissionPage(_ p: SetupPermission) -> some View {
        dots(current: p)
        SetupTitle(p.pageTitle)
        SetupWords(p.why)
        SetupCard {
            if p.needsSwitch {
                Text("In System Settings, switch on\nGreenroom Lab Helper.").font(.lab(size: 15, .semibold))
                if p == .screen { SetupSmall("Not in the list? Drag it in from the small card beside Settings.") }
                if p == .inputMonitoring { SetupSmall("What you type is not saved.") }
            } else {
                Text("Click Allow in the box macOS shows.").font(.lab(size: 15, .semibold))
            }
        }
        Gap()
        switch p {
        case .camera, .microphone:
            Waiting("Waiting for your answer\u{2026}")
        case .screen:
            if flow.restarting {
                Waiting(SetupRules.restarting)
            } else {
                Button("Open Settings") { press(.openSettings) }.buttonStyle(.labPill())
                Waiting("Waiting for the switch\u{2026}")
                link("Switched on, still waiting? Check again") { press(.checkAgain) }
            }
        case .accessibility, .inputMonitoring:
            if flow.restarting {
                Waiting(SetupRules.restarting)
            } else {
                HStack(spacing: 10) {
                    if flow.canSkip(p) { Button("Skip") { press(.skip) }.buttonStyle(.labPill()) }
                    Button("Open Settings") { press(.openSettings) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
                }
                if flow.canSkip(p) {
                    SetupSmall("You can do without this one.")
                } else {
                    Waiting("Waiting for the switch\u{2026}")
                    link("Switched on, still waiting? Check again") { press(.checkAgain) }
                }
            }
        }
    }

    @ViewBuilder private var screenDonePage: some View {
        dots(current: SetupRules.missing(facts.permissions).first)
        Gap()
        BigIcon(symbol: "checkmark", tone: .good)
        SetupTitle("Screen recording is allowed")
        SetupWords("Greenroom Lab restarted to finish.")
        Gap()
        Waiting("Next: \(flow.nextName)")
    }

    @ViewBuilder private var questionsPage: some View {
        BigIcon(symbol: "questionmark.circle")
        SetupTitle("A few more from macOS")
        SetupWords("Answer them now, so that none pops up during a test.")
        VStack(alignment: .leading, spacing: 9) {
            can("antenna.radiowaves.left.and.right", "Bluetooth, to switch it on or off")
            can("arrow.down.circle", "Downloads, to tidy it before a test")
            can("rectangle.portrait.and.arrow.right", "Logging out, when your lab asks")
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .labCard(corner: 22)
        SetupSmall("macOS may also ask now and then to keep sharing the screen and audio. Click Allow.")
        Gap()
        if flow.busy {
            Waiting("Answer each box macOS shows\u{2026}")
        } else {
            Button("Continue") { press(.answer) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private func refusedPage(_ p: SetupPermission) -> some View {
        dots(current: nil, off: p)
        SetupTitle(PermissionAskRules.cardTitle(p))
        SetupWords("A test can\u{2019}t start without it. macOS won\u{2019}t ask again.")
        SetupCard { Text("Open Settings, then switch on\nGreenroom Lab Helper under \(p.name).").font(.lab(size: 15, .semibold)) }
        Gap()
        Button("Open Settings") { press(.openSettings) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        Waiting("This turns to a tick by itself.")
    }

    // MARK: 08-16 The lab

    @ViewBuilder private var addToLabPage: some View {
        BigIcon(symbol: "house")
        SetupTitle("Add this laptop to your lab")
        SetupWords("Your lab\u{2019}s admin types a code to add it.")
        Gap()
        if flow.busy {
            Waiting("Getting a code\u{2026}")
        } else {
            Button("Get a code") { press(.getCode) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
        link("Later") { press(.later) }
    }

    @ViewBuilder private var codePage: some View {
        SetupTitle("Give this code to your lab\u{2019}s admin")
        SetupWords("They press Add laptop on the Laptops page and type it.")
        Digits(code: flow.code)
        countdown
        Waiting(flow.note ?? "Waiting for the admin\u{2026}")
        Button("Later") { press(.later) }.buttonStyle(.labPill())
    }

    @ViewBuilder private var countdown: some View {
        switch clock {
        case .fixed(let now): good(now)
        case .live: TimelineView(.periodic(from: .now, by: 1)) { good($0.date) }
        }
    }

    private func good(_ now: Date) -> some View {
        SetupSmall("Good for \(PairingCardRules.countdown(secondsLeft: flow.codeSecondsLeft(now: now)))").monospacedDigit()
    }

    @ViewBuilder private var expiredPage: some View {
        BigIcon(symbol: "clock", tone: .warn)
        SetupTitle("That code ran out")
        SetupWords("A code lasts 10 minutes.")
        if !flow.code.isEmpty { Digits(code: flow.code, old: true) }
        Gap()
        if flow.busy {
            Waiting("Getting a code\u{2026}")
        } else {
            Button("Get a new code") { press(.getCode) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
        link("Later") { press(.later) }
    }

    @ViewBuilder private func problemPage(_ trouble: SetupTrouble) -> some View {
        BigIcon(symbol: trouble == .offline ? "wifi.slash" : "exclamationmark.triangle", tone: .warn)
        SetupTitle(trouble.title)
        SetupWords(trouble.words)
        Gap()
        if trouble.retries { Waiting("Trying again\u{2026}") }
        Button("Try now") { press(.tryNow) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction).disabled(flow.busy)
        link("Later") { press(.later) }
    }

    @ViewBuilder private var questionPage: some View {
        SetupTitle("Join \(flow.claimed)?")
        SetupWords("The lab\u{2019}s admins will be able to:")
        VStack(alignment: .leading, spacing: 9) {
            can("power", "Update, restart, lock, sleep and reset this laptop")
            can("battery.75percent", "See its battery, disk space and what is allowed")
            can("eye", "People testing on it can see and hear you")
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .labCard(corner: 22)
        HStack(spacing: 10) {
            Button("No") { press(.join(false)) }.buttonStyle(.labPill())
            Button("Yes, join") { press(.join(true)) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
        .disabled(flow.busy)
        if let note = flow.note {
            SetupSmall(note, ink: LabColor.amber)
        } else {
            SetupSmall("Needs an administrator\u{2019}s password.")
        }
    }

    private func can(_ symbol: String, _ words: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol).labIcon(14).foregroundStyle(LabColor.act).frame(width: 18).padding(.top, 2)
                .accessibilityHidden(true)
            Text(words).font(.lab(size: 15)).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var readyPage: some View {
        BigIcon(symbol: "checkmark", tone: .good)
        SetupTitle(flow.thisMac ? "This Mac is ready" : "This laptop is ready")
        SetupWords(flow.thisMac ? "Greenroom Lab shows nothing until a test starts." : "It is in \(facts.lab ?? "your lab"). Leave it on and connected.")
        Gap()
        Button("Done") { press(.done) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
    }

    @ViewBuilder private var laterPage: some View {
        BigIcon(symbol: "house")
        SetupTitle("Not in a lab yet")
        SetupWords("Nobody can book this laptop until it is added. Open Greenroom Lab on this Mac when you are ready.")
        if let note = flow.note { SetupSmall(note, ink: LabColor.amber) }
        Gap()
        HStack(spacing: 10) {
            Button("Done") { press(.done) }.buttonStyle(.labPill())
            Button("Add to a lab") { press(.addToLab) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
    }

    // MARK: 17, 18 Opened again

    private var renamingNow: Bool { renaming || startsRenaming }

    @ViewBuilder private var overviewPage: some View {
        VStack(spacing: 10) {
            LabBrandMark(height: 25)
            SetupTitle("\(facts.deviceName) is ready")
        }
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                rowIcon("laptopcomputer")
                if renamingNow {
                    nameField(width: nil, height: 34, submit: saveName)
                    Button("Save", action: saveName).buttonStyle(.labPill(.main, .small))
                } else {
                    Text(facts.deviceName).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Rename") { draft = facts.deviceName; renaming = true }.buttonStyle(.labPill(.white, .small))
                }
            }
            .modifier(SetupRow())
            HStack(spacing: 12) {
                rowIcon("house")
                Text(facts.lab ?? "").lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                Button("Leave lab\u{2026}") { press(.leave) }.buttonStyle(.labPill(.white, .small))
            }
            .modifier(SetupRow())
        }
        ticks
        Gap()
        Button("Done") { press(.done) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
    }

    private func saveName() {
        press(.name(name.wrappedValue))
        renaming = false
    }

    private func rowIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).labIcon(14).frame(width: 18).accessibilityHidden(true)
    }

    private var ticks: some View {
        return HStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(SetupPermission.allCases, id: \.self) { p in
                    PermissionDot(permission: p, state: p.allowed(facts.permissions) ? .allowed : .waiting)
                }
            }
            Spacer(minLength: 0)
            // With one missing this page is not shown (`SetupFlow.needsAll`).
            Text("All allowed").font(.lab(size: 13, .semibold)).foregroundStyle(LabColor.liveText)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .labCard(corner: 22)
    }

    private var leaveSheet: some View {
        ZStack {
            LabColor.sheetScrim
            VStack(alignment: .leading, spacing: 14) {
                Text("Leave \(facts.lab ?? "the lab")?").font(.lab(size: 22, .semibold)).tracking(-0.66)
                    .accessibilityAddTraits(.isHeader)
                Text("Nobody can book this laptop, and its bookings are cancelled. Needs an administrator\u{2019}s password.")
                    .foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                if let note = flow.note { Text(note).font(.lab(size: 13, .semibold)).foregroundStyle(LabColor.amber) }
                HStack(spacing: 10) {
                    Button("Cancel") { press(.cancelLeave) }.buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
                    Button("Leave lab") { press(.confirmLeave) }.buttonStyle(.labPill(.stop))
                }
                .disabled(flow.busy)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .multilineTextAlignment(.leading)
            .padding(24)
            .frame(width: 380)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .accessibilityAddTraits(.isModal)
    }

    private func link(_ words: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(words).labLink() }.buttonStyle(.plain)
    }
}

extension SetupPermission {
    var pageTitle: String {
        switch self {
        case .camera: "Allow the camera"
        case .microphone: "Allow the microphone"
        case .screen: "Allow screen recording"
        case .accessibility: "Allow Accessibility"
        case .inputMonitoring: "Allow Input Monitoring"
        }
    }
}

// MARK: The parts

private struct SetupTitle: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        Text(words).font(.lab(size: 25, .semibold)).tracking(-0.75)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}

private struct SetupWords: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        Text(words).font(.lab(size: 15)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SetupSmall: View {
    let words: String
    var ink: Color
    init(_ words: String, ink: Color = LabColor.muted) { self.words = words; self.ink = ink }
    var body: some View {
        Text(words).font(.lab(size: 13)).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SetupCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 6) { content }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .labCard(corner: 22)
    }
}

private struct Gap: View {
    var body: some View { Color.clear.frame(height: 4) }
}

private struct Waiting: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        HStack(spacing: 9) {
            SetupSpinner()
            Text(words).font(.lab(size: 13.5)).foregroundStyle(LabColor.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BigIcon: View {
    enum Tone { case plain, good, warn }
    var symbol: String
    var tone = Tone.plain

    var body: some View {
        Image(systemName: symbol)
            .labIcon(24)
            .foregroundStyle(tone == .good ? LabColor.liveText : tone == .warn ? LabColor.amber : LabColor.act)
            .frame(width: 58, height: 58)
            .background(tone == .good ? LabColor.liveSoft : tone == .warn ? LabColor.amberSoft : LabColor.quiet,
                        in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct PermissionDot: View {
    /// `done`: a tick (the walk). `allowed`: its own icon on lime (opened again).
    enum State { case waiting, now, done, allowed, off }
    var permission: SetupPermission
    var state: State

    var body: some View {
        Image(systemName: state == .done ? "checkmark" : permission.symbol)
            .labIcon(15)
            .foregroundStyle(ink)
            .frame(width: 38, height: 38)
            .background(fill, in: Circle())
            .overlay { if state == .now { Circle().strokeBorder(LabColor.act, lineWidth: 2) } }
            .accessibilityElement()
            .accessibilityLabel("\(permission.name)\(state == .done || state == .allowed ? ", allowed" : state == .off ? ", off" : state == .now ? ", now" : "")")
    }

    private var ink: Color {
        switch state {
        case .waiting: LabColor.muted
        case .now: LabColor.act
        case .done, .allowed: LabColor.liveText
        case .off: LabColor.amber
        }
    }

    private var fill: Color {
        switch state {
        case .waiting: LabColor.quiet
        case .now: LabColor.surface
        case .done, .allowed: LabColor.liveSoft
        case .off: LabColor.amberSoft
        }
    }
}

/// The code: six sand boxes, a wider gap after the third. Struck through once it has run out.
private struct Digits: View {
    var code: String
    var old = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(code.enumerated()), id: \.offset) { i, digit in
                Text(String(digit))
                    .font(.lab(size: 36, .semibold))
                    .foregroundStyle(old ? LabColor.controlLine : LabColor.ink)
                    .frame(width: 58, height: 76)
                    .overlay { if old { Rectangle().fill(LabColor.controlLine).frame(width: 30, height: 2.5) } }
                    .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.leading, i == 3 ? 12 : 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(old ? "Old code" : "Code") \(code.map(String.init).joined(separator: " "))")
    }
}

private struct SetupRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .labCard(corner: 16)
    }
}

/// "Screen recording is off" (20): in the window, and on the card a test raises.
struct LostContent: View {
    var permission: SetupPermission
    var restarting = false
    var open: () -> Void = {}
    var notNow: () -> Void = {}
    var checkAgain: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            SetupTitle(PermissionAskRules.cardTitle(permission))
            SetupWords(PermissionAskRules.cardWhy(permission))
            SetupCard { Text("In System Settings, switch on \(Text("Greenroom Lab Helper").font(.lab(size: 15, .semibold))).").font(.lab(size: 15)) }
            Gap()
            if restarting {
                Waiting(SetupRules.restarting)
            } else {
                HStack(spacing: 10) {
                    Button(PermissionAskRules.notNow, action: notNow).buttonStyle(.labPill())
                    Button(PermissionAskRules.openSettings, action: open).buttonStyle(.labPill(.main))
                }
                if permission.needsSwitch {
                    Button(action: checkAgain) { Text(SetupRules.checkAgain).labLink() }.buttonStyle(.plain)
                        .help("Restarts Greenroom Lab. Use it if the switch is on and this is still here.")
                }
            }
        }
    }
}

/// One permission, when something in a test needs it and it is missing (`HelperSetupCoordinator`'s card panel).
struct PermissionCardView: View {
    static let width: CGFloat = 420

    var permission: SetupPermission
    var restarting = false
    var done = false
    var open: () -> Void = {}
    var restart: () -> Void = {}
    var later: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            LabBrandMark(height: 25)          // the window's title already says the name
            if done {
                SetupTitle("\(permission.name) is on")
                VStack(spacing: 8) {
                    HelperCheck(size: 48)
                    Text(PermissionAskRules.done).font(.lab(.body, .semibold)).foregroundStyle(LabColor.liveText)
                }
                .accessibilityElement(children: .combine)
            } else {
                LostContent(permission: permission, restarting: restarting, open: open, notNow: later, checkAgain: restart)
            }
        }
        .padding(28)
        .frame(width: Self.width)
        .background(LabColor.surface)
        .labBase()
        .multilineTextAlignment(.center)
    }
}

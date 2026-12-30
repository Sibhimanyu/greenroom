//
//  LabMenuItems.swift
//
//  What Lab's machine menus offer, as rows (`Style/LabMenuRules.swift`): Power, Apps, Input, Website and Wi-Fi (shared
//  by the grid and the machine window) and a card's whole ⋯ menu. No screen and no state of its own: why a row cannot
//  run is handed in, from the function that guards the action. Tested in Lab/Tests/LabMenuItemsTests.swift.
//

import Foundation

/// Where a menu's choices go: why one cannot run now (nil: it can), and running it.
struct LabCommandTarget {
    var blocked: (LabCommand) -> String?
    var send: (LabCommand) -> Void
    /// Left out altogether: this machine's system has no such thing.
    var hidden: (LabCommand) -> Bool = { _ in false }

    /// The reason to fade a whole menu with, nil while any of these can run.
    func allBlocked(_ commands: [LabCommand]) -> String? {
        let shown = commands.filter { !hidden($0) }
        if shown.isEmpty, !commands.isEmpty { return "Not available on this machine." }
        let reasons = shown.map(blocked)
        return reasons.contains(nil) ? nil : reasons.first ?? nil
    }

    /// A row that sends `command`; none when the machine has no such thing.
    func row(_ title: String, _ command: LabCommand, symbol: String? = nil) -> [LabMenuRow] {
        hidden(command) ? [] : [LabMenuRow(title, symbol: symbol, unavailable: blocked(command)) { send(command) }]
    }
}

enum LabMenuItems {
    static let powerCommands: [LabCommand] = [.lock, .displaySleep, .sleep, .restart, .logOut, .shutDown, .keepAwake(true)]
    static let appCommands: [LabCommand] = [.openApp(bundleID: ""), .openURL(""), .hideOtherApps(), .listApps, .quitApp(bundleID: ""),
                                            .forceQuitApp(bundleID: "")]

    static func power(_ target: LabCommandTarget, keepAwake: Bool) -> [LabMenuRow] {
        let awake: [LabMenuRow] = target.hidden(.keepAwake(true)) ? [] : [
            .toggle("Keep awake during session", isOn: keepAwake, unavailable: target.blocked(.keepAwake(true))) {
                target.send(.keepAwake($0))
            },
        ]
        return LabMenuRules.reasonOnce(LabMenuRules.groups([
            target.row("Lock screen", .lock, symbol: "lock")
                + target.row("Sleep display", .displaySleep, symbol: "display")
                + target.row("Sleep", .sleep, symbol: "moon"),
            target.row("Restart\u{2026}", .restart, symbol: "arrow.clockwise")
                + target.row("Log out\u{2026}", .logOut, symbol: "rectangle.portrait.and.arrow.right")
                + target.row("Shut down\u{2026}", .shutDown, symbol: "power"),
            awake,
        ]))
    }

    static func apps(_ target: LabCommandTarget, apps: [LabAppInfo], openApp: @escaping () -> Void, openURL: @escaping () -> Void,
                     refresh: @escaping () -> Void) -> [LabMenuRow] {
        var open: [LabMenuRow] = []
        if !target.hidden(.openApp(bundleID: "")) {
            open.append(LabMenuRow("Open app\u{2026}", unavailable: target.blocked(.openApp(bundleID: "")), action: openApp))
        }
        if !target.hidden(.openURL("")) {
            open.append(LabMenuRow("Open URL\u{2026}", unavailable: target.blocked(.openURL("")), action: openURL))
        }
        open += target.row("Hide other apps", .hideOtherApps())
        // A machine whose apps cannot be quit has no list of what runs.
        let quits = !target.hidden(.quitApp(bundleID: "")) || !target.hidden(.forceQuitApp(bundleID: ""))
        let running: [LabMenuRow] = !quits ? [] : apps.compactMap { app in
            guard let bundleID = app.bundleID else { return nil }
            var row = LabMenuRow.page(app.name) {
                LabMenuRules.reasonOnce(target.row("Quit", .quitApp(bundleID: bundleID))
                    + target.row("Force quit\u{2026}", .forceQuitApp(bundleID: bundleID)))
            }
            row.id = "app-\(app.pid)"
            return row
        }
        let again: [LabMenuRow] = target.hidden(.listApps) || !quits ? [] : [
            LabMenuRow("Refresh list", unavailable: target.blocked(.listApps), action: refresh),
        ]
        // "Refresh" presses and stays, so the new list is read in place.
        let stays = again.map { row -> LabMenuRow in var row = row; row.isStaying = true; return row }
        return LabMenuRules.reasonOnce(LabMenuRules.groups([open, running + stays]))
    }

    /// Type text and the clipboard. `typeWhy`: why nothing can be typed there at all.
    static func input(_ target: LabCommandTarget, typeWhy: String? = nil, typeText: @escaping () -> Void,
                      sendClipboard: @escaping () -> Void) -> [LabMenuRow] {
        var rows: [LabMenuRow] = []
        if !target.hidden(.typeText("")) { rows.append(LabMenuRow("Type text\u{2026}", unavailable: typeWhy, action: typeText)) }
        if !target.hidden(.setClipboard("")) {
            rows.append(LabMenuRow("Send clipboard", unavailable: target.blocked(.setClipboard("")), action: sendClipboard))
        }
        rows += target.row("Get clipboard", .getClipboard)
        return LabMenuRules.reasonOnce(rows)
    }

    static func website(openWhy: String?, closable: Bool, line: String?, show: @escaping (_ closing: Bool) -> Void) -> [LabMenuRow] {
        var rows = [LabMenuRow("Open Website\u{2026}", unavailable: openWhy, help: "Opens a link in a new browser there") { show(false) }]
        if closable { rows.append(LabMenuRow("Close Website") { show(true) }) }
        if let line { rows.append(.note(line, id: "web-line")) }
        return rows
    }

    /// `away`: why the machine cannot be reached at all.
    static func wifi(_ report: LabNetworkReport, away: String? = nil, now: Date = Date(),
                     send: @escaping (LabNetworkRequest) -> Void, pick: @escaping (String) -> Void) -> [LabMenuRow] {
        let facts = [LabMenuRow.note("On \(LabNetworkRules.current(report))", id: "wifi-on"),
                     .note(LabNetworkRules.lockLine(report, now: now), id: "wifi-lock")]
        var actions: [LabMenuRow] = []
        if let ask = LabNetworkRules.lockRequest(report, now: now) {
            actions.append(LabMenuRow(ask.title, id: "wifi-ask", unavailable: away) { send(ask.request) })
        }
        let choices = LabNetworkRules.choices(report)
        var to = LabMenuRow.page("Switch to", unavailable: away) {
            choices.map { ssid in LabMenuRow(ssid, id: "ssid-" + ssid) { pick(ssid) } }
        }
        to.off = choices.isEmpty
        actions.append(to)
        return LabMenuRules.groups([facts, actions])
    }
}

// MARK: A card's ⋯ menu

/// What a card's ⋯ menu is made from, read when the menu is drawn.
struct LabMachineMenuFacts {
    var name: String
    /// Why nothing can be sent to it, nil while it is connected.
    var away: String? = nil
    var recorded = false
    var recordWhy: String? = nil
    var gazeWhy: String? = nil
    var gazeReady = false
    var gazeActive = false
    /// `LabNewbie.openBlockReason`.
    var newbieWhy: String? = nil
    var levels: LabDeviceLevels? = nil
    /// `LabLevelRules.blockReason`.
    var levelsWhy: String? = nil
    var outputs: [LabAudioOutput] = []
    var inputVolume: Double? = nil
    var bluetooth: Bool? = nil
    var target: LabCommandTarget
    var focusSupported = true
    var nightShift = false
    var nightName = "Night Shift"
    var dark = false
    var keepAwake = false
    var wifi: LabNetworkReport? = nil
    var wakeWhy: String? = nil
    var websiteWhy: String? = nil
    var websiteClosable = false
    var websiteLine: String? = nil
    var apps: [LabAppInfo] = []
    var update: LabUpdateDisplay
    var agentVersion: String? = nil
    var setupTitle: String
    var setupWhy: String? = nil
    var prepareWhy: String? = nil
    var afterWhy: String? = nil
    /// This Mac's menu (R54) is its own, shorter one. nil for any other machine.
    var thisMac: LabThisMacMenuState? = nil
}

struct LabThisMacMenuState: Equatable {
    var state: LabThisMacState
    /// Its card's Start was pressed, so there is something to turn off.
    var previewing = false
}

enum LabMachineMenuChoice {
    case open, control, record, stopRecording, calibrateGaze, gazeOff, newbie
    case volume(Double, commit: Bool), mute(Bool), brightness(Double, commit: Bool), bluetooth(Bool)
    case network(LabNetworkRequest), switchNetwork(String)
    case wake, website(closing: Bool), openApp, openURL, refreshApps, typeText, sendClipboard
    case identify, rename, room, update, checkForUpdates, showSetup, remove, prepare, finishTest
    case startThisMac, stopThisMac
}

enum LabMachineMenu {
    static func rows(_ f: LabMachineMenuFacts, choose: @escaping (LabMachineMenuChoice) -> Void) -> [LabMenuRow] {
        if let thisMac = f.thisMac { return rows(f, thisMac: thisMac, choose: choose) }
        var top = [LabMenuRow("Open") { choose(.open) },
                   LabMenuRow("Control", unavailable: f.away) { choose(.control) }]
        if f.recorded {
            top.append(LabMenuRow("Stop Recording") { choose(.stopRecording) })
        } else {
            top.append(LabMenuRow("Record", unavailable: f.recordWhy, help: "Record this machine") { choose(.record) })
        }
        top.append(LabMenuRow(f.gazeReady ? "Recalibrate Gaze (Experimental)" : "Calibrate Gaze (Experimental)", id: "gaze",
                              unavailable: f.gazeWhy, help: "The tester follows nine dots, about 15 seconds") { choose(.calibrateGaze) })
        if f.gazeActive { top.append(LabMenuRow("Turn Gaze Off") { choose(.gazeOff) }) }
        top.append(LabMenuRow("Newbie: AI tester\u{2026} (Experimental)", id: "newbie", unavailable: f.newbieWhy,
                              help: "An AI tester tries a task on this machine") { choose(.newbie) })

        var controls = [LabMenuRow.page("Sound") { sound(f, choose) },
                        .page("Display") { display(f, choose) }]
        if let on = f.bluetooth {
            controls.append(LabMenuRow(on ? "Turn Bluetooth Off" : "Turn Bluetooth On", id: "bluetooth", unavailable: f.away,
                                       help: on ? LabBluetoothRules.caution : nil) { choose(.bluetooth(!on)) })
        }
        if !f.target.hidden(.doNotDisturb(true)) { controls.append(.page("Focus") { focus(f) }) }
        if let report = f.wifi {
            controls.append(.page("Wi-Fi") {
                LabMenuItems.wifi(report, away: f.away, send: { choose(.network($0)) }, pick: { choose(.switchNetwork($0)) })
            })
        }
        controls.append(.page("Power") { LabMenuItems.power(f.target, keepAwake: f.keepAwake) })
        var wake = LabMenuRow("Wake", unavailable: f.wakeWhy) { choose(.wake) }
        // What someone looks for on a machine that is away: there even when it cannot run, with its reason.
        wake.always = true
        controls.append(wake)
        controls += LabMenuItems.website(openWhy: f.websiteWhy, closable: f.websiteClosable, line: f.websiteLine) {
            choose(.website(closing: $0))
        }
        controls.append(.page("Apps") {
            LabMenuItems.apps(f.target, apps: f.apps, openApp: { choose(.openApp) }, openURL: { choose(.openURL) },
                              refresh: { choose(.refreshApps) })
        })
        controls.append(.page("Input") {
            LabMenuRules.groups([
                LabMenuItems.input(f.target, typeWhy: f.away, typeText: { choose(.typeText) }, sendClipboard: { choose(.sendClipboard) }),
                [.note("Send keys is in the machine\u{2019}s window")],
            ])
        })

        let who = [LabMenuRow.page("Identity") {
            [LabMenuRow("Identify", unavailable: f.away) { choose(.identify) },
             LabMenuRow("Rename\u{2026}") { choose(.rename) },
             LabMenuRow("Room\u{2026}") { choose(.room) }]
        }, .page("Agent") { agent(f, choose) }]

        let test = [LabMenuRow("Prepare for test\u{2026}", unavailable: f.prepareWhy) { choose(.prepare) },
                    LabMenuRow("After test: turn things back", unavailable: f.afterWhy) { choose(.finishTest) }]

        let all = LabMenuRules.groups([top, controls, who, test])
        guard let away = f.away else { return LabMenuRules.reasonOnce(all) }
        // Away: the reason once, then only what works.
        return LabMenuRules.groups([[.note(away, id: "away")], LabMenuRules.working(all)])
    }

    /// Only what This Mac can do; what it cannot is not there, with one line saying why.
    private static func rows(_ f: LabMachineMenuFacts, thisMac: LabThisMacMenuState,
                             choose: @escaping (LabMachineMenuChoice) -> Void) -> [LabMenuRow] {
        let why = LabMenuRow.note(LabThisMac.why, id: "this-mac-why")
        var top: [LabMenuRow] = []
        switch thisMac.state {
        case .notIncluded:
            return [.note(LabThisMac.notIncluded, id: "not-included")]
        case .off:
            top.append(LabMenuRow("Start") { choose(.startThisMac) })
        case .failed:
            top.append(LabMenuRow("Try again") { choose(.startThisMac) })
        case .starting, .running:
            if thisMac.previewing, !f.recorded { top.append(LabMenuRow("Turn off") { choose(.stopThisMac) }) }
        }
        top.append(LabMenuRow("Open") { choose(.open) })
        guard thisMac.state == .running else { return LabMenuRules.groups([top, [why]]) }
        if f.recorded {
            top.append(LabMenuRow("Stop Recording") { choose(.stopRecording) })
        } else {
            top.append(LabMenuRow("Record", unavailable: f.recordWhy, help: "Record this Mac") { choose(.record) })
        }
        top.append(LabMenuRow(f.gazeReady ? "Recalibrate Gaze (Experimental)" : "Calibrate Gaze (Experimental)", id: "gaze",
                              unavailable: f.gazeWhy, help: "Follow nine dots, about 15 seconds") { choose(.calibrateGaze) })
        if f.gazeActive { top.append(LabMenuRow("Turn Gaze Off") { choose(.gazeOff) }) }
        top.append(LabMenuRow("Newbie: AI tester\u{2026} (Experimental)", id: "newbie", unavailable: f.newbieWhy,
                              help: "An AI tester tries a task in one app on this Mac") { choose(.newbie) })
        var controls = LabMenuItems.website(openWhy: f.websiteWhy, closable: f.websiteClosable, line: f.websiteLine) {
            choose(.website(closing: $0))
        }
        controls.append(.page("Apps") {
            LabMenuItems.apps(f.target, apps: f.apps, openApp: { choose(.openApp) }, openURL: { choose(.openURL) },
                              refresh: { choose(.refreshApps) })
        })
        let setup = [LabMenuRow(f.setupTitle, id: "setup", unavailable: f.setupWhy) { choose(.showSetup) }]
        return LabMenuRules.reasonOnce(LabMenuRules.groups([top, controls, setup, [why]]))
    }

    private static func sound(_ f: LabMachineMenuFacts, _ choose: @escaping (LabMachineMenuChoice) -> Void) -> [LabMenuRow] {
        let volume = f.levels?.volume
        var out = LabMenuRow.level("Output volume", value: volume, unavailable: volume == nil && f.levelsWhy == nil ? LabLevelRules.noVolume : nil) {
            choose(.volume($0, commit: $1))
        }
        out.off = f.away != nil || f.levelsWhy != nil
        let muted = f.levels?.muted == true
        var mute = LabMenuRow(muted ? "Unmute" : "Mute", id: "mute") { choose(.mute(!muted)) }
        mute.off = volume == nil || f.away != nil
        var rows = [out, mute]
        if !f.target.hidden(.listAudioOutputs) {
            var device = LabMenuRow.page("Output device", unavailable: f.target.blocked(.listAudioOutputs)) {
                f.outputs.map { d in
                    .choice(d.name, id: "output-\(d.id)", chosen: d.current) { f.target.send(.setAudioOutput(id: d.id)) }
                }
            }
            device.off = f.outputs.isEmpty
            rows.append(device)
        }
        if !f.target.hidden(.setInputVolume(0)) {
            rows.append(.level("Input volume", value: f.inputVolume, unavailable: f.target.blocked(.setInputVolume(0))) { value, commit in
                if commit { f.target.send(.setInputVolume(value)) }
            })
        }
        rows = LabMenuRules.reasonOnce(rows)
        return f.levelsWhy.map { LabMenuRules.groups([rows, [.note($0, id: "levels")]]) } ?? rows
    }

    private static func display(_ f: LabMachineMenuFacts, _ choose: @escaping (LabMachineMenuChoice) -> Void) -> [LabMenuRow] {
        let value = f.levels?.brightness
        var level = LabMenuRow.level("Brightness", value: value, unavailable: value == nil ? f.levelsWhy ?? LabLevelRules.noBrightness : nil) {
            choose(.brightness($0, commit: $1))
        }
        level.off = f.away != nil
        let looks = f.target.row(f.nightShift ? "Turn \(f.nightName) off" : "Turn \(f.nightName) on", .nightShift(!f.nightShift))
            + f.target.row(f.dark ? "Light appearance" : "Dark appearance", .appearance(f.dark ? .light : .dark))
        return LabMenuRules.reasonOnce(LabMenuRules.groups([[level], looks]))
    }

    private static func focus(_ f: LabMachineMenuFacts) -> [LabMenuRow] {
        var rows = f.target.row("Do Not Disturb on", .doNotDisturb(true)) + f.target.row("Do Not Disturb off", .doNotDisturb(false))
        // Connected but without the two Shortcuts: what to make, instead of "cannot do this".
        guard f.away == nil, !f.focusSupported else { return LabMenuRules.reasonOnce(rows) }
        rows = rows.map { var row = $0; row.unavailable = nil; row.off = true; return row }
        return LabMenuRules.groups([rows, [.note(LabToastRules.focusHelp(name: f.name), id: "focus-help")]])
    }

    private static func agent(_ f: LabMachineMenuFacts, _ choose: @escaping (LabMachineMenuChoice) -> Void) -> [LabMenuRow] {
        var rows: [LabMenuRow] = []
        switch f.update {
        case let .available(_, version, why):
            rows.append(LabMenuRow(LabUpdateRules.buttonTitle(version: version), id: "update", unavailable: why,
                                   help: "Installs the new agent on this machine") { choose(.update) })
        case let .failed(_, why):
            rows.append(LabMenuRow("Try the Update Again", id: "update", unavailable: why) { choose(.update) })
        default:
            rows.append(.note("Agent \(f.agentVersion ?? "version unknown")", id: "agent-version"))
            rows.append(LabMenuRow("Check for Updates", help: "Asks for the newest agent now") { choose(.checkForUpdates) })
        }
        rows.append(LabMenuRow(f.setupTitle, id: "setup", unavailable: f.setupWhy) { choose(.showSetup) })
        var remove = LabMenuRow("Remove\u{2026}") { choose(.remove) }
        remove.destructive = true
        remove.off = f.recorded
        return LabMenuRules.reasonOnce(LabMenuRules.groups([rows, [remove]]))
    }
}

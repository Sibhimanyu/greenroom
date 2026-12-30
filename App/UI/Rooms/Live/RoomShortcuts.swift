//
//  RoomShortcuts.swift
//  Greenroom Rooms
//
//  The keys that work anywhere: kept on this Mac, and registered with macOS only while a room is open, so that
//  nothing is taken from other apps otherwise. None while VoiceOver runs (Control-Option are its own keys), while a
//  key is being recorded, or with the switch off. Some step aside for other apps (`RoomShortcutNeighbours`).
//

import AppKit
import Combine

@MainActor final class RoomShortcuts: ObservableObject {
    static let shared = RoomShortcuts(
        defaults: .standard,
        register: { wanted, press in
            let failed = HotkeyManager.shared.replaceRoomKeys(wanted.map { key, shortcut in
                HotkeyManager.Hotkey(id: key.rawValue, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { press(key) }
            })
            return Set(failed.compactMap(RoomKey.init(rawValue:)))
        },
        release: { HotkeyManager.shared.releaseRoomKeys() },
        voiceOver: NSWorkspace.shared.isVoiceOverEnabled,
        watching: true)

    typealias Register = (_ wanted: [(RoomKey, RoomShortcut)], _ press: @escaping (RoomKey) -> Void) -> Set<RoomKey>

    static let defaultsKey = "rooms.shortcuts"
    static let anywhereKey = "rooms.shortcuts.overOtherApps"

    /// Each action's key; no entry means it has none.
    @Published private(set) var map: [RoomKey: RoomShortcut] = [:]
    /// Those that do not work now, each with why.
    @Published private(set) var off: [RoomKey: String] = [:]
    @Published private(set) var voiceOver: Bool
    /// "Shortcuts over other apps".
    @Published private(set) var anywhere: Bool
    @Published private(set) var wisprRunning = false
    /// The field that is listening. The keys are let go so that the press reaches it.
    @Published var recording: RoomKey? { didSet { if recording != oldValue { apply() } } }

    private let defaults: UserDefaults
    private let register: Register
    private let release: () -> Void
    /// What a key does in the open room; nil with no room open.
    private var press: ((RoomKey) -> Void)?
    private var front: RoomNeighbourApp?
    private var running: [RoomNeighbourApp] = []
    private var bag: Set<AnyCancellable> = []

    /// `watching`: follows the Mac's VoiceOver and apps. Tests tell it those themselves.
    init(defaults: UserDefaults, register: @escaping Register, release: @escaping () -> Void, voiceOver: Bool,
         watching: Bool = false) {
        self.defaults = defaults
        self.register = register
        self.release = release
        self.voiceOver = voiceOver
        anywhere = defaults.object(forKey: Self.anywhereKey) as? Bool ?? true
        map = Self.map(of: kept)
        if watching { watch() }
    }

    private func watch() {
        NSWorkspace.shared.publisher(for: \.isVoiceOverEnabled).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] on in MainActor.assumeIsolated { self?.voiceOverIs(on) } }.store(in: &bag)
        let center = NSWorkspace.shared.notificationCenter
        Publishers.MergeMany([NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                              NSWorkspace.didTerminateApplicationNotification].map { center.publisher(for: $0) })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.readApps() } }.store(in: &bag)
        readApps()
    }

    private func readApps() {
        func app(_ running: NSRunningApplication) -> RoomNeighbourApp? {
            running.bundleIdentifier.map { RoomNeighbourApp(bundleID: $0, name: running.localizedName ?? "that app") }
        }
        appsAre(front: NSWorkspace.shared.frontmostApplication.flatMap(app),
                running: NSWorkspace.shared.runningApplications.compactMap(app))
    }

    // MARK: The room

    func roomOpened(press: @escaping (RoomKey) -> Void) {
        self.press = press
        apply()
    }

    func roomClosed() {
        press = nil
        recording = nil
        apply()
    }

    // MARK: The Mac

    func voiceOverIs(_ on: Bool) {
        guard on != voiceOver else { return }
        voiceOver = on
        apply()
    }

    /// The app in front and those running. Only a change that matters to the keys registers them again.
    func appsAre(front: RoomNeighbourApp?, running: [RoomNeighbourApp]) {
        let wispr = RoomShortcutNeighbours.wisprRuns(running)
        if wispr != wisprRunning { wisprRunning = wispr }
        let before = RoomShortcutNeighbours.off(map, front: self.front, running: self.running)
        self.front = front
        self.running = running
        if RoomShortcutNeighbours.off(map, front: front, running: running) != before { apply() }
    }

    // MARK: Changing them

    func setAnywhere(_ on: Bool) {
        anywhere = on
        defaults.set(on, forKey: Self.anywhereKey)
        apply()
    }

    func set(_ shortcut: RoomShortcut, for key: RoomKey) { keep { $0[key.rawValue] = [shortcut] } }
    func clear(_ key: RoomKey) { keep { $0[key.rawValue] = [] } }
    /// Put the usual keys back.
    func reset() { keep { $0 = [:] } }

    /// Only what was changed is saved: an empty list is a key cleared.
    private var kept: [String: [RoomShortcut]] {
        defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode([String: [RoomShortcut]].self, from: $0) } ?? [:]
    }

    private static func map(of kept: [String: [RoomShortcut]]) -> [RoomKey: RoomShortcut] {
        var map: [RoomKey: RoomShortcut] = [:]
        for key in RoomKey.allCases {
            if let changed = kept[key.rawValue] { map[key] = changed.first }
        }
        // A usual key somebody gave another action stays with that one.
        let chosen = Set(map.values.map { [$0.keyCode, $0.modifiers] })
        for key in RoomKey.allCases where kept[key.rawValue] == nil {
            let usual = RoomShortcutRules.usual(key)
            if !chosen.contains([usual.keyCode, usual.modifiers]) { map[key] = usual }
        }
        return map
    }

    private static func taken(_ map: [RoomKey: RoomShortcut], _ kept: [String: [RoomShortcut]]) -> [RoomKey: String] {
        var out: [RoomKey: String] = [:]
        for key in RoomKey.allCases where map[key] == nil && kept[key.rawValue] == nil {
            let usual = RoomShortcutRules.usual(key)
            if let other = RoomKey.allCases.first(where: { map[$0].map { $0.keyCode == usual.keyCode && $0.modifiers == usual.modifiers } == true }) {
                out[key] = "\(usual.glyphs) is already \u{201C}\(other.title)\u{201D}"
            }
        }
        return out
    }

    private func keep(_ change: (inout [String: [RoomShortcut]]) -> Void) {
        var now = kept
        change(&now)
        if now.isEmpty { defaults.removeObject(forKey: Self.defaultsKey) }
        else if let data = try? JSONEncoder().encode(now) { defaults.set(data, forKey: Self.defaultsKey) }
        map = Self.map(of: now)
        apply()
    }

    private func apply() {
        // A field listening: the keys are let go, and the rows say what they said.
        guard recording == nil else { return release() }
        guard anywhere, !voiceOver else {
            release()
            off = [:]
            return
        }
        // A usual key already given to another action (a file saved before this one had a key) is said on its row.
        let aside = RoomShortcutNeighbours.off(map, front: front, running: running).merging(Self.taken(map, kept)) { mine, _ in mine }
        guard let press else {
            release()
            off = aside
            return
        }
        let wanted = RoomKey.allCases.compactMap { key in aside[key] == nil ? map[key].map { (key, $0) } : nil }
        off = aside.merging(register(wanted, press).map { ($0, "Used by another app") }) { mine, _ in mine }
    }
}

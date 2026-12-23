//
//  LabPresets.swift
//
//  Named Prepare for test presets (docs/specs/lab-machines.md, "Spin up and reset"): kept as JSON in Lab's support folder,
//  one "Standard test" to start with. The rules (what a preset may hold, what it will do, how to undo it) are pure; tested
//  in Lab/Tests/LabPresetsTests.swift.
//
import Foundation

struct LabNamedPreset: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var preset: LabPreset

    static let standard = LabNamedPreset(id: "standard", name: "Standard test",
                                         preset: LabPreset(quitApps: true, skipUnsaved: true, dnd: true, volume: 0.5, brightness: 0.8,
                                                           hideDesktopIcons: true, keepAwake: true))
}

/// One line of what a preset does, on or off.
struct LabPresetLine: Equatable, Identifiable {
    var id: String
    var title: String
    var detail = ""
    var on: Bool
    /// What the sheet says when the step does not run.
    var offWord = "off"
}

enum LabPresetRules {
    static let maxName = 40

    /// What is wrong with a preset, nil when it can be saved. `others` are the other presets' names.
    static func problem(_ p: LabNamedPreset, others: [String]) -> String? {
        let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Give the preset a name." }
        if name.count > maxName { return "Keep the name under \(maxName) characters." }
        if others.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return "Another preset has this name." }
        if let u = p.preset.openURL, LabSendRules.url(u) == nil { return "The address must be a web address, like example.com." }
        if checklist(p.preset).allSatisfy({ !$0.on }) { return "Choose at least one step." }
        return nil
    }

    /// The preset as saved: trimmed, levels in range, an empty address or app left out.
    static func clean(_ p: LabNamedPreset) -> LabNamedPreset {
        var p = p
        p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        p.preset.skipUnsaved = true
        p.preset.volume = p.preset.volume.map(LabLevelRules.clamp)
        p.preset.brightness = p.preset.brightness.map(LabLevelRules.clamp)
        if let u = p.preset.openURL { p.preset.openURL = u.trimmingCharacters(in: .whitespaces).isEmpty ? nil : (LabSendRules.url(u) ?? u) }
        if let a = p.preset.openApp?.trimmingCharacters(in: .whitespacesAndNewlines) { p.preset.openApp = a.isEmpty ? nil : a }
        return p
    }

    /// Every step, in the order the device runs them.
    static func checklist(_ p: LabPreset) -> [LabPresetLine] {
        [LabPresetLine(id: "quit_apps", title: "Quit all apps", detail: p.quitApps ? "unsaved ones are skipped" : "", on: p.quitApps),
         LabPresetLine(id: "empty_downloads", title: "Move Downloads to a dated folder", on: p.emptyDownloads),
         LabPresetLine(id: "volume", title: "Set volume", detail: p.volume.map(LabLevelRules.percent) ?? "", on: p.volume != nil),
         LabPresetLine(id: "brightness", title: "Set brightness", detail: p.brightness.map(LabLevelRules.percent) ?? "", on: p.brightness != nil),
         LabPresetLine(id: "bluetooth", title: "Bluetooth", detail: bluetoothWord(p.bluetooth), on: p.bluetooth != nil, offWord: "leave"),
         LabPresetLine(id: "dnd", title: "Do Not Disturb on", on: p.dnd),
         LabPresetLine(id: "hide_desktop_icons", title: "Hide desktop icons", on: p.hideDesktopIcons),
         LabPresetLine(id: "open_app", title: "Open app", detail: p.openApp.map(LabKnownApps.name) ?? "", on: p.openApp != nil),
         LabPresetLine(id: "open_url", title: "Open address", detail: p.openURL ?? "", on: p.openURL != nil),
         LabPresetLine(id: "keep_awake", title: "Keep awake", on: p.keepAwake)]
    }

    /// A preset's Bluetooth setting: leave it, or turn it off or on.
    static func bluetoothWord(_ on: Bool?) -> String {
        switch on {
        case .none: "leave"
        case .some(true): "on"
        case .some(false): "off"
        }
    }

    /// The row in Settings.
    static func summary(_ p: LabPreset) -> String {
        checklist(p).filter(\.on).map { line in
            switch line.id {
            case "quit_apps": return "quit apps"
            case "empty_downloads": return "empty Downloads"
            case "volume": return "volume \(line.detail)"
            case "brightness": return "brightness \(line.detail)"
            case "bluetooth": return "Bluetooth \(line.detail)"
            case "dnd": return "Do Not Disturb"
            case "hide_desktop_icons": return "hide icons"
            case "open_app": return "open \(line.detail)"
            case "open_url": return line.detail
            default: return "keep awake"
            }
        }.joined(separator: " \u{00B7} ")
    }

    /// Turns back what a preset did. `nil` (not known, after a relaunch): everything but quitting apps.
    static func after(_ p: LabPreset?) -> LabAfterTest {
        guard let p else { return LabAfterTest(dndOff: true, releaseKeepAwake: true, showDesktopIcons: true) }
        return LabAfterTest(quitApps: p.openApp.map { [$0] }, dndOff: p.dnd, releaseKeepAwake: p.keepAwake, showDesktopIcons: p.hideDesktopIcons)
    }
}

/// The apps offered by name (there is no command to list what is installed).
enum LabKnownApps {
    static let all: [(name: String, bundleID: String)] = [
        ("Safari", "com.apple.Safari"), ("Google Chrome", "com.google.Chrome"), ("Firefox", "org.mozilla.firefox"),
        ("Notes", "com.apple.Notes"), ("TextEdit", "com.apple.TextEdit"), ("Preview", "com.apple.Preview"),
        ("Calculator", "com.apple.calculator")]

    static func name(_ bundleID: String) -> String { all.first { $0.bundleID == bundleID }?.name ?? bundleID }
}

/// The saved presets. A missing or unreadable file gives the standard one; nothing is written until a change.
@MainActor
final class LabPresetStore: ObservableObject {
    static let shared = LabPresetStore()
    static let lastKey = "labLastPreset"

    @Published private(set) var presets: [LabNamedPreset]
    private let file: URL

    init(directory: URL = LabIdentity.supportDirectory()) {
        file = directory.appendingPathComponent("presets.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([LabNamedPreset].self, from: $0) }
        presets = saved.flatMap { $0.isEmpty ? nil : $0 } ?? [.standard]
    }

    func preset(_ id: String) -> LabNamedPreset? { presets.first { $0.id == id } }

    /// Adds or replaces (by id). Returns what is wrong, nil when saved.
    @discardableResult
    func save(_ p: LabNamedPreset) -> String? {
        let p = LabPresetRules.clean(p)
        if let why = LabPresetRules.problem(p, others: presets.filter { $0.id != p.id }.map(\.name)) { return why }
        if let i = presets.firstIndex(where: { $0.id == p.id }) { presets[i] = p } else { presets.append(p) }
        write()
        return nil
    }

    /// Why this preset cannot be deleted, nil when it can.
    var deleteBlockReason: String? { presets.count > 1 ? nil : "Keep at least one preset." }

    func delete(_ id: String) {
        guard deleteBlockReason == nil else { return }
        presets.removeAll { $0.id == id }
        write()
    }

    private func write() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(presets) { try? data.write(to: file, options: .atomic) }
    }
}

//
//  LabDeviceLabelRules.swift
//
//  What a machine is, said short: its OS family (for the glyph) and a plain label ("MacBook Air · M3",
//  "Windows 11 · Intel i7", "Ubuntu 24.04 · Ryzen 7"), from `hello`'s `os` and `device.info`. Pure.
//

import Foundation

enum LabOSFamily: Equatable {
    case mac, windows, linux, unknown

    /// What VoiceOver calls the glyph.
    var name: String {
        switch self {
        case .mac: return "Mac"
        case .windows: return "Windows"
        case .linux: return "Linux"
        case .unknown: return "Computer"
        }
    }
}

struct LabDeviceLabel: Equatable {
    var family: LabOSFamily
    /// Never empty.
    var short: String
}

enum LabDeviceLabelRules {
    static func label(os: String?, modelName: String?, chip: String?, osVersion: String?) -> LabDeviceLabel {
        let family = family(os: os, modelName: modelName, osVersion: osVersion)
        let cpu = cpuName(chip)
        let parts: [String?]
        let fallback: String
        switch family {
        case .mac:
            parts = [macModel(modelName), cpu]
            fallback = "Mac"
        case .windows:
            parts = [windowsName(osVersion) ?? windowsName(os) ?? (cpu == nil ? nil : "Windows"), cpu]
            fallback = "Windows PC"
        case .linux:
            let distro = distroName(osVersion) ?? distroName(os)
            parts = [distro ?? (cpu == nil ? nil : "Linux"), cpu]
            fallback = "Linux PC"
        case .unknown:
            parts = []
            fallback = "Computer"
        }
        var known = parts.compactMap { $0 }
        // A Mac known only by its chip still says it is a Mac.
        if family == .mac, macModel(modelName) == nil, cpu != nil { known.insert("Mac", at: 0) }
        return LabDeviceLabel(family: family, short: known.isEmpty ? fallback : known.joined(separator: " \u{00B7} "))
    }

    /// From `os` ("macos", "windows", "linux", or the host's "macOS 15"); without it, from the model or the version.
    static func family(os: String?, modelName: String? = nil, osVersion: String? = nil) -> LabOSFamily {
        for text in [os, osVersion] {
            let t = text?.lowercased() ?? ""
            // "darwin" has "win" in it, so the Mac is asked first.
            if t.hasPrefix("mac") || t.hasPrefix("darwin") { return .mac }
            if t.hasPrefix("win") || t.hasPrefix("microsoft windows") { return .windows }
            if t.hasPrefix("linux") || distroName(text) != nil { return .linux }
        }
        let model = modelName ?? ""
        if ["MacBook", "Mac mini", "Mac Studio", "Mac Pro", "iMac"].contains(where: model.hasPrefix) { return .mac }
        return .unknown
    }

    /// "MacBook Air (13-inch, M3, 2024)" → "MacBook Air": no size, chip or year.
    static func macModel(_ name: String?) -> String? {
        tidy((name ?? "")
            .replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\b\d+(\.\d+)?(-inch|\s*inch|″|")"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #",?\s*\b(19|20)\d\d\b"#, with: "", options: .regularExpression))
    }

    /// "Apple M3 Pro" → "M3 Pro", "Intel(R) Core(TM) i7-1165G7" → "Intel i7", "AMD Ryzen 7 5800U" → "Ryzen 7".
    /// A name nobody would recognise is left out rather than shown long.
    static func cpuName(_ raw: String?) -> String? {
        guard let clean = tidy((raw ?? "")
            .replacingOccurrences(of: #"(?i)\((r|tm|c)\)|[®™]|\bCPU\b|\bProcessor\b|@.*$"#, with: "", options: .regularExpression))
        else { return nil }
        if clean.hasPrefix("Apple ") { return String(clean.dropFirst(6)) }
        func match(_ pattern: String) -> String? {
            clean.range(of: pattern, options: [.regularExpression, .caseInsensitive]).map { String(clean[$0]) }
        }
        if let ryzen = match(#"Ryzen( AI)?( Threadripper| [3579])?"#) { return ryzen }
        if let ultra = match(#"Ultra [3579]\b"#) { return "Intel \(ultra)" }
        if let core = match(#"\bi[3579]\b"#) { return "Intel \(core.lowercased())" }
        if let line = match(#"Celeron|Pentium|Xeon|Atom"#) { return "Intel \(line)" }
        if let core = match(#"\bCore [3579]\b"#) { return "Intel \(core)" }
        if let snapdragon = match(#"Snapdragon( X( Elite| Plus)?)?"#) { return snapdragon }
        return clean.count <= 20 ? clean : nil
    }

    /// "Windows 11 Pro 23H2", "11" or "10.0.22631" → "Windows 11". nil: no version in the text.
    static func windowsName(_ version: String?) -> String? {
        let text = (version ?? "").trimmingCharacters(in: .whitespaces)
        if let build = text.range(of: #"\b10\.0\.\d{5}"#, options: .regularExpression).flatMap({ Int(text[$0].dropFirst(5)) }) {
            return build >= 22000 ? "Windows 11" : "Windows 10"
        }
        guard let found = text.range(of: #"(?i)^((microsoft )?windows )?(11|10|8\.1|8|7)\b"#, options: .regularExpression),
              let number = text[found].split(separator: " ").last else { return nil }
        return "Windows \(number)"
    }

    private static let distros: [(match: String, name: String)] = [
        ("ubuntu", "Ubuntu"), ("fedora", "Fedora"), ("debian", "Debian"), ("linux mint", "Linux Mint"), ("pop!_os", "Pop!_OS"),
        ("arch linux", "Arch Linux"), ("manjaro", "Manjaro"), ("opensuse", "openSUSE"), ("centos", "CentOS"), ("rocky", "Rocky Linux"),
        ("almalinux", "AlmaLinux"), ("red hat", "Red Hat"), ("raspberry pi", "Raspberry Pi OS"), ("raspbian", "Raspberry Pi OS"),
        ("zorin", "Zorin OS"), ("elementary", "elementary OS"), ("nixos", "NixOS"),
    ]

    /// "Ubuntu 24.04.1 LTS" → "Ubuntu 24.04", "Debian GNU/Linux 12 (bookworm)" → "Debian 12". nil: only a kernel number.
    static func distroName(_ version: String?) -> String? {
        let text = version ?? ""
        guard let distro = distros.first(where: { text.range(of: $0.match, options: .caseInsensitive) != nil }) else { return nil }
        let number = text.range(of: #"\b\d{1,2}(\.\d{1,2})?\b"#, options: .regularExpression).map { " " + text[$0] } ?? ""
        return distro.name + number
    }

    /// The inspector's "System" line: the whole version, under the right name. `system` is the host's word for `os`.
    static func systemLine(system: String, osVersion: String?) -> String? {
        guard let version = tidy(osVersion ?? "") else { return tidy(system) }
        switch family(os: system, osVersion: version) {
        case .mac: return version.lowercased().hasPrefix("mac") ? version : "macOS \(version)"
        case .windows:
            if version.lowercased().contains("windows") { return version }
            return windowsName(version).map { "\($0) (\(version))" } ?? "Windows \(version)"
        case .linux: return distroName(version) != nil || version.hasPrefix("Linux") ? version : "Linux \(version)"
        case .unknown: return version
        }
    }

    /// Spaces collapsed and ends trimmed; nil when nothing is left.
    private static func tidy(_ text: String) -> String? {
        let t = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,-·"))
        return t.isEmpty ? nil : t
    }
}

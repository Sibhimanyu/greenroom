//
//  LabAppUpdateRules.swift
//
//  The Lab Mac app updating itself (docs/specs/lab-web.md LW13): whether this copy looks for updates at all, when the
//  card waits, what the card says and the short lines of "what is new". (LabUpdateRules is another thing: updating a
//  laptop's agent.) Pure: Foundation only; tested in Lab/Tests/LabAppUpdateTests.swift.
//
import Foundation

/// Where an update of this app is.
enum LabAppUpdateStep: Equatable {
    case none
    case checking
    case found(version: String, notes: [String])
    case downloading(Double?)
    case preparing(Double?)
    case ready(version: String)
    case installing
    case upToDate
    case failed
}

struct LabAppUpdateCardContent: Equatable {
    var title: String
    var text: String?
    var notes: [String] = []
    /// Shows a bar; `nil` inside while its length is not known.
    var progress: Double??
    var primary: String?
    var secondary: String?
}

enum LabAppUpdateRules {
    static let updateTitle = "Update and restart"
    static let tooOldTitle = "Update Greenroom Lab to go on"
    static let lookAgain = "Look again"

    /// Never in a development build, never from a build folder, never without the key that updates are signed with.
    static func on(debug: Bool, bundlePath: String, publicKey: String?) -> Bool {
        guard !debug, !(publicKey ?? "").isEmpty else { return false }
        return !["/DerivedData/", "/.build/", "/Build/Products/"].contains { bundlePath.contains($0) }
    }

    /// A restart would cut any of these off, so the card waits.
    static func busy(recording: Bool, session: Bool, upload: Bool) -> Bool { recording || session || upload }

    /// The card to show; nil while nothing is to be said, or while the card waits.
    static func card(step: LabAppUpdateStep, busy: Bool, tooOld: Bool, updatesOn: Bool) -> LabAppUpdateCardContent? {
        if busy { return nil }
        let refused = "This version no longer works with the server."
        switch step {
        case .none:
            guard tooOld else { return nil }
            return LabAppUpdateCardContent(title: tooOldTitle, text: refused, primary: updatesOn ? updateTitle : nil, secondary: "Later")
        case .checking:
            return LabAppUpdateCardContent(title: "Looking for a new version\u{2026}", progress: .some(nil), secondary: "Cancel")
        case .found(let version, let notes):
            return LabAppUpdateCardContent(title: tooOld ? tooOldTitle : "Greenroom Lab \(version) is here",
                                           text: tooOld ? refused : nil, notes: notes, primary: updateTitle, secondary: "Later")
        case .downloading(let part):
            return LabAppUpdateCardContent(title: "Downloading the update", progress: .some(part), secondary: "Cancel")
        case .preparing(let part):
            return LabAppUpdateCardContent(title: "Getting the update ready", progress: .some(part))
        case .ready(let version):
            return LabAppUpdateCardContent(title: "Greenroom Lab \(version) is ready", primary: updateTitle, secondary: "Later")
        case .installing:
            return LabAppUpdateCardContent(title: "Restarting\u{2026}", progress: .some(nil))
        case .upToDate:
            if tooOld {
                return LabAppUpdateCardContent(title: tooOldTitle, text: "There is no newer version yet. Try again later.",
                                               primary: lookAgain, secondary: "Later")
            }
            return LabAppUpdateCardContent(title: "Lab is up to date", secondary: "OK")
        case .failed:
            return LabAppUpdateCardContent(title: tooOld ? tooOldTitle : "The update did not work",
                                           text: "Check your connection and try again.", primary: lookAgain, secondary: tooOld ? "Later" : "OK")
        }
    }

    /// Release notes (HTML or plain text) as at most `limit` short plain lines.
    static func notes(_ raw: String?, limit: Int = 5) -> [String] {
        guard var text = raw else { return [] }
        for tag in ["</li>", "</p>", "</h1>", "</h2>", "</h3>", "</ul>", "<br>", "<br/>", "<br />"] {
            text = text.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        text = text.replacingOccurrences(of: "<(style|script)[^>]*>[\\s\\S]*?</\\1>", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, plain) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: plain)
        }
        let lines = text.split(whereSeparator: \.isNewline).map {
            var line = $0.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "-*#\u{2022}".contains(first) { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return line
        }.filter { !$0.isEmpty }
        return Array(lines.prefix(limit))
    }
}

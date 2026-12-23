//
//  LabAskRules.swift
//
//  "Ask on <machine>": asking the tester's Mac for a permission it lacks (PROTOCOL.md 6.19). The words, and which
//  permission a refused command was missing. Foundation only; tested in Lab/Tests/LabAskTests.swift.
//
import Foundation

enum LabAskRules {
    static func title(machine: String) -> String { "Ask on \(machine)" }

    /// What happened, for the toast.
    static func words(_ result: CommandOutcome, permission: SetupPermission, name: String, family: LabOSFamily = .mac) -> String {
        guard result.ok else { return result.reason ?? "Could not ask on \(name) for \(permission.name)." }
        switch result.text {
        case "allowed": return "\(permission.name) is already allowed on \(name)."
        case "prompted": return "\(LabPlatformCopy.asker(family)) is asking for \(permission.name) on \(name)."
        default: return "\(name) now shows a card asking for \(permission.name)."
        }
    }

    /// The permission a failed command says it lacks, nil when it failed for another reason. `missing` is what the
    /// machine last reported as off.
    static func permission(refusing command: LabCommand, code: String?, missing: [SetupPermission]) -> SetupPermission? {
        guard code == "permission" else { return nil }
        switch command {
        case .typeText, .quitApp, .forceQuitApp, .hideOtherApps, .prepare, .finish:
            return missing.contains(.accessibility) ? .accessibility : nil
        default:
            return missing.count == 1 ? missing[0] : nil
        }
    }
}

//
//  LabScreenEngineStub.swift
//
//  Stand-ins for the analysis engine, which is written on another branch (docs/specs/lab.md R51). DELETE at merge, and
//  take it out of Lab/project.yml: the real `LabScreenAnalyzer`, `LabScreenStore` and `LabTroubleRules` replace it.
//
import Foundation

enum LabScreenAnalyzer {
    static func analyze(screen: URL, pointer: LabPointerTrack?, progress: @escaping @Sendable (Double) -> Void) async throws -> LabScreenFile {
        LabScreenFile()
    }
}

enum LabScreenStore {
    static func load(device: String, for take: URL) -> LabScreenFile? {
        guard let data = try? Data(contentsOf: LabTakeFiles.screensURL(device: device, for: take)),
              let file = try? JSONDecoder().decode(LabScreenFile.self, from: data), file.version == LabScreenFile.currentVersion else { return nil }
        return file
    }

    static func save(_ file: LabScreenFile, device: String, for take: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(file) else { return false }
        return (try? data.write(to: LabTakeFiles.screensURL(device: device, for: take), options: .atomic)) != nil
    }
}

enum LabTroubleRules {
    static func find(screens: LabScreenFile?, pointer: LabPointerTrack?, keysMs: [Int], speech: [(start: Int, end: Int)], events: [LabEvent],
                     device: String?, totalMs: Int, inputWasOff: Bool) -> [LabTrouble] { [] }

    static func words(_ t: LabTrouble) -> String {
        switch t.kind {
        case .repeatedClicks: return "\(t.count) clicks in one place"
        case .unansweredClick: return "A click that changed nothing"
        case .longPause: return "A long pause"
        case .backAndForth: return "Went back and forth between two pages"
        }
    }
}

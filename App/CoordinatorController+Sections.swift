//
//  CoordinatorController+Sections.swift
//  Greenroom
//
//  Sections (docs/specs/sections.md SC5 to SC8). Watches which presenter is on air and tells `CoHostService` to start a section when it
//  changes. Never touches `PresenterRTC`: it only reads `onAirSlot` and `presenters`. The rules are `SectionRules` (tested).
//
import Combine
import Foundation

@MainActor
final class SectionWatch {
    static let shared = SectionWatch()
    private var cancel: AnyCancellable?
    private var previous: SectionRules.Presenter?

    /// From `enterStage`: follows the on-air slot until `stop()`.
    func start() {
        guard cancel == nil else { return }
        let rtc = PresenterRTC.shared
        previous = Self.presenter(slot: rtc.onAirSlot, in: rtc.presenters)
        cancel = rtc.$onAirSlot.removeDuplicates().dropFirst().sink { [weak self] slot in
            // `presenters` is published after the slot in the same turn: read it on the next one.
            DispatchQueue.main.async {
                guard let self else { return }
                let next = Self.presenter(slot: slot, in: PresenterRTC.shared.presenters)
                let prev = self.previous
                self.previous = next
                CoHostService.shared.presenterChanged(prev: prev, next: next)
            }
        }
    }

    func stop() { cancel = nil; previous = nil }

    static func presenter(slot: Int?, in list: [HotSwitchRules.Presenter]) -> SectionRules.Presenter? {
        guard let slot else { return nil }
        let name = list.first { $0.slot == slot }?.name ?? ""
        return SectionRules.Presenter(slot: slot, name: name)
    }
}

extension CoordinatorController {
    /// The Stage console's New section (button, key N) and the global shortcut: a name typed or picked, empty for "Section N".
    func newSection(named name: String = "", slot: Int? = nil) {
        CoHostService.shared.startSection(name: name, slot: slot, source: .manual)
    }
}

//
//  LabAppUpdateModel.swift
//
//  What the update card shows and what its buttons do. The work is behind `LabAppUpdateActions` (`LabAppUpdater`, which
//  drives Sparkle), so tests and renders need no Sparkle.
//
import Combine
import Foundation

@MainActor
protocol LabAppUpdateActions: AnyObject {
    /// "Update and restart" and "Look again".
    func update()
    /// "Later", "Cancel" and "OK".
    func putOff()
}

@MainActor
final class LabAppUpdateModel: ObservableObject {
    @Published var step = LabAppUpdateStep.none
    /// A session, a recording or an upload is on: the card waits.
    @Published var busy = false
    /// The server refused this version.
    @Published var tooOld = false
    /// This copy looks for updates (`LabAppUpdateRules.on`).
    let updatesOn: Bool
    weak var actions: LabAppUpdateActions?
    /// "Later" on the refusal: said again only after the app is opened again or a check is asked for.
    private(set) var putOffRefusal = false

    init(updatesOn: Bool) { self.updatesOn = updatesOn }

    var card: LabAppUpdateCardContent? { LabAppUpdateRules.card(step: step, busy: busy, tooOld: tooOld, updatesOn: updatesOn) }

    /// The server said 426 for this version.
    func refused() {
        if !putOffRefusal { tooOld = true }
    }

    func pressPrimary() { actions?.update() }

    func pressSecondary() {
        if tooOld { putOffRefusal = true; tooOld = false }
        actions?.putOff()
        step = .none
    }

    func askedAgain() { putOffRefusal = false }
}

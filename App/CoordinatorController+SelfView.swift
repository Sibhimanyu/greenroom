//
//  CoordinatorController+SelfView.swift
//  Greenroom
//
//  Record mode's self view (App/RecordSelfViewRules.swift): the person's last choice (bubble or window, hidden or not) is
//  saved here and applied to `RecordSelfViewHost` whenever what it depends on changes: the session mode, the Record pill
//  (`RecordingChrome` says when it is up), the camera, the mirror. View-only: nothing here reaches the recorded picture.
//
import Foundation

extension RecordSelfViewRules.Choice {
    static let formKey = "selfView.form"
    static let hiddenKey = "selfView.hidden"

    static func load(from defaults: UserDefaults) -> Self {
        Self(form: defaults.string(forKey: formKey).flatMap(RecordSelfViewRules.Form.init(rawValue:)) ?? .bubble,
             hidden: defaults.bool(forKey: hiddenKey))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(form.rawValue, forKey: Self.formKey)
        defaults.set(hidden, forKey: Self.hiddenKey)
    }
}

extension CoordinatorController {

    /// The Me cell is in the Record pill: plain Record with a camera on.
    var showsSelfViewCell: Bool {
        RecordSelfViewRules.cellOffered(session: sessionMode, cameraOn: !cameraIsOff)
    }

    var selfViewHidden: Bool { selfViewChoice.hidden }

    /// The Me cell: shown or hidden again, in the same form.
    func toggleSelfView() { selfViewChoice = selfViewChoice.toggled() }

    /// `RecordingChrome` calls this as the Record pill comes and goes.
    func setSelfViewPill(up: Bool) {
        guard selfViewPillUp != up else { return }
        selfViewPillUp = up
        syncSelfView()
    }

    /// Puts on screen what the person chose, if the self view is offered now; lets everything go otherwise.
    func syncSelfView() {
        selfViewHost.onOpenAsWindow = { [weak self] in
            guard let self else { return }
            self.selfViewChoice = self.selfViewChoice.openedAsWindow()
        }
        selfViewHost.onWindowClosed = { [weak self] in
            guard let self else { return }
            self.selfViewChoice = self.selfViewChoice.windowClosed()
        }
        let offered = RecordSelfViewRules.offered(session: sessionMode, pillUp: selfViewPillUp, cameraOn: !cameraIsOff)
        let form = RecordSelfViewRules.presentation(selfViewChoice, offered: offered)
        selfViewHost.apply(form, stage: stage, mirror: cameraMirror)
    }
}

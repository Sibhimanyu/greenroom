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

    /// The choice in force: this session's (a workspace's Self view piece) or the saved one. The person's own changes
    /// edit the session's while it holds, else the saved choice.
    var selfViewEffective: RecordSelfViewRules.Choice {
        get { RecordSelfViewRules.effective(saved: selfViewChoice, session: selfViewSession) }
        set {
            if selfViewSession != nil { selfViewSession = newValue; syncSelfView() } else { selfViewChoice = newValue }
        }
    }

    var selfViewHidden: Bool { selfViewEffective.hidden }

    /// The Me cell: shown or hidden again, in the same form.
    func toggleSelfView() { selfViewEffective = selfViewEffective.toggled() }

    /// The layout engine placed a workspace's Self view piece: the window form, shown, at `frame`, for this session.
    func placeSelfViewFromWorkspace(frame: CGRect) {
        guard let choice = RecordSelfViewRules.workspaceChoice(explicitPass: true) else { return }
        selfViewSession = choice
        selfViewPlacedFrame = frame
        selfViewPlacementSerial += 1
        syncSelfView()
    }

    /// The Record workspace closed: the saved choice rules again.
    func clearSelfViewPlacement() {
        guard selfViewSession != nil || selfViewPlacedFrame != nil else { return }
        selfViewSession = nil
        selfViewPlacedFrame = nil
        syncSelfView()
    }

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
            self.selfViewEffective = self.selfViewEffective.openedAsWindow()
        }
        selfViewHost.onWindowClosed = { [weak self] in
            guard let self else { return }
            self.selfViewEffective = self.selfViewEffective.windowClosed()
        }
        let offered = RecordSelfViewRules.offered(session: sessionMode, pillUp: selfViewPillUp, cameraOn: !cameraIsOff,
                                                  placed: selfViewSession != nil)
        let form = RecordSelfViewRules.presentation(selfViewEffective, offered: offered)
        selfViewHost.apply(form, stage: stage, mirror: cameraMirror, windowFrame: selfViewPlacedFrame,
                           placementSerial: selfViewPlacementSerial)
    }
}

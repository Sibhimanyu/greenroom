//
//  ZoomRecordingSettingsStore.swift
//  Greenroom
//
//  Drives the "Zoom recording" group (spec docs/specs/zoom-recording-settings.md):
//  load the account's two recording settings, save one change, read it back.
//  The decisions are ZoomRecordingSettingsModel's; this only does the calls.
//
import Foundation

@MainActor
final class ZoomRecordingSettingsStore: ObservableObject {
    typealias Rules = ZoomRecordingSettingsRules
    @Published private(set) var model = ZoomRecordingSettingsModel()

    /// The current Zoom route, nil with no connection. Read fresh each call.
    private let access: () -> ZoomRESTAccess?
    private let log: (String) -> Void
    private let includeMeetingAudio: () -> Bool

    init(access: @escaping () -> ZoomRESTAccess?, includeMeetingAudio: @escaping () -> Bool = { true },
         log: @escaping (String) -> Void) {
        self.access = access
        self.includeMeetingAudio = includeMeetingAudio
        self.log = log
    }

    /// R8: keeps "Record to computer files" on while the meeting's audio is wanted. Reads the
    /// account's setting and, only when Zoom says it is off, turns it on and reads it back.
    /// Returns what Zoom says afterwards (nil when it could not ask). Never asks the person.
    @discardableResult
    func ensureLocalRecording() async -> Bool? {
        guard let access = access() else { return nil }
        guard case .reading(let before) = await read(access) else { return nil }
        if case .saving = model.state {} else { model.reading = before }
        guard Rules.turnsOnLocalRecording(before, includeMeetingAudio: includeMeetingAudio()) else {
            model.localLockedOff = false
            return before.localRecording
        }
        let write: Rules.WriteResult
        do {
            let (status, body) = try await access.patchUserSettings(Rules.patchBody(.localRecording(true)))
            write = Rules.writeResult(status: status, body: body)
        } catch {
            write = .failed(error.localizedDescription)
        }
        guard write == .ok, case .reading(let after) = await read(access) else {
            log("Couldn\u{2019}t turn on Record to computer files in your Zoom account.")
            return before.localRecording
        }
        if case .saving = model.state {} else { model.reading = after }
        if after.localRecording == true {
            model.localLockedOff = false
            log("Turned on Record to computer files in your Zoom account, so recordings can include the meeting\u{2019}s audio.")
        } else {
            model.localLockedOff = true
            log(Rules.lockedOffSentence)
        }
        return after.localRecording
    }

    var ownApps: Bool { access()?.isOwnApps ?? false }

    private func read(_ access: ZoomRESTAccess) async -> ZoomRecordingSettingsRules.Answer {
        do {
            let (status, body) = try await access.userSettings()
            return ZoomRecordingSettingsRules.interpret(status: status, body: body)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func load() async {
        guard let access = access() else { model.loadFinished(nil); return }
        model.startLoading()
        let answer = await read(access)
        model.loadFinished(answer)
        if case .failed(let why) = answer { log("Couldn\u{2019}t read your Zoom recording settings: \(why)") }
        if case .reading(let r) = answer, Rules.turnsOnLocalRecording(r, includeMeetingAudio: includeMeetingAudio()) {
            await ensureLocalRecording()
        }
    }

    func set(_ change: ZoomRecordingSettingsRules.Change) async {
        guard let access = access(), model.ask(change) else { return }
        let write: ZoomRecordingSettingsRules.WriteResult
        do {
            let (status, body) = try await access.patchUserSettings(ZoomRecordingSettingsRules.patchBody(change))
            write = ZoomRecordingSettingsRules.writeResult(status: status, body: body)
        } catch {
            write = .failed(error.localizedDescription)
        }
        let readBack: ZoomRecordingSettingsRules.Answer? = write == .ok ? await read(access) : nil
        model.saveFinished(asked: change, write: write, readBack: readBack)
        if case .kept = model.state { log("Zoom kept a recording setting as it was (asked: \(change)).") }
    }
}

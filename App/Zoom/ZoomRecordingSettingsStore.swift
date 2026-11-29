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
    @Published private(set) var model = ZoomRecordingSettingsModel()

    /// The current Zoom route, nil with no connection. Read fresh each call.
    private let access: () -> ZoomRESTAccess?
    private let log: (String) -> Void

    init(access: @escaping () -> ZoomRESTAccess?, log: @escaping (String) -> Void) {
        self.access = access
        self.log = log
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

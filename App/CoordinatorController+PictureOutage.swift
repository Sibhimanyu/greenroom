import Foundation

/// The camera or screen that stopped sending while a take rolls (`PictureOutageRules`): one notification per outage, and the
/// same line on the island until it is back.
extension CoordinatorController {

    enum PictureSource: String, CaseIterable {
        case camera, screen

        var title: String { self == .camera ? "No picture from the camera" : "No picture from the screen" }
        var detail: String {
            self == .camera ? "The recording keeps going. Check the camera is connected."
                            : "The recording keeps going. Check the screen you share."
        }
    }

    struct PictureOutageState {
        var since: TimeInterval?
        var toast: UUID?
    }

    func pictureTick() {
        let now = ProcessInfo.processInfo.systemUptime
        let health = isRecording ? stage?.pictureHealth() : nil
        for source in PictureSource.allCases {
            var state = pictureOutages[source] ?? PictureOutageState()
            switch source {
            case .camera:
                state.since = health.flatMap { PictureOutageRules.cameraOutageStart(ages: $0.cameraAges, now: now, previous: state.since) }
            case .screen:
                state.since = health?.screenDown == true ? (state.since ?? now) : nil
            }
            switch PictureOutageRules.notice(outageStart: state.since, now: now, rolling: isRecording, notified: state.toast != nil) {
            case .none:
                break
            case .say:
                let toast = IslandToast(title: source.title, detail: source.detail, kind: .failure, duration: nil, hasAction: true)
                state.toast = toast.id
                NotchStatusController.shared.showToast(toast) {}
                Notifier.post(title: source.title, body: source.detail)
                log("Warning: \(source.title). \(source.detail)")
            case .clear:
                if let id = state.toast { NotchStatusController.shared.removeToast(id) }
                state.toast = nil
                if isRecording { log("The \(source.rawValue) is sending a picture again.") }
            }
            pictureOutages[source] = state
        }
    }
}

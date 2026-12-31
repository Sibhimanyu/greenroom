//
//  RoomSessionsSaveCopyApp.swift
//  Greenroom Rooms
//
//  `RoomSaveCopy` put on the app's Activity centre and toasts.
//

import Foundation

extension RoomSaveCopy {
    static let app = RoomSaveCopy(
        board: JobCenter.shared,
        write: { try await RoomEditRender.export(take: $0, to: $1, onProgress: $2) },
        say: { ToastController.show($0.title, detail: $0.detail, kind: $0.failed ? .failure : .success) })
}

extension JobCenter: RoomJobBoard {
    func add(_ item: JobItem, cancel: @escaping () -> Void, start: @escaping () -> Void) {
        var controls = Controls()
        controls.cancel = cancel
        controls.start = start
        add(item, controls: controls)
    }

    func progressed(_ id: String, _ fraction: Double) { update(id, progress: fraction) }
    func done(_ id: String) { finish(id) }
}

//
//  RoomLiveAway.swift
//  Greenroom Rooms
//
//  When whoever was talking to the live "Describe it" page is no longer at it: its microphone stops.
//

import AppKit
import Combine

extension RoomLiveModel {
    /// The rooms window, gone or back.
    static func window(_ name: Notification.Name, app: NotificationCenter = .default) -> AnyPublisher<Void, Never> {
        app.publisher(for: name)
            .filter { ($0.object as? NSWindow).map { MainWindow.matches(identifier: $0.identifier?.rawValue) } == true }
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    /// The Mac going to sleep, or the rooms window closing.
    static func away(app: NotificationCenter = .default,
                     mac: NotificationCenter = NSWorkspace.shared.notificationCenter) -> AnyPublisher<Void, Never> {
        mac.publisher(for: NSWorkspace.willSleepNotification).map { _ in () }
            .merge(with: window(NSWindow.willCloseNotification, app: app))
            .eraseToAnyPublisher()
    }
}

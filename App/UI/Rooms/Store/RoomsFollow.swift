//
//  RoomsFollow.swift
//  Greenroom Rooms
//
//  The engine publishes far more than the rooms window shows. The window does not observe it: it follows only the
//  few values it reads without a model, and draws again when one of them is really different. A view that starts
//  reading another engine value adds it here, or takes it from the model.
//

import Combine
import Foundation

/// What the rooms window reads from the engine besides the store's model and lists. `Page` is the engine's own.
struct RoomsEngineShown<Page: Equatable>: Equatable {
    var roomIsOpen = false
    var showOnboarding = false
    /// Where something outside rooms asked to go.
    var page: Page
    // What a recordings list's Delete asks about, each time it is drawn (`RoomSessionsReader.blocked`).
    var isRecording = false
    var isSaving = false
    var takeBusy = false
    var countingDown = false
    var sessionPath: String? = nil
    var uploading = false
    /// Recordings whose length would not read: their rows say they are damaged.
    var unreadable = 0
}

@MainActor final class RoomsFollow<Value: Equatable>: ObservableObject {
    @Published private(set) var value: Value
    private var watch: AnyCancellable?

    /// `changes` says something may be different, before it is (`objectWillChange`): `read` is asked a turn later.
    init(_ changes: AnyPublisher<Void, Never>, read: @escaping @MainActor () -> Value) {
        value = read()
        watch = changes.receive(on: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated {
                let next = read()
                if let self, next != self.value { self.value = next }
            }
        }
    }
}

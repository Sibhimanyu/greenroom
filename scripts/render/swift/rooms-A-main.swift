// Worker A: the rooms list. Owned by worker A.
import SwiftUI

MainActor.assumeIsolated {
    RoomsRender.run(["open-a-few-rooms", "open-first-time", "open-many-rooms", "open-dark"]) { store in
        AnyView(RoomsListView(list: store.list, actions: store.actions).environment(\.roomsPerson, "Sam Lee"))
    }
}

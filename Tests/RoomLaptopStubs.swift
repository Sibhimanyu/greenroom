import Foundation

/// The screen capture asks which windows to leave in a whole display share. The real one watches the app's own windows
/// and cannot be in the test bundle; `RoomLaptopPictureTests` never captures a screen.
enum ShareVisibleWindows {
    struct FilterState: Equatable {
        var windowNumbers: Set<Int> = []
        var hiddenAppIDs: Set<String> = []
        var hiddenPIDs: Set<pid_t> = []
        var runningHiddenIDs: Set<String> = []
    }

    struct CaptureList: Equatable {
        var lets: Set<Int> = []
        var trying: Set<Int> = []
    }

    static var filterState: FilterState { FilterState() }
    static func setCapture(_ capture: UUID, _ list: CaptureList?) {}
    static func tryingCapture(_ capture: UUID, _ numbers: Set<Int>) {}
    static func setCaptureFellBack(_ fellBack: Bool) {}
}

/// The screen capture writes into the app's session log.
@MainActor
enum CoordinatorController {
    static func sessionLog(_ line: String) {}
}

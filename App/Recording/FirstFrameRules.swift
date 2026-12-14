import Foundation

// Spec: studio-recording R78
// The first frame of a take already has every picture the take is going to have. The program draws its
// owner pieces (screen, camera) from the Stage's layer feed, and a take's first program frames can come
// before that feed has delivered (the feed starts when the recorder joins), so a frame written then shows
// Ink and whichever camera arrived by another road. Foundation only.

/// Which pieces of the owner's picture there are, expected or seen.
struct FirstFramePieces: Equatable {
    var screen = false
    var camera = false
    var camera2 = false

    static let none = FirstFramePieces()
    var isEmpty: Bool { !screen && !camera && !camera2 }

    /// Words for each expected piece `have` lacks, in picture order.
    func missing(from have: FirstFramePieces) -> [String] {
        var out: [String] = []
        if screen, !have.screen { out.append("screen") }
        if camera, !have.camera { out.append("camera") }
        if camera2, !have.camera2 { out.append("camera 2") }
        return out
    }
}

/// What to do with a video frame while the take waits for its first one.
struct FirstFrameGate {
    enum Admission: Equatable {
        case write
        case hold
        /// The patience ran out: write this one, and say which pieces never came.
        case writeAnyway(missing: [String])
    }

    /// How long a take waits for its pieces before starting without them.
    static let patience: TimeInterval = 3

    let expected: FirstFramePieces
    let startedAt: Double
    private(set) var isOpen: Bool
    private var readyAfter: Double?
    private var lastHave = FirstFramePieces.none

    init(expected: FirstFramePieces, startedAt: Double) {
        self.expected = expected
        self.startedAt = startedAt
        self.isOpen = expected.isEmpty
    }

    /// A layer frame (stamped `at`, the stage's clock) carrying `have`. One frame must hold all of them: the
    /// program draws from one at a time.
    mutating func noteLayers(have: FirstFramePieces, at time: Double) {
        guard !isOpen, readyAfter == nil else { return }
        lastHave = have
        if expected.missing(from: have).isEmpty { readyAfter = time }
    }

    /// A program frame stamped `frameTime` (the stage's clock) is up; `now` is the host clock. Only a frame
    /// stamped after the complete layer frame is known to have been drawn from it.
    mutating func admit(frameTime: Double, now: Double) -> Admission {
        if isOpen { return .write }
        if let ready = readyAfter, frameTime > ready { isOpen = true; return .write }
        if now - startedAt >= Self.patience {
            isOpen = true
            return .writeAnyway(missing: expected.missing(from: lastHave))
        }
        return .hold
    }
}

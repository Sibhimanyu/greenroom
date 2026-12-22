//
//  LabLiveGaze.swift
//
//  EXPERIMENTAL (R44): one machine's camera, watched while its gaze is on. About ten frames a second go through Vision on a
//  queue of its own (a frame is skipped when the last one is not done). During a calibration the frames are kept; the dots
//  then fit the model, and every frame after gives a smoothed screen position. Nothing leaves this Mac.
//
import CoreVideo
import Foundation

final class LabLiveGaze: @unchecked Sendable {
    private let queue = DispatchQueue(label: "lab.gaze.live", qos: .utility)
    private let lock = NSLock()
    private var busy = false
    private var nextAt = 0.0
    // On `queue` only.
    private var kept: [LabGazeFrame]?
    private var model: LabRidgeModel?
    private var filter = LabGazeLiveFilter()
    private let analyse: (CVPixelBuffer, Int) -> LabGazeFrame

    /// Every analysed frame: its time (host ms), whether a face was seen, and where it looks (once calibrated). Off the
    /// main thread.
    var onFrame: ((_ ms: Int, _ face: Bool, _ sample: LabGazeSample?) -> Void)?

    init(analyse: @escaping (CVPixelBuffer, Int) -> LabGazeFrame = { LabGazeAnalyzer.frame($0, atMs: $1) }) {
        self.analyse = analyse
    }

    /// A camera picture, from any queue.
    func offer(_ picture: LabPicture) {
        let t = picture.hostTime
        lock.lock()
        let take = !busy && t >= nextAt
        if take { busy = true; nextAt = t + 1 / LabGazeAnalyzer.framesPerSecond - 0.02 }
        lock.unlock()
        guard take else { return }
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            let frame = analyse(picture.buffer, Int((t * 1000).rounded()))
            kept?.append(frame)
            let sample = model.flatMap { LabGazeRules.predict(frame, with: $0) }.map { filter.add($0) }
            onFrame?(frame.t, frame.features != nil, sample)
        }
    }

    /// The dots are about to show: the old calibration goes and frames are kept.
    func beginCalibration() {
        queue.async { [self] in kept = []; model = nil; filter = LabGazeLiveFilter() }
    }

    /// Fits what was kept to the dots (times in host ms). The answer comes on the main queue, after the frames before it.
    func finishCalibration(dots: [LabGazeDot], aspect: Double, done: @escaping (LabGazeRules.Fit?) -> Void) {
        queue.async { [self] in
            let fit = LabGazeRules.fit(frames: kept ?? [], dots: dots, aspect: aspect)
            kept = nil
            model = fit?.model
            DispatchQueue.main.async { done(fit) }
        }
    }

    /// Waits for the frame in hand (tests).
    func drain() { queue.sync {} }
}

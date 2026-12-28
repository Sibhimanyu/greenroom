//
//  LabLiveGaze.swift
//
//  EXPERIMENTAL (R44): one machine's camera, watched while its gaze is on. At most about ten pictures a second are read, on
//  a queue of its own; while one is being read only the newest one waiting is kept, so video is never held up. During a
//  calibration what is seen is kept; the dots then fit it (with the small appearance model, B16, when it is installed, else
//  the basic method), and every picture after gives a filtered screen position. Nothing leaves this Mac.
//
import CoreVideo
import Foundation

final class LabLiveGaze: @unchecked Sendable {
    private let queue = DispatchQueue(label: "lab.gaze.live", qos: .utility)
    private let lock = NSLock()
    private var busy = false
    private var pending: LabPicture?
    private var nextAt = 0.0
    // On `queue` only.
    private var kept: [LabGazeSeen]?
    private var generation = 0
    private var calibration: LabGazeCalibration?
    private var net: LabGazeNet?
    private var fixation = LabGazeLiveFixation()
    private var smoothing = LabGazeLiveFilter()

    private let see: (CVPixelBuffer, Int) -> LabGazeSeen
    private let loadNet: () -> LabGazeNet?
    /// How long after the last dot pictures still count: a camera that runs behind is still sending that dot.
    private let settle: Double

    /// Every analysed frame: its time (host ms), whether a face was seen, and where it looks (once calibrated). Off the
    /// main thread.
    var onFrame: ((_ ms: Int, _ face: Bool, _ sample: LabGazeSample?) -> Void)?

    init(see: @escaping (CVPixelBuffer, Int) -> LabGazeSeen = { LabGazeAnalyzer.see($0, atMs: $1) },
         net: @escaping () -> LabGazeNet? = { LabGazeModels.net(.b16) }, settle: Double = 0.7) {
        self.see = see
        self.loadNet = net
        self.settle = settle
    }

    /// A camera picture, from any queue.
    func offer(_ picture: LabPicture) {
        lock.lock()
        guard picture.hostTime >= nextAt else { lock.unlock(); return }
        if busy { pending = picture; lock.unlock(); return }
        busy = true
        nextAt = picture.hostTime + 1 / LabGazeAnalyzer.framesPerSecond - 0.02
        lock.unlock()
        queue.async { [self] in read(picture) }
    }

    private func read(_ picture: LabPicture) {
        autoreleasepool {
            let seen = see(picture.buffer, Int((picture.hostTime * 1000).rounded()))
            kept?.append(seen)
            var sample: LabGazeSample?
            if let calibration, let observation = try? LabGazeObservation(seen, net: calibration.method == .vision ? nil : net),
               let raw = calibration.predict(observation) {
                sample = calibration.method == .vision ? smoothing.add(raw) : fixation.add(raw)
            }
            onFrame?(seen.frame.t, seen.hasFace, sample)
        }
        lock.lock()
        let next = pending
        pending = nil
        if let next { nextAt = next.hostTime + 1 / LabGazeAnalyzer.framesPerSecond - 0.02 } else { busy = false }
        lock.unlock()
        if let next { queue.async { [self] in read(next) } }
    }

    /// The dots are about to show: the old calibration goes and pictures are kept.
    func beginCalibration() {
        queue.async { [self] in
            generation += 1
            kept = []; calibration = nil; fixation = LabGazeLiveFixation(); smoothing = LabGazeLiveFilter()
        }
        // Loaded ahead of the fit, and not on the watcher's queue: the pictures of the dots must not wait for it.
        let load = loadNet
        DispatchQueue.global(qos: .utility).async { _ = load() }
    }

    /// Fits what was kept to the dots (times in host ms). The answer comes on the main queue.
    func finishCalibration(dots: [LabGazeDot], aspect: Double, done: @escaping (LabGazeCalibration?, LabGazeCapture) -> Void) {
        queue.async { [self] in
            let asked = generation
            queue.asyncAfter(deadline: .now() + settle) { [self] in
                guard asked == generation else { return }
                // Only what belongs to the dots (and the delay after them) is worth keeping.
                let first = dots.map(\.startMs).min() ?? 0, last = (dots.map(\.endMs).max() ?? 0) + LabGazeCheck.largestDelayMs
                let capture = LabGazeCapture(frames: (kept ?? []).filter { $0.frame.t >= first && $0.frame.t <= last }, dots: dots, aspect: aspect)
                kept = nil
                net = loadNet()
                calibration = LabGazeCalibration.make(capture, net: net)
                let made = calibration
                DispatchQueue.main.async { done(made, capture) }
            }
        }
    }

    /// Waits for the pictures in hand (tests).
    func drain() {
        repeat { queue.sync {} } while isBusy
    }

    private var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return busy }
}

//
//  FollowMeHub.swift
//  Greenroom
//
//  Follow me on stage (docs/specs/studio-recording.md, R59): the one place the camera picture's per-camera "Follow me"
//  option is applied. The compositors that draw the picture (`ChannelCompositor` for Zoom, `ShotDrawing` for every scene's
//  My camera box and Me) hand each camera image here with its slot; the hub offers the frame to that camera's
//  `CameraFollower` and returns the image cut to the crop, or the image itself when the camera is not followed.
//  Followers are kept by camera id, so Auto-switch gives each camera its own state, and detection runs only while a
//  followed camera's picture is being drawn (R59.5). Nothing here is on the main thread: `configure` is called from
//  there, `follow` from the drawing queues; one lock guards the tables.
//

import CoreImage
import CoreVideo
import Foundation

final class FollowMeHub {
    static let shared = FollowMeHub()

    enum Slot { case first, second }

    private let lock = NSLock()
    private var followers: [String: CameraFollower] = [:]
    private var visionIDs: Set<String> = []
    private var firstID = "", secondID = ""
    /// Where lines go (the session log); set by the coordinator.
    var onLog: ((String) -> Void)?

    /// Main thread. `vision`: the cameras kept on the person by our crop (Center Stage cameras are not here).
    /// `first` and `second` are the cameras behind the two slots right now (in Auto-switch, `first` is the live one).
    func configure(vision: Set<String>, first: String, second: String) {
        lock.lock()
        visionIDs = vision; firstID = first; secondID = second
        let all = followers
        lock.unlock()
        for (id, follower) in all where !vision.contains(id) { follower.setEnabled(false) }   // eases out, then goes idle
        for id in vision {
            lock.lock()
            let existing = followers[id]
            lock.unlock()
            existing?.setEnabled(true)
        }
    }

    /// `image` as the camera in `slot` shows it: cut to the person while that camera is followed (or still easing out),
    /// else unchanged. `buffer` is the camera's own frame, what detection looks at (never copied at full size).
    func follow(_ image: CIImage, buffer: CVPixelBuffer?, slot: Slot) -> CIImage {
        lock.lock()
        let id = slot == .first ? firstID : secondID
        var follower = followers[id]
        if follower == nil, !id.isEmpty, visionIDs.contains(id) {
            let made = CameraFollower()
            made.label = slot == .first ? "main camera" : "second camera"
            made.onLog = { [weak self] line in self?.onLog?(line) }
            made.setEnabled(true)
            followers[id] = made
            follower = made
        }
        if let f = follower, f.isIdle { followers[id] = nil; follower = nil }
        lock.unlock()
        guard let follower else { return image }
        if let buffer { follower.offer(buffer) }
        guard let crop = follower.crop(now: ProcessInfo.processInfo.systemUptime) else { return image }
        let e = image.extent
        guard e.width > 1, e.height > 1 else { return image }
        let rect = FollowMeRules.pixelRect(crop: crop, extent: e)
        return image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX + e.minX, y: -rect.minY + e.minY))
    }

    /// A camera closed or changed: its framing starts over.
    func reset(id: String) {
        lock.lock(); let f = followers[id]; lock.unlock()
        f?.reset()
    }
}

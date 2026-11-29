//
//  VideoSizeMemory.swift
//  Greenroom
//
//  Zoom's size limit for our video, remembered across meetings (Foundation
//  only, Tests/VideoSizeMemoryTests.swift, docs/specs/meeting-video-size.md).
//  Zoom usually offers 1920x1080 at setup and lowers it a moment later
//  ("320x180, 640x480; suggested 640x480"). On 2026-11-29 12:08 it never sent
//  the lower offer (the meeting started with video off and Greenroom turned it
//  on); 1920x1080 went out and Zoom showed only the centre third of it, in the
//  self view and to everyone (owner: "the feed from my screen was zoomed in").
//
import Foundation

enum VideoSizeMemory {
    struct Offer: Equatable {
        var sizes: [Size]
        var suggested: Size
    }
    struct Size: Equatable {
        var width: Int, height: Int, fps: Int
        var area: Int { width * height }
    }

    /// R1: the offer to start from. Zoom's setup offer, unless an earlier
    /// meeting in this run was lowered by Zoom to something smaller; then that
    /// lower offer stands until Zoom says otherwise in this meeting.
    static func startingOffer(setup: Offer, remembered: Offer?) -> (offer: Offer, fromMemory: Bool) {
        guard let remembered, remembered.suggested.area < setup.suggested.area else { return (setup, false) }
        return (remembered, true)
    }

    /// R2: seconds after sending starts with no size change from Zoom before
    /// the log warns that the setup size is still in use.
    static let quietWarning: TimeInterval = 5
}

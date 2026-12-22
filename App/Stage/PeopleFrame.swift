//
//  PeopleFrame.swift
//  Greenroom
//
//  One video frame as the drawing takes it (`ShotDrawing`); `ZoomPeopleVideoFeed` makes them. Its own file so the drawing
//  compiles in the tests without the Zoom SDK.
//
import CoreMedia
import CoreVideo

/// One video frame of one person (or of the share), on the host clock.
struct PeopleFrame {
    /// The person's Zoom user id; for the share, the share source id.
    var userID: UInt32
    var isShare: Bool
    /// `kCVPixelFormatType_420YpCbCr8Planar`, from a pool: do not keep it long.
    var pixelBuffer: CVPixelBuffer
    /// The host clock when the frame arrived.
    var hostTime: CMTime
    var width: Int
    var height: Int
}

//
//  RecordingSafety.swift
//  Greenroom
//
//  The one place that makes a take's files survive a crash (docs/specs/studio-recording.md R126). Every
//  `AVAssetWriter` that writes a file of a take (the flat recording, each layer, each voice, the people's
//  and the share's files) is configured with `apply(to:)`: a header first, then a self-contained fragment
//  every `fragmentSeconds`, so a kill -9 or a power cut leaves a file that plays up to its last fragment.
//  `shouldOptimizeForNetworkUse` must be false with fragments (the writer would try to move the header
//  to the front at the end, which a fragmented file does not have).
//
//  Not covered by it, on purpose: the clip buffer (segments in memory, never a file), the Screenroom's
//  scratch WAV and the editor's exports (an interrupted export is simply run again).
//  `SourceScanTests.testEveryTakeWriterIsFragmentedThroughRecordingSafety` fails on a writer that is not.
//

import AVFoundation
import CoreMedia

enum RecordingSafety {
    /// How long a piece of a file is before it is closed on disk. A keyframe starts every video fragment
    /// (`StageEncoderRules.keyframeSeconds` equals it), so each fragment plays by itself.
    static let fragmentSeconds: Double = 2
    /// Voices are written half as long: a quiet voice is padded to only a second behind the take, so its
    /// last piece would otherwise trail by up to 4 s (crash-safe-recording R1).
    static let voiceFragmentSeconds: Double = fragmentSeconds / 2

    static func fragmentInterval(seconds: Double = fragmentSeconds) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600)
    }

    /// Call before `startWriting()`.
    static func apply(to writer: AVAssetWriter, fragmentSeconds seconds: Double = fragmentSeconds) {
        writer.movieFragmentInterval = fragmentInterval(seconds: seconds)
        writer.shouldOptimizeForNetworkUse = false
    }
}

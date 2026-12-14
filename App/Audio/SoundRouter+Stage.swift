//
//  SoundRouter+Stage.swift
//  Greenroom
//
//  The screen capture's sound, as the router takes it: a capture buffer becomes a block, or is said once to be unmixable.
//

import CoreMedia
import Foundation

extension SoundRouter {
    func deliver(_ source: SoundRoutes.Source, capture buffer: CMSampleBuffer) {
        guard !sinks(for: source).isEmpty else { return }
        guard let converted = AudioMixer.floats(from: buffer) else { noteUnmixable(); return }
        deliver(source, SoundBlock(samples: converted.samples, time: converted.time))
    }
}

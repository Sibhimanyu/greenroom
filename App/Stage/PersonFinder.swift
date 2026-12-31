//
//  PersonFinder.swift
//  Greenroom
//
//  Apple's person finding on one frame, for `PersonMatte`: the mask of the main person, made from that frame and no other.
//  Nothing is carried from the frame before except which person is the main one (`MainPersonSelector`), so the mask never
//  trails a moving person. Chosen by measuring (29 Dec, .context/d29-matte/): `.balanced`, then fitted to the picture's own
//  edges by `MatteGPU`, is as good at the edge as `.accurate` and a third of its cost.
//

import CoreVideo
import Vision

/// One camera's person finding. Used from that camera's frame queue only.
final class PersonFinder {

    private let request = VNGeneratePersonSegmentationRequest()
    private let selector = MainPersonSelector()

    init() {
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    /// The main person in `frame`: one component, 8 bits, Vision's own size. Nil when Vision fails or is still loading.
    func find(_ frame: CVPixelBuffer) -> CVPixelBuffer? {
        let found: CVPixelBuffer? = PersonFindingTurn.shared.live {   // one at a time in the whole app: see the file
            (try? VNImageRequestHandler(cvPixelBuffer: frame, options: [:]).perform([request])) != nil ? request.results?.first?.pixelBuffer : nil
        }
        guard let found else { return nil }
        CVPixelBufferLockBaseAddress(found, [])
        defer { CVPixelBufferUnlockBaseAddress(found, []) }
        if let base = CVPixelBufferGetBaseAddress(found) {
            selector.select(base.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidth(found),
                            height: CVPixelBufferGetHeight(found), bytesPerRow: CVPixelBufferGetBytesPerRow(found))
        }
        return found
    }

    /// The camera restarted: the main person is chosen afresh.
    func reset() { selector.reset() }
}

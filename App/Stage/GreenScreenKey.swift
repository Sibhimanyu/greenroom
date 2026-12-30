//
//  GreenScreenKey.swift
//  Greenroom
//
//  The webcam shape's green screen key as a colour cube, for drawing takes and scenes that ask for it
//  (`StageRenderer`, `WebcamShape.greenScreen`). The live camera's green screen is `PersonMatte`'s, not this.
//

import CoreImage
import Foundation

enum GreenScreenKey {

    /// The key as a colour cube (distance in CbCr from key green, smoothed; spill pulled towards grey).
    static func makeCube() -> CIFilter? {
        let filter = CIFilter(name: "CIColorCube")
        filter?.setValue(cubeSize, forKey: "inputCubeDimension")
        filter?.setValue(keyData, forKey: "inputCubeData")
        return filter
    }

    private static let cubeSize = 64
    /// The cube is 4 MB: made once, on first need, and shared.
    private static let keyData = cubeData()

    private static func cubeData() -> Data {
        let n = cubeSize
        let similarity: Float = 0.4, smoothness: Float = 0.08, spill: Float = 0.1
        func cbcr(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float) {
            (-0.100644 * r - 0.338572 * g + 0.439216 * b + 0.501961,
             0.439216 * r - 0.398942 * g - 0.040274 * b + 0.501961)
        }
        let key = cbcr(0, 1, 0)
        var data = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let rf = Float(r) / Float(n - 1), gf = Float(g) / Float(n - 1), bf = Float(b) / Float(n - 1)
            let c = cbcr(rf, gf, bf)
            let dist = ((c.0 - key.0) * (c.0 - key.0) + (c.1 - key.1) * (c.1 - key.1)).squareRoot()
            let base = dist - similarity
            let alpha = powf(min(1, max(0, base / smoothness)), 1.5)
            let spillAmount = powf(min(1, max(0, base / spill)), 1.5)
            let grey = rf * 0.2126 + gf * 0.7152 + bf * 0.0722
            let nr = grey + (rf - grey) * spillAmount
            let ng = grey + (gf - grey) * spillAmount
            let nb = grey + (bf - grey) * spillAmount
            // CIColorCube wants premultiplied output.
            data[i] = nr * alpha; data[i + 1] = ng * alpha; data[i + 2] = nb * alpha; data[i + 3] = alpha
            i += 4
        } } }
        return data.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

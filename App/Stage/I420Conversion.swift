//
//  I420Conversion.swift
//  Greenroom
//
//  Zoom's frames reach the program as planar I420 (`420YpCbCr8Planar`, P2), a
//  format Core Image does not read (its extent comes back empty), so each frame is
//  converted to BGRA with vImage before it is drawn. Video range (16 to 235) is
//  assumed, as P2 ignores the SDK's limited flag; BT.709 from 720 lines up, 601
//  below. Foundation, CoreVideo and Accelerate only, so the tests compile it.
//

import Accelerate
import CoreVideo
import Foundation

enum I420Conversion {
    /// A new BGRA buffer of the same size, or nil when the frame is not planar I420 or conversion failed.
    static func bgra(from planar: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetPixelFormatType(planar) == kCVPixelFormatType_420YpCbCr8Planar,
              CVPixelBufferGetPlaneCount(planar) == 3 else { return nil }
        let width = CVPixelBufferGetWidth(planar), height = CVPixelBufferGetHeight(planar)
        guard width > 0, height > 0 else { return nil }

        var made: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                                           kCVPixelBufferMetalCompatibilityKey: true]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made) == kCVReturnSuccess,
              let out = made else { return nil }

        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                            YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 1)
        var info = vImage_YpCbCrToARGB()
        guard let matrix = height >= 720 ? kvImage_YpCbCrToARGBMatrix_ITU_R_709_2 : kvImage_YpCbCrToARGBMatrix_ITU_R_601_4 else { return nil }
        guard vImageConvert_YpCbCrToARGB_GenerateConversion(matrix, &range, &info, kvImage420Yp8_Cb8_Cr8,
                                                            kvImageARGB8888, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }

        CVPixelBufferLockBaseAddress(planar, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer {
            CVPixelBufferUnlockBaseAddress(out, [])
            CVPixelBufferUnlockBaseAddress(planar, .readOnly)
        }
        func plane(_ i: Int) -> vImage_Buffer? {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(planar, i) else { return nil }
            return vImage_Buffer(data: base, height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(planar, i)),
                                 width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(planar, i)),
                                 rowBytes: CVPixelBufferGetBytesPerRowOfPlane(planar, i))
        }
        guard var y = plane(0), var cb = plane(1), var cr = plane(2),
              let outBase = CVPixelBufferGetBaseAddress(out) else { return nil }
        var dest = vImage_Buffer(data: outBase, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                 rowBytes: CVPixelBufferGetBytesPerRow(out))
        guard vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&y, &cb, &cr, &dest, &info, nil, 255,
                                                     vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        // ARGB to BGRA.
        var map: [UInt8] = [3, 2, 1, 0]
        guard vImagePermuteChannels_ARGB8888(&dest, &dest, &map, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return out
    }
}

import XCTest

/// The geometry around the appearance model (R44), with made-up faces and pictures: no Vision, no weights.
final class LabGazeGeometryTests: XCTestCase {
    private let camera = LabGazeCamera.assumed(width: 640, height: 480)

    private func projected(rotation v: SIMD3<Double>, translation t: SIMD3<Double>) -> [SIMD2<Double>] {
        let r = LabMat3.rotation(v)
        return LabGazeGeometry.faceModel.map { camera.project(r * $0 + t) }
    }

    func testTheAssumedCameraGrowsWithThePicture() {
        XCTAssertEqual(camera.focal, 600)
        XCTAssertEqual(LabGazeCamera.assumed(width: 1280, height: 720), LabGazeCamera(focal: 1200, cx: 640, cy: 360))
    }

    func testThePoseIsRecoveredFromTheSixLandmarks() throws {
        for (v, t) in [(SIMD3(0.0, 0.0, 0.0), SIMD3(0.0, 0.0, 550.0)), (SIMD3(0.15, -0.3, 0.1), SIMD3(60.0, -30.0, 450.0)),
                       (SIMD3(-0.1, 0.45, -0.25), SIMD3(-90.0, 40.0, 700.0))] {
            let pose = try XCTUnwrap(LabGazeGeometry.pose(points: projected(rotation: v, translation: t), camera: camera))
            let expected = LabMat3.rotation(v)
            for i in 0..<9 { XCTAssertEqual(pose.rotation.m[i], expected.m[i], accuracy: 1e-4) }
            XCTAssertEqual(pose.translation.x, t.x, accuracy: 0.1)
            XCTAssertEqual(pose.translation.z, t.z, accuracy: 0.5)
            XCTAssertLessThan(pose.misfit, 1e-4)
        }
    }

    func testLandmarksThatAreNoFaceDoNotFit() throws {
        var points = projected(rotation: SIMD3(0, 0, 0), translation: SIMD3(0, 0, 500))
        points[4] = SIMD2(points[0].x - 60, points[0].y - 90)
        points[5] = SIMD2(points[3].x + 70, points[3].y - 20)
        let pose = try XCTUnwrap(LabGazeGeometry.pose(points: points, camera: camera))
        XCTAssertGreaterThan(pose.misfit, LabGazeGeometry.largestMisfit)
    }

    func testTheVirtualCameraLooksStraightAtTheFaceWithTheRollTakenOut() throws {
        let points = projected(rotation: SIMD3(0.1, -0.2, 0.3), translation: SIMD3(70, 30, 480))
        let pose = try XCTUnwrap(LabGazeGeometry.pose(points: points, camera: camera))
        let n = try XCTUnwrap(LabGazeGeometry.normalise(pose: pose, camera: camera))
        func warped(_ p: SIMD2<Double>) -> SIMD2<Double> {
            let q = n.homography * SIMD3(p.x, p.y, 1)
            return SIMD2(q.x / q.z, q.y / q.z)
        }
        // The face's middle lands in the middle of the crop.
        let middle = warped(camera.project(n.centre))
        XCTAssertEqual(middle.x, 112, accuracy: 0.01)
        XCTAssertEqual(middle.y, 112, accuracy: 0.01)
        // The eyes are level: the head's roll is gone.
        let left = warped(points[0]), right = warped(points[3])
        XCTAssertLessThan(abs(left.y - right.y), 6)
        XCTAssertGreaterThan(right.x, left.x)
        // At the normalised distance the outer eye corners (90 mm) are about 90 * 960 / 600 px apart.
        XCTAssertEqual(right.x - left.x, 144, accuracy: 15)
        // The rotation is a rotation.
        let identity = n.rotation * n.rotation.transposed
        for i in 0..<9 { XCTAssertEqual(identity.m[i], LabMat3.identity.m[i], accuracy: 1e-9) }
    }

    func testTheWarpCopiesSwapsToRGBAndLeavesTheOutsideBlack() throws {
        let width = 4, height = 3
        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height { for x in 0..<width { let i = (y * width + x) * 4; bgra[i] = UInt8(x * 10); bgra[i + 1] = UInt8(y * 10); bgra[i + 2] = 200 } }
        func warp(_ h: LabMat3) throws -> [UInt8] {
            try XCTUnwrap(bgra.withUnsafeBufferPointer {
                LabGazeGeometry.warp(bgra: $0.baseAddress!, width: width, height: height, bytesPerRow: width * 4, homography: h, size: 4)
            })
        }
        let same = try warp(.identity)
        XCTAssertEqual(Array(same[(1 * 4 + 2) * 3..<(1 * 4 + 2) * 3 + 3]), [200, 10, 20])
        XCTAssertEqual(Array(same[(3 * 4) * 3..<(3 * 4) * 3 + 3]), [0, 0, 0], "below the picture")
        // Moved right by one and a half pixels: the first pixel is outside, the third halfway between two sources.
        let moved = try warp(LabMat3(m: [1, 0, 1.5, 0, 1, 0, 0, 0, 1]))
        XCTAssertEqual(Array(moved[0..<3]), [0, 0, 0])
        XCTAssertEqual(moved[2 * 3 + 2], 5, "between blue 0 and blue 10")
        XCTAssertNil(bgra.withUnsafeBufferPointer {
            LabGazeGeometry.warp(bgra: $0.baseAddress!, width: width, height: height, bytesPerRow: 16, homography: LabMat3(m: [Double](repeating: 0, count: 9)))
        })
    }

    func testTheGazeRayMeetsTheScreen() {
        let screen = SIMD2(300.0, 200.0)
        // A face straight ahead, 600 mm away, looking straight at the camera: the middle of the screen's top edge.
        let centre = SIMD3(0.0, 0.0, 600.0)
        let straight = LabGazeGeometry.screenPoint(pitch: 0, yaw: 0, rotation: .identity, centre: centre, screenMm: screen)
        XCTAssertEqual(straight.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(straight.y, 0, accuracy: 1e-9)
        // Looking down (negative pitch gives a positive y) lands lower on the screen.
        let down = LabGazeGeometry.screenPoint(pitch: -atan(100.0 / 600), yaw: 0, rotation: .identity, centre: centre, screenMm: screen)
        XCTAssertEqual(down.y, 0.5, accuracy: 1e-3)
        // Toward the picture's left is toward the person's right, the screen's right half.
        let right = LabGazeGeometry.screenPoint(pitch: 0, yaw: atan(75.0 / 600), rotation: .identity, centre: centre, screenMm: screen)
        XCTAssertEqual(right.x, 0.75, accuracy: 1e-3)
    }

    func testEyesAndTheSixPoints() throws {
        func eye(_ x: Double, open: Double) -> [SIMD2<Double>] {
            [SIMD2(x, 100), SIMD2(x + 15, 100 - open / 2), SIMD2(x + 30, 100), SIMD2(x + 15, 100 + open / 2)]
        }
        XCTAssertEqual(LabGazeGeometry.openness(eye(0, open: 9)), 0.3, accuracy: 1e-9)
        XCTAssertTrue(LabGazeGeometry.eyesClosed([eye(0, open: 1), eye(60, open: 1)]))
        XCTAssertFalse(LabGazeGeometry.eyesClosed([eye(0, open: 1), eye(60, open: 8)]), "a wink can still be read")
        XCTAssertFalse(LabGazeGeometry.eyesClosed([]))
        let nose = [SIMD2(40.0, 140.0), SIMD2(45, 150), SIMD2(52, 138), SIMD2(46, 120)]
        // Given in the other order, the eyes come out left to right.
        let six = try XCTUnwrap(LabGazeGeometry.six(eyes: [eye(60, open: 8), eye(0, open: 8)], nose: nose))
        XCTAssertEqual(six.map(\.x), [0, 30, 60, 90, 40, 52])
        XCTAssertNil(LabGazeGeometry.six(eyes: [eye(0, open: 8)], nose: nose))
    }
}

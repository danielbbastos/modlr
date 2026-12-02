//
//  OrbitPivotTests.swift
//  openshape3dTests
//
//  The orbit turns about the point the drag starts on (`OrbitPivot`), and
//  `TurntableCamera.orbit(…pivot:)` keeps that point still on screen.
//

import XCTest
import simd
import Euclid
@testable import openshape3d

final class OrbitPivotTests: XCTestCase {

    // MARK: Camera

    private func screen(_ p: SIMD3<Float>, _ camera: TurntableCamera, size: CGSize) -> CGPoint {
        let clip = camera.viewProjection(aspect: Float(size.width / size.height)) * SIMD4(p, 1)
        let ndc = SIMD2(clip.x, clip.y) / clip.w
        return CGPoint(x: CGFloat(ndc.x + 1) / 2 * size.width,
                       y: CGFloat(1 - ndc.y) / 2 * size.height)
    }

    func testOrbitingAboutAPivotKeepsItStillOnScreen() {
        let size = CGSize(width: 1000, height: 800)
        var camera = TurntableCamera()
        camera.target = SIMD3(0, 0, 0)
        camera.distance = 200
        let pivot = SIMD3<Float>(30, 10, -20)
        let before = screen(pivot, camera, size: size)
        for delta in [CGSize(width: 40, height: 0), CGSize(width: 0, height: -25),
                      CGSize(width: -60, height: 35)] {
            camera.orbit(deltaPixels: delta, viewportSize: size, pivot: pivot)
            let after = screen(pivot, camera, size: size)
            XCTAssertEqual(after.x, before.x, accuracy: 0.05, "the pivot stays put (\(delta))")
            XCTAssertEqual(after.y, before.y, accuracy: 0.05, "the pivot stays put (\(delta))")
        }
    }

    func testThePivotTurnsTheViewLikeAPlainOrbit() {
        let size = CGSize(width: 1000, height: 800)
        var plain = TurntableCamera()
        var pivoted = plain
        plain.orbit(deltaPixels: CGSize(width: 50, height: 20), viewportSize: size)
        pivoted.orbit(deltaPixels: CGSize(width: 50, height: 20), viewportSize: size,
                      pivot: SIMD3(5, 2, 1))
        XCTAssertEqual(pivoted.azimuth, plain.azimuth, accuracy: 1e-6)
        XCTAssertEqual(pivoted.elevation, plain.elevation, accuracy: 1e-6)
        XCTAssertEqual(pivoted.distance, plain.distance)
    }

    func testNoPivotTurnsAboutTheTarget() {
        let size = CGSize(width: 1000, height: 800)
        var camera = TurntableCamera()
        camera.target = SIMD3(3, 4, 5)
        camera.orbit(deltaPixels: CGSize(width: 50, height: 20), viewportSize: size, pivot: nil)
        XCTAssertEqual(camera.target, SIMD3(3, 4, 5))
    }

    // MARK: Choosing the pivot

    /// Looking straight down −Z: screen x = world x, screen y = −world y.
    private func flat(_ p: SIMD3<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(-p.y)) }

    private func box(_ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> OrbitPivot.Solid {
        let corners = (0..<8).map { i in
            SIMD3<Float>(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z)
        }
        let size = hi - lo
        return OrbitPivot.Solid(points: corners, centroid: (lo + hi) / 2,
                                volume: size.x * size.y * size.z)
    }

    func testADragOnASolidTurnsAboutThePointUnderTheFinger() {
        let hit = SIMD3<Float>(1, 2, 3)
        let pivot = OrbitPivot.choose(touch: CGPoint(x: 1, y: -2), hit: hit,
                                      solids: [box(.zero, SIMD3(10, 10, 10))], project: flat)
        XCTAssertEqual(pivot, hit)
    }

    func testOffTheOnlySolidTurnsAboutItsNearestPoint() {
        // A 10 mm box at the origin; the finger is to its right, level with
        // its top: the nearest corner is (10, 10, ·).
        let solid = box(.zero, SIMD3(10, 10, 10))
        let pivot = OrbitPivot.choose(touch: CGPoint(x: 40, y: -10), hit: nil,
                                      solids: [solid], project: flat)
        XCTAssertEqual(pivot?.x, 10)
        XCTAssertEqual(pivot?.y, 10)
    }

    func testBetweenTwoSolidsTurnsAboutTheirCentreOfMass() {
        // Two equal boxes, 100 mm apart; the finger in the gap between them
        // is nearer their common centre than either box's nearest corner.
        let a = box(SIMD3(-60, -5, -5), SIMD3(-50, 5, 5))
        let b = box(SIMD3(50, -5, -5), SIMD3(60, 5, 5))
        let pivot = OrbitPivot.choose(touch: CGPoint(x: 2, y: 0), hit: nil,
                                      solids: [a, b], project: flat)
        XCTAssertEqual(pivot, SIMD3(0, 0, 0))
    }

    func testBesideOneOfTwoSolidsTurnsAboutItsNearestPoint() {
        let a = box(SIMD3(-60, -5, -5), SIMD3(-50, 5, 5))
        let b = box(SIMD3(50, -5, -5), SIMD3(60, 5, 5))
        let pivot = OrbitPivot.choose(touch: CGPoint(x: 65, y: -6), hit: nil,
                                      solids: [a, b], project: flat)
        XCTAssertEqual(pivot?.x, 60)
        XCTAssertEqual(pivot?.y, 5)
    }

    func testTheCentreOfMassWeighsByVolume() {
        let small = box(SIMD3(0, 0, 0), SIMD3(1, 1, 1))     // 1 mm³ at 0.5
        let big = box(SIMD3(9, 0, 0), SIMD3(11, 2, 2))      // 8 mm³ at 10
        let centre = OrbitPivot.centreOfMass([small, big])
        XCTAssertEqual(centre.x, (0.5 * 1 + 10 * 8) / 9, accuracy: 1e-5)
    }

    func testNoSolidsKeepsTheTarget() {
        XCTAssertNil(OrbitPivot.choose(touch: .zero, hit: nil, solids: [], project: flat))
    }

    func testASolidFromAMeshHasItsVolumeAndCentroid() throws {
        let mesh = EuclidBridge.renderMesh(
            from: Euclid.Mesh.cube(center: Vector(1, 2, 3), size: Vector(2, 2, 2)))
        var model = matrix_identity_float4x4
        model.columns.3 = SIMD4(10, 0, 0, 1)
        let solid = try XCTUnwrap(OrbitPivot.solid(mesh: mesh, model: model))
        XCTAssertEqual(solid.volume, 8, accuracy: 1e-4)
        XCTAssertEqual(solid.centroid.x, 11, accuracy: 1e-4)
        XCTAssertEqual(solid.centroid.y, 2, accuracy: 1e-4)
        XCTAssertEqual(solid.centroid.z, 3, accuracy: 1e-4)
    }
}

//
//  KernelBlendTests.swift
//  openshape3dTests
//
//  Phase E tranche 1 proof: the pure mesh-kernel edge blends (chamfer/fillet)
//  and the edge enumeration that feeds them. Everything here operates on plain
//  Euclid meshes + RenderMesh — no DocumentSession — per repo convention.
//
//  A unit cube (side 2, volume 8) has 12 right-angle convex edges of length 2.
//  Chamfering one edge by setback d removes a triangular prism of cross-section
//  ½·d² over the edge length → ½·d²·2 = d². Filleting keeps the quarter-round,
//  so it removes strictly LESS material than the equal-setback chamfer.
//

import XCTest
import simd
import Euclid
@testable import openshape3d

final class KernelBlendTests: XCTestCase {

    private func cube(side: Double) -> Euclid.Mesh {
        Euclid.Mesh.cube(center: Vector(0, 0, 0), size: Vector(side, side, side))
    }

    private func volume(_ mesh: Euclid.Mesh) -> Double {
        MeasureKit.bodyVolume(EuclidBridge.renderMesh(from: mesh), scale: 1)
    }

    private func d3(_ v: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3(Double(v.x), Double(v.y), Double(v.z))
    }

    // MARK: Edge enumeration

    func testCubeYields12ConvexEdges() {
        let render = EuclidBridge.renderMesh(from: cube(side: 2))
        let edges = EdgeTopology.selectableEdges(from: render)
        XCTAssertEqual(edges.count, 12, "a cube has 12 feature edges")
        XCTAssertTrue(edges.allSatisfy { $0.isConvex }, "every cube edge is convex")
        XCTAssertTrue(edges.allSatisfy { abs($0.length - 2) < 1e-3 }, "each edge is length 2")
    }

    // MARK: Chamfer

    func testChamferRemovesTriangularPrism() {
        let mesh = cube(side: 2)
        let render = EuclidBridge.renderMesh(from: mesh)
        let edge = EdgeTopology.selectableEdges(from: render).first { $0.isConvex }!

        let d = 0.4
        let out = KernelOps.chamferEdge(
            mesh: mesh, p0: d3(edge.start), p1: d3(edge.end),
            normalA: d3(edge.normalA), normalB: d3(edge.normalB), setback: d)

        // Removed ≈ ½·d²·edgeLen = ½·0.16·2 = 0.16.
        XCTAssertEqual(volume(out), 8 - d * d, accuracy: 5e-3,
                       "chamfer removes a d²·(edgeLen/2)·… triangular prism")
        XCTAssertFalse(out.polygons.isEmpty)
    }

    func testChamferDegenerateSetbackIsNoOp() {
        let mesh = cube(side: 2)
        let edge = EdgeTopology.selectableEdges(
            from: EuclidBridge.renderMesh(from: mesh)).first!
        let out = KernelOps.chamferEdge(
            mesh: mesh, p0: d3(edge.start), p1: d3(edge.end),
            normalA: d3(edge.normalA), normalB: d3(edge.normalB), setback: 0)
        XCTAssertEqual(volume(out), 8, accuracy: 1e-6, "zero setback leaves the body")
    }

    // MARK: Fillet

    func testFilletRemovesLessThanChamfer() {
        let mesh = cube(side: 2)
        let render = EuclidBridge.renderMesh(from: mesh)
        let edge = EdgeTopology.selectableEdges(from: render).first { $0.isConvex }!

        let r = 0.4
        let chamfered = KernelOps.chamferEdge(
            mesh: mesh, p0: d3(edge.start), p1: d3(edge.end),
            normalA: d3(edge.normalA), normalB: d3(edge.normalB), setback: r)
        let filleted = KernelOps.filletEdge(
            mesh: mesh, p0: d3(edge.start), p1: d3(edge.end),
            normalA: d3(edge.normalA), normalB: d3(edge.normalB), radius: r)

        let vChamfer = volume(chamfered)
        let vFillet = volume(filleted)
        XCTAssertFalse(filleted.polygons.isEmpty, "fillet produced geometry")
        XCTAssertLessThan(vFillet, 8, "fillet removes some material")
        XCTAssertGreaterThan(vFillet, vChamfer,
                             "a round keeps more material than the flat chamfer")
        // The rounded corner removes area = r²(1 − π/4) ≈ 0.2146·r² over the edge
        // length; loose bound guards against a wildly wrong tool.
        XCTAssertEqual(vFillet, 8 - r * r * (1 - .pi / 4) * 2, accuracy: 0.05)
    }

    // MARK: Non-right-angle edges

    /// A side face and a chamfer meet at 135°; filleting that crease must
    /// round only the crease. The tool used to cut back a full radius along
    /// each face — right only at 90° — so on the chamfer it gouged a
    /// concave cove into both faces and left slivers overlapping the round.
    private func chamferedCubeAnd135Edge(side: Double, setback: Double)
        -> (Euclid.Mesh, SelectableEdge)
    {
        let mesh = cube(side: side)
        let edge = EdgeTopology.selectableEdges(from: EuclidBridge.renderMesh(from: mesh))
            .first { $0.isConvex }!
        let chamfered = KernelOps.chamferEdge(
            mesh: mesh, p0: d3(edge.start), p1: d3(edge.end),
            normalA: d3(edge.normalA), normalB: d3(edge.normalB), setback: setback)
        let crease = EdgeTopology.selectableEdges(from: EuclidBridge.renderMesh(from: chamfered))
            .first { e in
                let c = simd_dot(e.normalA, e.normalB)
                return e.isConvex && abs(c - Float(0.5.squareRoot())) < 1e-3
                    && abs(e.length - Float(side)) < 1e-3
            }!
        return (chamfered, crease)
    }

    /// Area a round of radius r removes from a convex corner whose faces
    /// meet at 2h: r²·(cot h − (π/2 − h)).
    private func roundCornerArea(r: Double, interior: Double) -> Double {
        let h = interior / 2
        return r * r * (1 / tan(h) - (Double.pi / 2 - h))
    }

    func testFilletOnA135DegreeEdgeRemovesOnlyTheRound() {
        let side = 20.0, r = 4.0
        let (chamfered, crease) = chamferedCubeAnd135Edge(side: side, setback: 4)
        let out = KernelOps.filletEdge(
            mesh: chamfered, p0: d3(crease.start), p1: d3(crease.end),
            normalA: d3(crease.normalA), normalB: d3(crease.normalB), radius: r)
        XCTAssertFalse(out.polygons.isEmpty)
        let removed = volume(chamfered) - volume(out)
        let analytic = roundCornerArea(r: r, interior: 3 * .pi / 4) * side
        // ≈ 6.9 mm³. The old tool removed ≈ 60 (the full-radius parallelogram).
        XCTAssertEqual(removed, analytic, accuracy: analytic * 0.25,
                       "only the corner behind the round is removed")
    }

    func testSweptFilletOnA135DegreeChainRemovesOnlyTheRound() {
        // Split the crease into a two-segment chain so the swept tool builds it.
        let side = 20.0, r = 4.0
        let (chamfered, crease) = chamferedCubeAnd135Edge(side: side, setback: 4)
        let a = d3(crease.start), b = d3(crease.end), m = (a + b) / 2
        let nA = d3(crease.normalA), nB = d3(crease.normalB)
        let specs = [BlendEdgeSpec(p0: a, p1: m, normalA: nA, normalB: nB),
                     BlendEdgeSpec(p0: m, p1: b, normalA: nA, normalB: nB)]
        let out = KernelOps.blendEdges(mesh: chamfered, edges: specs, amount: r, isFillet: true)
        XCTAssertFalse(out.polygons.isEmpty)
        let removed = volume(chamfered) - volume(out)
        let analytic = roundCornerArea(r: r, interior: 3 * .pi / 4) * side
        XCTAssertEqual(removed, analytic, accuracy: analytic * 0.25)
    }

    /// Tapping a facet of that round on a mesh body reopens the fillet. The
    /// smooth region floods across the tangent seams into the flat faces, so
    /// the lookup has to fall back to the tapped facet strip.
    func testATappedFacetOfTheRoundFindsItsFillet() throws {
        let side = 20.0, r = 4.0
        let (chamfered, crease) = chamferedCubeAnd135Edge(side: side, setback: 4)
        let out = KernelOps.filletEdge(
            mesh: chamfered, p0: d3(crease.start), p1: d3(crease.end),
            normalA: d3(crease.normalA), normalB: d3(crease.normalB), radius: r)
        let render = EuclidBridge.renderMesh(from: out)
        XCTAssertNil(render.kernelEdgeSegments, "a mesh body: no kernel walls")

        func normal(_ t: Int) -> SIMD3<Float> {
            let p = (0..<3).map { render.positions[Int(render.indices[t * 3 + $0])] }
            return simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
        }
        // A facet of the round: tilted between the two faces it joins.
        let seed = try XCTUnwrap((0..<render.triangleCount).first { t in
            let n = normal(t)
            let a = simd_dot(n, crease.normalA), b = simd_dot(n, crease.normalB)
            return a > 0.75 && a < 0.995 && b > 0.75 && b < 0.995
        }, "the round has facets")
        let strip = try XCTUnwrap(FaceTopology.planarFace(in: render, seedTriangle: seed)).triangles
        let points = strip.flatMap { t in
            (0..<3).map { SIMD3<Double>(render.positions[Int(render.indices[t * 3 + $0])]) }
        }

        let bodyID = BodyID(), maker = FeatureID(), fillet = FeatureID()
        let ref = EdgeRef(body: BodyRef(producer: maker, bodyID: bodyID),
                          signature: EdgeTopology.signature(of: crease))
        let graph = FeatureGraph(nodes: [FeatureNode(
            id: fillet, name: "Fillet",
            kind: .fillet(body: BodyRef(producer: maker, bodyID: bodyID), edges: [ref],
                          radius: Expr(value: r)),
            outputBodyIDs: [bodyID])])
        XCTAssertEqual(graph.blendFeature(forBody: bodyID, facePoints: points), fillet)
    }

    func testFilletOn90DegreeEdgeIsUnchanged() {
        // Guard: the right-angle round still removes r²(1 − π/4) per length.
        XCTAssertEqual(roundCornerArea(r: 1, interior: .pi / 2), 1 - .pi / 4, accuracy: 1e-12)
    }

    // MARK: Smooth chains (curved rims)

    func testCubeEdgeChainStaysSingle() {
        let render = EuclidBridge.renderMesh(from: cube(side: 2))
        let edges = EdgeTopology.selectableEdges(from: render)
        let chain = EdgeTopology.smoothChain(containing: edges[0], in: edges)
        XCTAssertEqual(chain.count, 1, "90° corners never chain")
    }

    func testCylinderRimChainsIntoFullCircle() {
        let slices = 48
        let mesh = Euclid.Mesh.cylinder(radius: 1, height: 2, slices: slices)
        let render = EuclidBridge.renderMesh(from: mesh)
        let edges = EdgeTopology.selectableEdges(from: render).filter { $0.isConvex }
        XCTAssertEqual(edges.count, slices * 2,
                       "each rim tessellates into one segment per slice")

        let chain = EdgeTopology.smoothChain(containing: edges[0], in: edges)
        XCTAssertEqual(chain.count, slices,
                       "one tap expands to the segment's whole rim, not the other rim")
        // Every chained segment lies on ONE cap plane (all same y).
        let ys = Set(chain.map { Int(($0.midpoint.y * 1e4).rounded()) })
        XCTAssertEqual(ys.count, 1, "the chain stays on a single rim")
    }

    func testFilletWholeCylinderRimCutsEverySegment() {
        let slices = 16
        let mesh = Euclid.Mesh.cylinder(radius: 1, height: 2, slices: slices)
        let render = EuclidBridge.renderMesh(from: mesh)
        let edges = EdgeTopology.selectableEdges(from: render).filter { $0.isConvex }
        // At 16 slices the wall facets themselves pass the crease threshold, so
        // the VERTICAL seams are selectable too — seed from a top-rim segment
        // (borders the +y cap) like a user tapping the rim.
        let seed = edges.first {
            max($0.normalA.y, $0.normalB.y) > 0.9
        }!
        let rim = EdgeTopology.smoothChain(containing: seed, in: edges)
        XCTAssertEqual(rim.count, slices,
                       "the chain covers the rim and never leaks down a seam")

        let r = 0.3
        let specs = rim.map {
            BlendEdgeSpec(p0: d3($0.start), p1: d3($0.end),
                          normalA: d3($0.normalA), normalB: d3($0.normalB))
        }
        let out = KernelOps.blendEdges(mesh: mesh, edges: specs, amount: r, isFillet: true)
        XCTAssertFalse(out.polygons.isEmpty, "rim fillet produced geometry")

        // Removed ≈ circumference · r²(1 − π/4) ≈ 2π·0.09·0.2146 ≈ 0.12; the
        // faceted approximation is loose, but a one-segment cut (the bug this
        // guards against) removes only 1/16 of that.
        let removed = volume(mesh) - volume(out)
        let analytic = 2 * Double.pi * r * r * (1 - .pi / 4)
        XCTAssertGreaterThan(removed, analytic * 0.5,
                             "the whole rim is rounded, not one segment")
        XCTAssertLessThan(removed, analytic * 3, "the cut stays a rim-sized ring")
    }
}

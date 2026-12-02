//
//  OrbitPivot.swift
//  openshape3d
//
//  Where a one-finger (or mouse) orbit turns the view about, chosen once when
//  the drag starts. The camera used to turn about its target — the middle of
//  the screen — whatever the finger was on, so a part off to one side swung
//  out of view. Now:
//
//  - a drag that starts on a solid turns about the surface point under the
//    finger;
//  - a drag that starts on empty space with one solid in view turns about
//    that solid's point nearest the finger on screen;
//  - with several solids, about whichever is nearer the finger on screen:
//    their combined centre of mass, or the nearest point of any of them.
//
//  Nil (no solids) keeps turning about the camera target. Pure values, so it
//  is unit-tested without a viewport.
//

import CoreGraphics
import simd

nonisolated enum OrbitPivot {

    /// One solid as the pivot rule sees it, in world space.
    struct Solid {
        /// Surface sample points (the mesh's vertices, thinned on a big mesh).
        var points: [SIMD3<Float>]
        var centroid: SIMD3<Float>
        /// Enclosed volume (its magnitude): the weight in the centre of mass.
        var volume: Float
    }

    /// The pivot for a drag starting at `touch` (screen points). `hit` is the
    /// surface point under the finger, if the touch is on a solid.
    /// `project` maps a world point to the screen, nil when it is behind the
    /// camera.
    static func choose(touch: CGPoint, hit: SIMD3<Float>?, solids: [Solid],
                       project: (SIMD3<Float>) -> CGPoint?) -> SIMD3<Float>? {
        if let hit { return hit }
        guard !solids.isEmpty else { return nil }

        func screenDistance(_ p: SIMD3<Float>) -> CGFloat? {
            guard let s = project(p) else { return nil }
            return hypot(s.x - touch.x, s.y - touch.y)
        }

        var nearest: (point: SIMD3<Float>, distance: CGFloat)?
        for solid in solids {
            for p in solid.points {
                guard let d = screenDistance(p) else { continue }
                if d < nearest?.distance ?? .infinity { nearest = (p, d) }
            }
        }
        if solids.count == 1 { return nearest?.point ?? solids[0].centroid }

        let centre = centreOfMass(solids)
        guard let near = nearest else { return centre }
        guard let centreDistance = screenDistance(centre) else { return near.point }
        return centreDistance <= near.distance ? centre : near.point
    }

    /// Volume-weighted centroid of `solids`; the plain average when they
    /// enclose no volume (open meshes).
    static func centreOfMass(_ solids: [Solid]) -> SIMD3<Float> {
        let total = solids.reduce(Float(0)) { $0 + $1.volume }
        if total > 1e-9 {
            return solids.reduce(SIMD3<Float>.zero) { $0 + $1.centroid * ($1.volume / total) }
        }
        return solids.reduce(SIMD3<Float>.zero) { $0 + $1.centroid } / Float(solids.count)
    }

    /// `mesh` placed by `model` as a `Solid`: its vertices (every
    /// `stride`-th past `maxPoints`, so a scan stays cheap) and its
    /// volume-weighted centroid from signed tetrahedra.
    static func solid(mesh: RenderMesh, model: simd_float4x4, maxPoints: Int = 20_000) -> Solid? {
        guard !mesh.positions.isEmpty else { return nil }
        func world(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let w = model * SIMD4(p, 1)
            return SIMD3(w.x, w.y, w.z)
        }
        let stride = max(1, mesh.positions.count / maxPoints)
        var points: [SIMD3<Float>] = []
        points.reserveCapacity(mesh.positions.count / stride + 1)
        var i = 0
        while i < mesh.positions.count { points.append(world(mesh.positions[i])); i += stride }

        var volume: Double = 0
        var moment = SIMD3<Double>.zero
        for t in 0..<mesh.triangleCount {
            let a = SIMD3<Double>(world(mesh.positions[Int(mesh.indices[t * 3])]))
            let b = SIMD3<Double>(world(mesh.positions[Int(mesh.indices[t * 3 + 1])]))
            let c = SIMD3<Double>(world(mesh.positions[Int(mesh.indices[t * 3 + 2])]))
            let v = simd_dot(a, simd_cross(b, c)) / 6
            volume += v
            moment += v * (a + b + c) / 4
        }
        let centroid: SIMD3<Float>
        if abs(volume) > 1e-12 {
            centroid = SIMD3<Float>(moment / volume)
        } else {
            centroid = points.reduce(.zero, +) / Float(points.count)
        }
        return Solid(points: points, centroid: centroid, volume: Float(abs(volume)))
    }
}

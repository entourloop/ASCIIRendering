
//
//  ASCIIRenderer.swift
//  ASCIIRendering
//

import Foundation
import simd

// MARK: - Base class

/// Fills a grid of brightness values (0 = dark, 1 = lit) that the Metal
/// view uses to decide how opaque each "O" glyph is.
class ASCIIRenderer {
    // Cells across / down (kept small so glyphs are legible)
    private(set) var columns: Int = 80
    private(set) var rows: Int = 45

    /// Flat row-major brightness buffer, length = columns * rows.
    private(set) var brightness: [Float] = []

    init() {
        brightness = [Float](repeating: 0, count: columns * rows)
    }

    func resize(columns: Int, rows: Int) {
        self.columns = columns
        self.rows    = rows
        brightness   = [Float](repeating: 0, count: columns * rows)
    }

    /// Override in subclasses.  `time` is seconds since start.
    func update(time: Float) {
        // base: all dark
        for i in brightness.indices { brightness[i] = 0 }
    }

    // Helpers for subclasses
    func set(col: Int, row: Int, value: Float) {
        guard col >= 0, col < columns, row >= 0, row < rows else { return }
        brightness[row * columns + col] = max(0, min(1, value))
    }
}

// MARK: - Torus

class TorusRenderer: ASCIIRenderer {

    // Torus parameters (in normalised scene units)
    private let R: Float = 2.0   // distance from tube centre to torus centre
    private let r: Float = 0.8   // tube radius

    override func update(time: Float) {
        let A = time * 0.9          // rotation around x
        let B = time * 1.1          // rotation around z

        let cosA = cos(A), sinA = sin(A)
        let cosB = cos(B), sinB = sin(B)

        for i in brightness.indices { brightness[i] = 0 }

        // For each pixel column/row cast a ray and test the torus
        for row in 0 ..< rows {
            for col in 0 ..< columns {
                // Map to [-1,1] with a slight squash for aspect ratio
                let u = (Float(col) / Float(columns - 1)) * 2 - 1
                let v = ((Float(row) / Float(rows - 1)) * 2 - 1) * -1

                // Ray origin + direction (simple orthographic projection)
                let rayDir = SIMD3<Float>(u * 1.6, v, -1).normalized

                // Analytically solve torus intersection (quartic, simplified)
                // We use the standard torus equation around the Y axis:
                //   (sqrt(x^2+z^2) - R)^2 + y^2 = r^2
                // but rotated by A around x and B around z.

                // Rotate the ray direction into torus local space
                let d = rotate(rayDir, cosA: cosA, sinA: sinA, cosB: cosB, sinB: sinB)
                let o = SIMD3<Float>(0, 0, 5)       // eye is at z=5
                let oo = rotate(o, cosA: cosA, sinA: sinA, cosB: cosB, sinB: sinB)

                if let (t, normal) = intersectTorus(origin: oo, dir: d, R: R, r: r) {
                    // Simple diffuse shading
                    let light = SIMD3<Float>(0.6, 0.6, -1).normalized
                    let diff  = max(0, dot(normal, -light))
                    let bright = 0.1 + 0.9 * diff
                    _ = t
                    set(col: col, row: row, value: bright)
                }
            }
        }
    }

    // Rotate a vector by Euler angles A (x) and B (z) — inverse of rendering transform
    private func rotate(_ v: SIMD3<Float>, cosA: Float, sinA: Float, cosB: Float, sinB: Float) -> SIMD3<Float> {
        // Rotate around x axis by A
        let rx = SIMD3<Float>(v.x,
                              v.y * cosA - v.z * sinA,
                              v.y * sinA + v.z * cosA)
        // Rotate around z axis by B
        return SIMD3<Float>(rx.x * cosB - rx.y * sinB,
                            rx.x * sinB + rx.y * cosB,
                            rx.z)
    }

    private func intersectTorus(origin: SIMD3<Float>, dir: SIMD3<Float>,
                                 R: Float, r: Float) -> (Float, SIMD3<Float>)? {
        // Analytic torus intersection (torus axis = Y)
        let ox = origin.x, oy = origin.y, oz = origin.z
        let dx = dir.x,    dy = dir.y,    dz = dir.z

        let oo = ox*ox + oy*oy + oz*oz
        let dd = dx*dx + dy*dy + dz*dz
        let od = ox*dx + oy*dy + oz*dz

        let R2 = R*R, r2 = r*r

        // Coefficients of the quartic  t^4 + c3*t^3 + c2*t^2 + c1*t + c0 = 0
        let c4: Float = dd * dd
        let c3: Float = 4 * dd * od
        let c2: Float = 2 * dd * (oo - r2 - R2) + 4 * od * od + 4 * R2 * dy * dy
        let c1: Float = 4 * (oo - r2 - R2) * od + 8 * R2 * oy * dy
        let c0: Float = (oo - r2 - R2) * (oo - r2 - R2) - 4 * R2 * (r2 - oy*oy)

        // Solve numerically with Newton iterations for smallest positive root
        guard let t = solveQuartic(c4: c4, c3: c3, c2: c2, c1: c1, c0: c0) else { return nil }

        let hit = origin + dir * t
        // Normal: gradient of the torus implicit
        let q = SIMD3<Float>(hit.x, 0, hit.z)
        let n = (hit - q.normalized * R).normalized
        return (t, n)
    }

    private func solveQuartic(c4: Float, c3: Float, c2: Float, c1: Float, c0: Float) -> Float? {
        // Evaluate quartic polynomial
        func f(_ t: Float) -> Float {
            return ((((c4*t + c3)*t + c2)*t + c1)*t + c0)
        }
        func df(_ t: Float) -> Float {
            return (((4*c4*t + 3*c3)*t + 2*c2)*t + c1)
        }

        var best: Float? = nil
        // Scan from t=0.1 to t=20 looking for sign changes
        var tPrev = Float(0.1)
        var fPrev = f(tPrev)
        let steps = 200
        for i in 1...steps {
            let tCur = Float(i) * 20.0 / Float(steps)
            let fCur = f(tCur)
            if fPrev * fCur < 0 {
                // Bisect
                var lo = tPrev, hi = tCur
                for _ in 0..<30 {
                    let mid = (lo + hi) * 0.5
                    if f(lo) * f(mid) < 0 { hi = mid } else { lo = mid }
                }
                let root = (lo + hi) * 0.5
                if root > 0.01 {
                    if best == nil || root < best! { best = root }
                }
            }
            tPrev = tCur; fPrev = fCur
        }
        return best
    }
}

// MARK: - Cube

class CubeRenderer: ASCIIRenderer {

    override func update(time: Float) {
        let A = time * 0.7
        let B = time * 0.5
        let C = time * 0.3

        for i in brightness.indices { brightness[i] = 0 }

        // Build rotation matrix
        let rot = makeRotation(A: A, B: B, C: C)

        for row in 0 ..< rows {
            for col in 0 ..< columns {
                let u = (Float(col) / Float(columns - 1)) * 2 - 1
                let v = ((Float(row) / Float(rows - 1)) * 2 - 1) * -1

                let rayOrigin = SIMD3<Float>(u * 1.6, v, 5)
                let rayDir    = SIMD3<Float>(0, 0, -1)

                if let (_, normal) = intersectCube(origin: rayOrigin, dir: rayDir, rot: rot, halfSize: 1.2) {
                    let light = SIMD3<Float>(0.577, 0.577, -0.577)
                    let diff  = max(0, dot(normal, -light))
                    set(col: col, row: row, value: 0.15 + 0.85 * diff)
                }
            }
        }
    }

    private func makeRotation(A: Float, B: Float, C: Float) -> simd_float3x3 {
        let ca = cos(A), sa = sin(A)
        let cb = cos(B), sb = sin(B)
        let cc = cos(C), sc = sin(C)

        // Rx * Ry * Rz
        let rx = simd_float3x3(rows: [
            SIMD3(1,  0,   0),
            SIMD3(0,  ca, -sa),
            SIMD3(0,  sa,  ca)
        ])
        let ry = simd_float3x3(rows: [
            SIMD3( cb, 0, sb),
            SIMD3(  0, 1,  0),
            SIMD3(-sb, 0, cb)
        ])
        let rz = simd_float3x3(rows: [
            SIMD3(cc, -sc, 0),
            SIMD3(sc,  cc, 0),
            SIMD3( 0,   0, 1)
        ])
        return rx * ry * rz
    }

    private func intersectCube(origin: SIMD3<Float>, dir: SIMD3<Float>,
                                rot: simd_float3x3, halfSize s: Float) -> (Float, SIMD3<Float>)? {
        // Transform ray into cube local space (rot^T = rot^-1 for orthogonal matrix)
        let invRot = rot.transpose
        let lo = invRot * origin
        let ld = invRot * dir

        var tMin = Float(-1e9), tMax = Float(1e9)
        var normalMin = SIMD3<Float>(1, 0, 0)

        for axis in 0..<3 {
            let o = lo[axis], d = ld[axis]
            guard abs(d) > 1e-6 else {
                if abs(o) > s { return nil }
                continue
            }
            let t1 = (-s - o) / d
            let t2 = ( s - o) / d
            let tNear = min(t1, t2)
            let tFar  = max(t1, t2)
            if tNear > tMin {
                tMin = tNear
                var n = SIMD3<Float>(0, 0, 0)
                n[axis] = d < 0 ? 1 : -1
                normalMin = n
            }
            tMax = min(tMax, tFar)
            if tMin > tMax { return nil }
        }
        if tMin < 0.01 { return nil }
        // Transform normal back to world space
        let worldNormal = (rot * normalMin).normalized
        return (tMin, worldNormal)
    }
}

// MARK: - SIMD helpers

private extension SIMD3 where Scalar == Float {
    var normalized: SIMD3<Float> {
        let len = sqrt(x*x + y*y + z*z)
        guard len > 1e-8 else { return self }
        return self / len
    }
}

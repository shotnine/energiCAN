import simd
import SwiftUI

/// A generic low-poly motorcycle built from simple shapes, drawn with flat shading and
/// painter's ordering. Coordinates: x forward, y left, z up, metres; the ground is z = 0.
/// The same shapes and numbers are in the Android app (ui/Bike3D.kt).
struct BikeMesh {
    typealias V = SIMD3<Double>
    struct Face { var pts: [V]; var color: V }
    private(set) var faces: [Face] = []

    static let shared = BikeMesh.build()

    private static let tire = V(0.08, 0.08, 0.09), rim = V(0.50, 0.52, 0.55), frame = V(0.24, 0.25, 0.27)
    private static let accent = V(0.20, 0.78, 0.35), seat = V(0.10, 0.10, 0.11), lens = V(0.95, 0.95, 0.85)
    private static let motor = V(0.38, 0.39, 0.41)

    private static func build() -> BikeMesh {
        var m = BikeMesh()
        // Wheels: tyre, with a lighter hub showing on each side.
        for (x, w) in [(0.72, 0.12), (-0.72, 0.18)] {
            m.cylinder(V(x, w / 2, 0.31), V(x, -w / 2, 0.31), r: 0.31, n: 20, color: tire)
            for side in [1.0, -1.0] {
                m.cylinder(V(x, side * (w / 2 + 0.012), 0.31), V(x, side * (w / 2 + 0.004), 0.31), r: 0.17, n: 14, color: rim)
            }
        }
        m.cylinder(V(-0.08, 0.14, 0.40), V(-0.08, -0.14, 0.40), r: 0.16, n: 14, color: motor)
        for y in [0.10, -0.10] {
            m.cylinder(V(-0.72, y, 0.31), V(-0.16, y * 0.8, 0.44), r: 0.035, n: 6, color: frame)    // swingarm
            m.cylinder(V(0.72, y * 0.9, 0.31), V(0.50, y * 0.9, 0.98), r: 0.028, n: 8, color: rim)  // fork
            m.cylinder(V(-0.25, y * 2.2, 0.42), V(-0.25, y * 1.5, 0.42), r: 0.015, n: 6, color: rim) // pegs
            m.cylinder(V(0.43, y * 3.4, 1.06), V(0.43, y * 2.4, 1.06), r: 0.022, n: 8, color: seat)  // grips
        }
        m.cylinder(V(0.43, 0.24, 1.06), V(0.43, -0.24, 1.06), r: 0.016, n: 8, color: frame)            // bar
        m.extrude([(0.46, 0.72), (0.36, 0.40), (-0.18, 0.38), (-0.26, 0.62), (-0.20, 0.82), (0.05, 0.80)], width: 0.34, color: frame)
        m.extrude([(0.56, 0.78), (0.50, 1.00), (0.30, 1.06), (0.05, 1.02), (-0.14, 0.93), (-0.06, 0.76), (0.30, 0.70)], width: 0.36, color: accent)
        m.extrude([(0.50, 1.00), (0.64, 0.96), (0.70, 0.86), (0.60, 0.78), (0.52, 0.80)], width: 0.24, color: accent)
        m.extrude([(0.66, 0.92), (0.705, 0.87), (0.69, 0.83), (0.64, 0.86)], width: 0.16, color: lens)
        m.extrude([(-0.12, 0.94), (-0.56, 0.91), (-0.62, 0.87), (-0.56, 0.85), (-0.10, 0.86)], width: 0.27, color: seat)
        m.extrude([(-0.50, 0.86), (-0.62, 0.92), (-0.88, 1.00), (-0.90, 0.95), (-0.55, 0.78), (-0.25, 0.76)], width: 0.20, color: accent)
        m.extrude([(0.52, 0.70), (0.72, 0.69), (0.92, 0.60), (0.90, 0.57), (0.72, 0.65), (0.54, 0.66)], width: 0.14, color: frame)
        return m
    }

    /// A closed cylinder from a to b.
    private mutating func cylinder(_ a: V, _ b: V, r: Double, n: Int, color: V) {
        let d = simd_normalize(b - a)
        let helper = abs(d.z) < 0.9 ? V(0, 0, 1) : V(1, 0, 0)
        let u = simd_normalize(simd_cross(d, helper)), w = simd_cross(d, u)
        let ring = (0..<n).map { i -> V in
            let t = Double(i) / Double(n) * 2 * .pi
            return r * (cos(t) * u + sin(t) * w)
        }
        for i in 0..<n {
            let j = (i + 1) % n
            faces.append(Face(pts: [a + ring[i], a + ring[j], b + ring[j], b + ring[i]], color: color))
        }
        faces.append(Face(pts: ring.map { a + $0 }, color: color))
        faces.append(Face(pts: ring.reversed().map { b + $0 }, color: color))
    }

    /// A side profile (x, z) pushed out to the given width, centred on y = 0.
    private mutating func extrude(_ profile: [(Double, Double)], width: Double, color: V) {
        let l = profile.map { V($0.0, width / 2, $0.1) }, r = profile.map { V($0.0, -width / 2, $0.1) }
        faces.append(Face(pts: l, color: color))
        faces.append(Face(pts: r.reversed(), color: color))
        for i in profile.indices {
            let j = (i + 1) % profile.count
            faces.append(Face(pts: [l[i], l[j], r[j], r[i]], color: color))
        }
    }
}

/// Draws the bike leaned (degrees, + right) and pitched (degrees, + nose down), seen from
/// `yaw` degrees round from straight ahead.
struct Bike3DView: View {
    var roll: Double
    var pitch: Double
    var yaw: Double

    var body: some View {
        Canvas { ctx, size in
            Bike3DRenderer(roll: roll, pitch: pitch, yaw: yaw, size: size).draw(in: &ctx)
        }
        .accessibilityElement()
        .accessibilityLabel(String(format: "Bike leaning %.0f degrees %@, pitched %.0f degrees",
                                   abs(roll), roll < 0 ? "left" : "right", abs(pitch)))
    }
}

private struct Bike3DRenderer {
    typealias V = SIMD3<Double>
    let cr: Double, sr: Double, cp: Double, sp: Double
    let camR: V, camU: V, camC: V
    let size: CGSize, scale: Double
    private let target = V(0, 0, 0.55)
    private let light = simd_normalize(V(0.3, 0.5, 0.8))

    init(roll: Double, pitch: Double, yaw: Double, size: CGSize) {
        let r = roll * .pi / 180, p = pitch * .pi / 180, y = yaw * .pi / 180, e = 14 * Double.pi / 180
        cr = cos(r); sr = sin(r); cp = cos(p); sp = sin(p)
        camC = V(cos(e) * cos(y), cos(e) * sin(y), sin(e))
        camR = simd_normalize(V(-camC.y, camC.x, 0))
        camU = simd_cross(camC, camR)
        self.size = size
        scale = min(Double(size.width), Double(size.height) * 1.6) / 2.8
    }

    /// Pitch about the chassis centre, then roll about the tyres' contact line.
    func pose(_ p: V) -> V {
        let z = p.z - 0.4
        let x1 = p.x * cp + z * sp, z1 = -p.x * sp + z * cp + 0.4
        return V(x1, p.y * cr - z1 * sr, p.y * sr + z1 * cr)
    }

    /// Screen point and depth (bigger is nearer the camera).
    func project(_ p: V) -> (CGPoint, Double) {
        let q = p - target
        let depth = simd_dot(q, camC)
        let k = 7 / (7 - depth) * scale
        return (CGPoint(x: Double(size.width) / 2 + simd_dot(q, camR) * k,
                        y: Double(size.height) * 0.58 - simd_dot(q, camU) * k), depth)
    }

    func draw(in ctx: inout GraphicsContext) {
        // Ground grid and shadow, which don't lean.
        var grid = Path()
        for x in stride(from: -1.5, through: 1.5, by: 0.5) {
            grid.move(to: project(V(x, -1, 0)).0); grid.addLine(to: project(V(x, 1, 0)).0)
        }
        for y in stride(from: -1.0, through: 1.0, by: 0.5) {
            grid.move(to: project(V(-1.5, y, 0)).0); grid.addLine(to: project(V(1.5, y, 0)).0)
        }
        ctx.stroke(grid, with: .color(.white.opacity(0.07)), lineWidth: 1)
        let shift = -0.55 * sr / max(cr, 0.3)
        var shadow = Path()
        for i in 0..<24 {
            let t = Double(i) / 24 * 2 * .pi
            let pt = project(V(0.95 * cos(t), shift + 0.2 * sin(t), 0)).0
            if i == 0 { shadow.move(to: pt) } else { shadow.addLine(to: pt) }
        }
        shadow.closeSubpath()
        ctx.fill(shadow, with: .color(.black.opacity(0.45)))

        // Upright reference, so the lean reads at a glance.
        var upright = Path()
        upright.move(to: project(V(0, 0, 0)).0)
        upright.addLine(to: project(V(0, 0, 1.3)).0)
        ctx.stroke(upright, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        let faces = BikeMesh.shared.faces.map { f -> (Path, Double, Color) in
            let world = f.pts.map(pose)
            var path = Path()
            var depth = 0.0
            for (i, w) in world.enumerated() {
                let (pt, d) = project(w)
                depth += d
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            var n = simd_cross(world[1] - world[0], world[2] - world[0])
            let len = simd_length(n)
            n = len > 1e-9 ? n / len : V(0, 0, 1)
            let shade = 0.35 + 0.65 * abs(simd_dot(n, light))
            let c = f.color * shade
            return (path, depth / Double(world.count), Color(red: c.x, green: c.y, blue: c.z))
        }
        for (path, _, color) in faces.sorted(by: { $0.1 < $1.1 }) {
            ctx.fill(path, with: .color(color))
            ctx.stroke(path, with: .color(color), lineWidth: 0.5)   // hides hairline seams
        }
    }
}

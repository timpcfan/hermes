import CoreGraphics
import Foundation

/// Optional visual decorations added by a `FaceStyle` on top of the transformed contour.
public struct FaceStyleDecorations: Sendable, Equatable {
    /// A stroke drawn clipped inside the body outline, shifted in HSL lightness from the body colour.
    public struct InnerStroke: Sendable, Equatable {
        /// Visible width inside the body edge, in 40 × 40 face units.
        public let lineWidth: Double
        /// HSL lightness offset (e.g. `+0.18` for `soft`, `-0.12` for `technical`).
        public let lightnessDelta: Double

        public init(lineWidth: Double, lightnessDelta: Double) {
            self.lineWidth = lineWidth
            self.lightnessDelta = lightnessDelta
        }
    }

    /// A soft outer halo drawn behind the body outline in the body colour.
    public struct OuterHalo: Sendable, Equatable {
        /// Outward extension beyond the body outline, in 40 × 40 face units.
        public let radiusOffset: Double
        /// Halo opacity (0…1).
        public let opacity: Double

        public init(radiusOffset: Double, opacity: Double) {
            self.radiusOffset = radiusOffset
            self.opacity = opacity
        }
    }

    /// A circular decorative dot (celestial star or technical rivet), in 40 × 40 face units.
    public struct Dot: Sendable, Equatable {
        public let center: CGPoint
        public let radius: Double

        public init(center: CGPoint, radius: Double) {
            self.center = center
            self.radius = radius
        }
    }

    public let innerStroke: InnerStroke?
    public let outerHalo: OuterHalo?
    /// Eight deterministic star dots for `celestial` (radius 0.35).
    public let stars: [Dot]
    /// Four diagonal rivet dots for `technical` at 45°/135°/225°/315° (radius 0.7).
    public let rivets: [Dot]
    /// HSL lightness offset for `rivets` (`-0.20` for `technical`).
    public let rivetLightnessDelta: Double

    public static let none = FaceStyleDecorations(innerStroke: nil, outerHalo: nil, stars: [], rivets: [], rivetLightnessDelta: 0)

    public init(
        innerStroke: InnerStroke? = nil,
        outerHalo: OuterHalo? = nil,
        stars: [Dot] = [],
        rivets: [Dot] = [],
        rivetLightnessDelta: Double = 0
    ) {
        self.innerStroke = innerStroke
        self.outerHalo = outerHalo
        self.stars = stars
        self.rivets = rivets
        self.rivetLightnessDelta = rivetLightnessDelta
    }

    public var isEmpty: Bool {
        innerStroke == nil && outerHalo == nil && stars.isEmpty && rivets.isEmpty
    }
}

/// The output of transforming a 52-point base ring with a `FaceStyle`.
public struct FaceStyleResult: Sendable, Equatable {
    /// Always 52 points (`FaceGeometry.hermesSteps`), clockwise from top, within the 40 × 40 box.
    public let ring: [CGPoint]
    /// For `sharp`, the 16 angularly-sampled polygon vertices connected by straight edges.
    public let polygonVertices: [CGPoint]?
    public let decorations: FaceStyleDecorations

    public init(ring: [CGPoint], polygonVertices: [CGPoint]? = nil, decorations: FaceStyleDecorations = .none) {
        self.ring = ring
        self.polygonVertices = polygonVertices
        self.decorations = decorations
    }
}

/// Applies one of the six `FaceStyle` transformations to a 52-point base face ring.
public enum FaceStyleTransform {
    /// Default number of angularly-sampled polygon vertices for `sharp`.
    public static let sharpVertexCount = 16

    /// Equal-angle sampling beats against a shape's rotational symmetry: 16 points across six gear
    /// teeth land at different phases and turn the outline into noise. Sample a multiple of the
    /// symmetry instead, so every tooth (or petal, or point) is cut the same way.
    public static func sharpVertexCount(for shape: FaceShape) -> Int {
        switch shape {
        case .gear, .flower, .hexagon: return 24   // 6-fold
        case .star: return 20                      // 5-fold
        case .triangle: return 18                  // 3-fold
        default: return sharpVertexCount
        }
    }
    /// Number of deterministic star dots for `celestial`.
    public static let celestialStarCount = 8

    private static let boxCenter = CGPoint(x: 20, y: 20)

    /// Transforms `ring` (52 points in the 40 × 40 box) with `style`.
    public static func apply(
        _ style: FaceStyle,
        to ring: [CGPoint],
        bounds: CGRect,
        shape: FaceShape
    ) -> FaceStyleResult {
        let base = ring.count == FaceGeometry.hermesSteps
            ? ring
            : FaceGeometry.resample(ring, count: FaceGeometry.hermesSteps)

        switch style {
        case .classic:
            return FaceStyleResult(ring: base, polygonVertices: nil, decorations: .none)

        case .soft:
            // Teeth, petals and points are high-frequency detail: a full 7% swell plus two smoothing
            // passes erases them (a gear becomes a scalloped disc). Ease off for those shapes.
            let detailed: Set<FaceShape> = [.gear, .flower, .star, .cloud, .chip]
            let swell = detailed.contains(shape) ? 1.035 : 1.07
            let passes = detailed.contains(shape) ? 1 : 2
            var expanded = base.map { pt in
                CGPoint(x: boxCenter.x + (pt.x - boxCenter.x) * swell, y: boxCenter.y + (pt.y - boxCenter.y) * swell)
            }
            for _ in 0..<passes { expanded = smooth3(expanded) }
            let smoothed = fitInsideBox(expanded, margin: 0.5)
            return FaceStyleResult(
                ring: smoothed,
                polygonVertices: nil,
                decorations: FaceStyleDecorations(innerStroke: .init(lineWidth: 0.8, lightnessDelta: 0.18))
            )

        case .sharp:
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let vertices = samplePolygonVertices(from: base, center: center, count: sharpVertexCount(for: shape))
            let fittedVertices = fitInsideBox(vertices, margin: 0.5)
            let ring52 = subdividePolygon(fittedVertices, totalPoints: FaceGeometry.hermesSteps)
            return FaceStyleResult(ring: ring52, polygonVertices: fittedVertices, decorations: .none)

        case .organic:
            let perturbed = base.map { pt -> CGPoint in
                let dx = pt.x - boxCenter.x
                let dy = pt.y - boxCenter.y
                let theta = atan2(dy, dx)
                let factor = 1.0 + 0.035 * sin(3.0 * theta + 0.7) + 0.02 * cos(5.0 * theta + 1.9)
                return CGPoint(x: boxCenter.x + dx * factor, y: boxCenter.y + dy * factor)
            }
            var smoothed = smooth3(perturbed)
            // Guarantee a simple non-self-intersecting contour.
            var passes = 0
            while hasSelfIntersection(smoothed) && passes < 4 {
                smoothed = smooth3(smoothed)
                passes += 1
            }
            return FaceStyleResult(ring: fitInsideBox(smoothed, margin: 0.5), polygonVertices: nil, decorations: .none)

        case .celestial:
            let stars = makeCelestialStars(ring: base, shape: shape)
            return FaceStyleResult(
                ring: base,
                polygonVertices: nil,
                decorations: FaceStyleDecorations(
                    outerHalo: .init(radiusOffset: 1.4, opacity: 0.12),
                    stars: stars
                )
            )

        case .technical:
            let rivets = makeTechnicalRivets(ring: base)
            return FaceStyleResult(
                ring: base,
                polygonVertices: nil,
                decorations: FaceStyleDecorations(
                    innerStroke: .init(lineWidth: 0.6, lightnessDelta: -0.12),
                    rivets: rivets,
                    rivetLightnessDelta: -0.20
                )
            )
        }
    }

    // MARK: - Geometry helpers

    /// One pass of 3-point cyclic averaging around a closed ring.
    static func smooth3(_ ring: [CGPoint]) -> [CGPoint] {
        let n = ring.count
        guard n >= 3 else { return ring }
        return (0..<n).map { i in
            let prev = ring[(i - 1 + n) % n]
            let curr = ring[i]
            let next = ring[(i + 1) % n]
            return CGPoint(x: (prev.x + curr.x + next.x) / 3.0, y: (prev.y + curr.y + next.y) / 3.0)
        }
    }

    /// Samples `count` vertices at equal angles from `-π/2` around `center` by intersecting rays
    /// with the closed `ring`.
    static func samplePolygonVertices(from ring: [CGPoint], center: CGPoint, count: Int) -> [CGPoint] {
        (0..<count).map { k in
            let angle = -Double.pi / 2 + 2.0 * Double.pi * Double(k) / Double(count)
            let radius = rayDistance(from: center, angle: angle, to: ring)
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }

    /// Nearest positive intersection distance from `origin` along `angle` to any segment of closed `ring`.
    static func rayDistance(from origin: CGPoint, angle: Double, to ring: [CGPoint]) -> Double {
        let dx = cos(angle), dy = sin(angle)
        let n = ring.count
        var best = Double.infinity
        for i in 0..<n {
            let a = ring[i]
            let b = ring[(i + 1) % n]
            let sx = b.x - a.x, sy = b.y - a.y
            let det = dx * sy - dy * sx
            guard abs(det) > 1e-12 else { continue }
            let ax = a.x - origin.x, ay = a.y - origin.y
            let t = (ax * sy - ay * sx) / det
            let u = (ax * dy - ay * dx) / det
            if t > 1e-9 && u >= -1e-7 && u <= 1.0 + 1e-7 {
                if t < best { best = t }
            }
        }
        if best.isFinite { return best }
        // Fallback: closest ring point by angle.
        var fallback = 14.0
        var bestAngleDiff = Double.infinity
        for pt in ring {
            let px = pt.x - origin.x, py = pt.y - origin.y
            var diff = atan2(py, px) - angle
            while diff > .pi { diff -= 2 * .pi }
            while diff < -.pi { diff += 2 * .pi }
            if abs(diff) < bestAngleDiff {
                bestAngleDiff = abs(diff)
                fallback = hypot(px, py)
            }
        }
        return fallback
    }

    /// Subdivides a closed polygon into `totalPoints` points while preserving every corner vertex
    /// verbatim and placing all intermediate points strictly collinearly on the polygon edges.
    public static func subdividePolygon(_ vertices: [CGPoint], totalPoints: Int) -> [CGPoint] {
        let m = vertices.count
        guard m > 0, totalPoints >= m else { return vertices }
        let baseSegs = totalPoints / m
        let extra = totalPoints % m
        var out: [CGPoint] = []
        out.reserveCapacity(totalPoints)
        for k in 0..<m {
            let a = vertices[k]
            let b = vertices[(k + 1) % m]
            let segs = baseSegs + (extra > 0 && (k * extra) / m < ((k + 1) * extra) / m ? 1 : 0)
            for j in 0..<segs {
                let t = Double(j) / Double(segs)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return out
    }

    /// Counts non-collinear corner vertices in a closed ring (for verifying polygonisation).
    public static func cornerCount(of ring: [CGPoint], tolerance: Double = 1e-4) -> Int {
        let n = ring.count
        guard n >= 3 else { return n }
        var corners = 0
        for i in 0..<n {
            let prev = ring[(i - 1 + n) % n]
            let curr = ring[i]
            let next = ring[(i + 1) % n]
            let ux = curr.x - prev.x, uy = curr.y - prev.y
            let vx = next.x - curr.x, vy = next.y - curr.y
            let cross = abs(ux * vy - uy * vx)
            let denom = max(1e-9, hypot(ux, uy) * hypot(vx, vy))
            if cross / denom > tolerance {
                corners += 1
            }
        }
        return corners
    }

    /// Scales `points` inward around `(20, 20)` only if any point falls outside `[margin, 40 - margin]`.
    private static func fitInsideBox(_ points: [CGPoint], margin: Double) -> [CGPoint] {
        let limit = 20.0 - margin
        var maxOffset = 0.0
        for pt in points {
            maxOffset = max(maxOffset, abs(pt.x - boxCenter.x), abs(pt.y - boxCenter.y))
        }
        guard maxOffset > limit, maxOffset > 0 else { return points }
        let scale = limit / maxOffset
        return points.map { CGPoint(x: boxCenter.x + ($0.x - boxCenter.x) * scale, y: boxCenter.y + ($0.y - boxCenter.y) * scale) }
    }

    /// True if any two non-adjacent edges of the closed `ring` properly intersect.
    public static func hasSelfIntersection(_ ring: [CGPoint]) -> Bool {
        let n = ring.count
        guard n >= 4 else { return false }
        func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        func intersects(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
            let d1 = cross(a, b, c)
            let d2 = cross(a, b, d)
            let d3 = cross(c, d, a)
            let d4 = cross(c, d, b)
            return ((d1 > 1e-9 && d2 < -1e-9) || (d1 < -1e-9 && d2 > 1e-9))
                && ((d3 > 1e-9 && d4 < -1e-9) || (d3 < -1e-9 && d4 > 1e-9))
        }
        for i in 0..<(n - 2) {
            let a = ring[i], b = ring[(i + 1) % n]
            for j in (i + 2)..<n {
                if i == 0 && j == n - 1 { continue }
                let c = ring[j], d = ring[(j + 1) % n]
                if intersects(a, b, c, d) { return true }
            }
        }
        return false
    }

    // MARK: - Decorations

    /// 8 deterministic star dots (radius 0.35) orbiting outside the outline, seeded from `shape.rawValue`.
    private static func makeCelestialStars(ring: [CGPoint], shape: FaceShape) -> [FaceStyleDecorations.Dot] {
        let seed = UInt64(FaceColor.nameHash(shape.rawValue)) ^ 0x51A7_CE1E_571A_1001
        let sectorSpan = 2.0 * Double.pi / Double(celestialStarCount)
        return (0..<celestialStarCount).map { i in
            let u1 = unitHash(seed, index: UInt64(i * 2))
            let u2 = unitHash(seed, index: UInt64(i * 2 + 1))
            let angle = -Double.pi / 2 + (Double(i) + 0.18 + 0.64 * u1) * sectorSpan
            let edge = rayDistance(from: boxCenter, angle: angle, to: ring)
            let r = edge + 1.15 + 1.2 * u2
            let x = max(1.2, min(38.8, boxCenter.x + r * cos(angle)))
            let y = max(1.2, min(38.8, boxCenter.y + r * sin(angle)))
            return FaceStyleDecorations.Dot(center: CGPoint(x: x, y: y), radius: 0.35)
        }
    }

    /// 4 rivet dots (radius 0.7) at 45°/135°/225°/315°, inset cleanly inside the body outline.
    private static func makeTechnicalRivets(ring: [CGPoint]) -> [FaceStyleDecorations.Dot] {
        let angles: [Double] = [.pi / 4, 3 * .pi / 4, 5 * .pi / 4, 7 * .pi / 4]
        return angles.map { angle in
            let edge = rayDistance(from: boxCenter, angle: angle, to: ring)
            let r = max(0, edge - 2.4)
            return FaceStyleDecorations.Dot(
                center: CGPoint(x: boxCenter.x + r * cos(angle), y: boxCenter.y + r * sin(angle)),
                radius: 0.7
            )
        }
    }

    /// Deterministic uniform value in `[0, 1)` via splitmix64.
    private static func unitHash(_ seed: UInt64, index: UInt64) -> Double {
        var z = seed &+ (index &+ 1) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) * (1.0 / Double(1 << 53))
    }
}

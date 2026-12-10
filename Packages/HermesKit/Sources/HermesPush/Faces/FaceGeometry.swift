import CoreGraphics
import Foundation

/// The face's outline in Hermes's 40 × 40 face box (`docs/bot-faces.md` §1), sampled from the same
/// formulas as Hermes Bot Mode (`sampleFaceRing`), so a Bot keeps its face across both apps.
public enum FaceGeometry {
    /// Hermes's sample count. Larger faces use more so the facets don't show.
    public static let hermesSteps = 52

    /// Points around the body, clockwise from the top.
    public static func ring(_ shape: FaceShape, steps: Int = hermesSteps) -> [CGPoint] {
        switch shape {
        case .drop: return dropRing(steps)
        case .cloud: return cloudRing(steps)
        case .pebble: return pebbleRing(steps)
        case .heart: return heartRing(steps)
        case .gem: return gemRing(steps)
        case .shield: return shieldRing(steps)
        case .leaf: return leafRing(steps)
        case .moon: return moonRing(steps)
        case .chip: return chipRing(steps)
        default: break
        }
        return (0..<steps).map { i in
            let a = Double(i) / Double(steps) * .pi * 2 - .pi / 2
            let r = radius(shape, at: a)
            return CGPoint(x: 20 + r * cos(a), y: 20 + r * sin(a))
        }
    }

    /// r(a) for the formula shapes; angle `a` runs from −π/2 around (20, 20).
    public static func radius(_ shape: FaceShape, at a: Double) -> Double {
        let c = cos(a), s = sin(a)
        switch shape {
        case .squircle:
            let d = pow(pow(abs(c), 5) + pow(abs(s), 5), 1 / 5.0)
            return 16.2 / (d == 0 ? 1 : d)
        case .pill:
            let d = pow(pow(abs(c), 8) + pow(abs(s / 0.72), 8), 1 / 8.0)
            return 16 / (d == 0 ? 1 : d)
        case .triangle:
            let u = (a + .pi / 2 + .pi * 2).truncatingRemainder(dividingBy: .pi * 2)
            let sector = (u / (.pi * 2 / 3)).truncatingRemainder(dividingBy: 1)
            return 13.5 / max(0.42, cos((sector - 0.5) * 1.9))
        case .hexagon:
            let segment = Double.pi / 3
            // `Math.round` rounds halves up.
            return 16.2 * cos(segment / 2) / cos(a - segment * (a / segment + 0.5).rounded(.down))
        case .blob:
            return 16 + 1.7 * sin(3 * a) + 0.7 * cos(5 * a)
        case .flower:
            return 15.6 + 1.85 * cos(6 * a) + 0.35 * sin(3 * a + 0.5)
        case .star:
            return 14.6 + 3.0 * cos(5 * (a + .pi / 2))
        case .gear:
            let wave = max(-1.0, min(1.0, 3.6 * cos(6 * a)))
            let smooth = 0.5 + 0.5 * sin(wave * .pi / 2)
            return 13.6 + 3.6 * smooth
        case .circle, .cloud, .drop, .pebble, .heart, .gem, .shield, .leaf, .moon, .chip:
            return 16.2
        }
    }

    // MARK: Drop: the cubic down the left, a half ellipse along the bottom, the cubic back up

    static func dropRing(_ steps: Int) -> [CGPoint] {
        let n = max(8, steps / 3)
        var points: [CGPoint] = []
        for i in 0..<n {
            points.append(cubic(CGPoint(x: 20, y: 3), CGPoint(x: 20, y: 3), CGPoint(x: 6, y: 20), CGPoint(x: 6, y: 27), Double(i) / Double(n)))
        }
        for i in 0...n {
            let t = Double(i) / Double(n) * .pi
            points.append(CGPoint(x: 20 - 14 * cos(t), y: 27 + 13.5 * sin(t)))
        }
        for i in 1...n {
            points.append(cubic(CGPoint(x: 34, y: 27), CGPoint(x: 34, y: 20), CGPoint(x: 20, y: 3), CGPoint(x: 20, y: 3), Double(i) / Double(n)))
        }
        return points
    }

    static func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x, y: a * p0.y + b * p1.y + c * p2.y + d * p3.y)
    }

    // MARK: Cloud: `M11 32 a7.5 7.5 0 0 1 -1 -14.9 A9.5 9.5 0 0 1 29 12.5 A7 7 0 0 1 30 32 Z`

    /// One SVG arc, centre-parameterised.
    public struct Arc: Sendable, Equatable {
        public var center: CGPoint
        public var radius: Double
        public var start: Double
        public var sweep: Double
    }

    /// The cloud's three puffs, as SVG's endpoint arcs resolve them.
    public static let cloudArcs: [Arc] = [
        svgArc(from: CGPoint(x: 11, y: 32), radius: 7.5, sweep: true, to: CGPoint(x: 10, y: 17.1)),
        svgArc(from: CGPoint(x: 10, y: 17.1), radius: 9.5, sweep: true, to: CGPoint(x: 29, y: 12.5)),
        svgArc(from: CGPoint(x: 29, y: 12.5), radius: 7, sweep: true, to: CGPoint(x: 30, y: 32)),
    ]

    /// SVG endpoint-to-centre conversion for a circular arc (large-arc flag 0), as Hermes's `svgArc`.
    static func svgArc(from p1: CGPoint, radius: Double, sweep: Bool, to p2: CGPoint) -> Arc {
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        var r = radius
        let lambda = (dx * dx + dy * dy) / (r * r)
        if lambda > 1 { r *= lambda.squareRoot() }
        let r2 = r * r
        let num = r2 * r2 - r2 * dy * dy - r2 * dx * dx
        let den = r2 * dy * dy + r2 * dx * dx
        var sq = max(0, num / den).squareRoot()
        if !sweep { sq = -sq } // fa (0) == fs flips the root
        let cx = sq * dy + (p1.x + p2.x) / 2
        let cy = sq * -dx + (p1.y + p2.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let n = (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot()
            var a = acos(max(-1, min(1, (ux * vx + uy * vy) / (n == 0 ? 1 : n))))
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let start = angle(1, 0, (p1.x - cx) / r, (p1.y - cy) / r)
        var delta = angle((p1.x - cx) / r, (p1.y - cy) / r, (p2.x - cx) / r, (p2.y - cy) / r)
        if !sweep && delta > 0 { delta -= .pi * 2 }
        if sweep && delta < 0 { delta += .pi * 2 }
        return Arc(center: CGPoint(x: cx, y: cy), radius: r, start: start, sweep: delta)
    }

    static func cloudRing(_ steps: Int) -> [CGPoint] {
        let lengths = cloudArcs.map { abs($0.sweep) * $0.radius } + [19]
        let total = lengths.reduce(0, +)
        let n = max(64, steps)
        let n1 = max(8, Int((Double(n) * lengths[0] / total).rounded()))
        let n2 = max(10, Int((Double(n) * lengths[1] / total).rounded()))
        let n3 = max(10, Int((Double(n) * lengths[2] / total).rounded()))
        let n4 = max(4, n - n1 - n2 - n3)
        var points: [CGPoint] = []
        for (arc, count) in zip(cloudArcs, [n1, n2, n3]) {
            for i in 0..<count {
                let theta = arc.start + arc.sweep * Double(i) / Double(count)
                points.append(CGPoint(x: arc.center.x + arc.radius * cos(theta), y: arc.center.y + arc.radius * sin(theta)))
            }
        }
        for i in 0..<n4 {
            points.append(CGPoint(x: 30 + (11 - 30) * Double(i) / Double(n4), y: 32))
        }
        return points
    }

    /// The cloud exactly as Hermes paints it (its body isn't sampled or turned).
    public static func cloudPath() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 11, y: 32))
        for arc in cloudArcs {
            path.addArc(center: arc.center, radius: arc.radius, startAngle: arc.start, endAngle: arc.start + arc.sweep, clockwise: arc.sweep < 0)
        }
        path.closeSubpath()
        return path
    }

    // MARK: Extended shapes (FACE-18, app-exclusive)

    static func pebbleRing(_ steps: Int) -> [CGPoint] {
        (0..<steps).map { i in
            let a = Double(i) / Double(steps) * .pi * 2 - .pi / 2
            let rx = 16.4 * (1.04 - 0.14 * cos(2 * a))
            let ry = 15.2 * (1.06 + 0.08 * sin(2 * a))
            return CGPoint(x: 20 + rx * cos(a), y: 20 + ry * sin(a))
        }
    }

    static func heartRing(_ steps: Int) -> [CGPoint] {
        let n = max(60, steps)
        let raw = (0..<n).map { i in
            let t = Double(i) / Double(n) * .pi * 2
            let s = sin(t)
            let x = 20 + 17.6 * s * s * s
            let y = 21.0 - (12.6 * cos(t) - 3.8 * cos(2 * t) - 1.5 * cos(3 * t) - 0.5 * cos(4 * t))
            return CGPoint(x: x, y: min(36.2, max(5.5, y)))
        }
        return resample(raw, count: steps)
    }

    static func gemRing(_ steps: Int) -> [CGPoint] {
        let verts: [CGPoint] = [
            CGPoint(x: 20, y: 3.5), CGPoint(x: 35.2, y: 11.5), CGPoint(x: 35.2, y: 28.5),
            CGPoint(x: 20, y: 36.5), CGPoint(x: 4.8, y: 28.5), CGPoint(x: 4.8, y: 11.5),
        ]
        return resample(verts, count: steps)
    }

    static func shieldRing(_ steps: Int) -> [CGPoint] {
        // Include top midpoint (20, 5) so `resample` starts cleanly at top centre.
        let verts: [CGPoint] = [
            CGPoint(x: 20, y: 5), CGPoint(x: 34, y: 5), CGPoint(x: 34, y: 22),
            CGPoint(x: 22, y: 34), CGPoint(x: 18, y: 34), CGPoint(x: 6, y: 22), CGPoint(x: 6, y: 5),
        ]
        return resample(verts, count: steps)
    }

    static func leafRing(_ steps: Int) -> [CGPoint] {
        let half = max(26, steps / 2)
        let angle = 0.14
        let ca = cos(angle), sa = sin(angle)
        func rotate(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: 20 + (x - 20) * ca - (y - 20) * sa, y: 20 + (x - 20) * sa + (y - 20) * ca)
        }
        var raw: [CGPoint] = []
        raw.reserveCapacity(half * 2)
        for i in 0...half {
            let t = Double(i) / Double(half)
            let y = 3.6 + 32.8 * t
            let w = 15.4 * pow(max(0, sin(.pi * t)), 0.72) * (0.94 + 0.12 * t)
            let bend = 0.9 * sin(.pi * t)
            raw.append(rotate(20 + bend + w, y))
        }
        for i in stride(from: half - 1, through: 1, by: -1) {
            let t = Double(i) / Double(half)
            let y = 3.6 + 32.8 * t
            let w = 15.4 * pow(max(0, sin(.pi * t)), 0.72) * (0.94 + 0.12 * t)
            let bend = 0.9 * sin(.pi * t)
            raw.append(rotate(20 + bend - w, y))
        }
        return resample(raw, count: steps)
    }

    static func moonRing(_ steps: Int) -> [CGPoint] {
        let outerR = 17.2, bx = 32.8, by = 7.4, innerR = 10.4
        let dx = bx - 20, dy = by - 20
        let d = hypot(dx, dy)
        let aDist = (outerR * outerR - innerR * innerR + d * d) / (2 * d)
        let h = max(0, outerR * outerR - aDist * aDist).squareRoot()
        let mx = 20 + (aDist * dx) / d, my = 20 + (aDist * dy) / d
        let rx = (-dy * h) / d, ry = (dx * h) / d
        let pA = CGPoint(x: mx + rx, y: my + ry), pB = CGPoint(x: mx - rx, y: my - ry)
        let oA = atan2(pA.y - 20, pA.x - 20), oB = atan2(pB.y - 20, pB.x - 20)
        var oSweep = oB - oA
        while oSweep <= 0 { oSweep += .pi * 2 }
        let midO = oA + oSweep / 2
        let midPt = CGPoint(x: 20 + outerR * cos(midO), y: 20 + outerR * sin(midO))
        var startOuter = oA, sweepOuter = oSweep, startPt = pA, endPt = pB
        if hypot(midPt.x - bx, midPt.y - by) < innerR {
            startOuter = oB
            sweepOuter = .pi * 2 - oSweep
            startPt = pB
            endPt = pA
        }
        let iStart = atan2(endPt.y - by, endPt.x - bx)
        let iEnd = atan2(startPt.y - by, startPt.x - bx)
        var iSweep = iEnd - iStart
        while iSweep > .pi { iSweep -= .pi * 2 }
        while iSweep < -.pi { iSweep += .pi * 2 }
        let midI = iStart + iSweep / 2
        let midIPt = CGPoint(x: bx + innerR * cos(midI), y: by + innerR * sin(midI))
        if hypot(midIPt.x - 20, midIPt.y - 20) > outerR {
            iSweep = iSweep > 0 ? iSweep - .pi * 2 : iSweep + .pi * 2
        }
        let n = max(60, steps)
        let nOut = Int((Double(n) * 0.65).rounded())
        let nIn = n - nOut
        var raw: [CGPoint] = []
        raw.reserveCapacity(n)
        for i in 0..<nOut {
            let th = startOuter + sweepOuter * Double(i) / Double(nOut)
            raw.append(CGPoint(x: 20 + outerR * cos(th), y: 20 + outerR * sin(th)))
        }
        for i in 0..<nIn {
            let th = iStart + iSweep * Double(i) / Double(nIn)
            raw.append(CGPoint(x: bx + innerR * cos(th), y: by + innerR * sin(th)))
        }
        return resample(raw, count: steps)
    }

    static func chipRing(_ steps: Int) -> [CGPoint] {
        let segs = max(5, steps / 16)
        var raw = roundedPolygon(
            [CGPoint(x: 7.5, y: 7.5), CGPoint(x: 32.5, y: 7.5), CGPoint(x: 32.5, y: 32.5), CGPoint(x: 7.5, y: 32.5)],
            radius: 3.5, arcSegs: segs
        )
        // Insert top midpoint after corner 0's arc so `resample` starts cleanly at (20, 7.5).
        raw.insert(CGPoint(x: 20, y: 7.5), at: segs + 1)
        return resample(raw, count: steps)
    }

    /// Circular fillets at every polygon corner, matching `sampleRoundedPolygon`.
    static func roundedPolygon(_ verts: [CGPoint], radius rWanted: Double, arcSegs: Int) -> [CGPoint] {
        let n = verts.count
        var pts: [CGPoint] = []
        for i in 0..<n {
            let prev = verts[(i - 1 + n) % n]
            let curr = verts[i]
            let next = verts[(i + 1) % n]
            let v1x = prev.x - curr.x, v1y = prev.y - curr.y
            let v2x = next.x - curr.x, v2y = next.y - curr.y
            let len1 = max(1e-9, hypot(v1x, v1y)), len2 = max(1e-9, hypot(v2x, v2y))
            let u1x = v1x / len1, u1y = v1y / len1
            let u2x = v2x / len2, u2y = v2y / len2
            let dot = max(-0.9999, min(0.9999, u1x * u2x + u1y * u2y))
            let halfAng = acos(dot) / 2
            let tanH = tan(halfAng)
            let trim = min(min(len1, len2) * 0.46, rWanted / max(0.05, tanH))
            let r = trim * tanH
            let p1 = CGPoint(x: curr.x + u1x * trim, y: curr.y + u1y * trim)
            let p2 = CGPoint(x: curr.x + u2x * trim, y: curr.y + u2y * trim)
            let bx = u1x + u2x, by = u1y + u2y
            let bl = max(1e-9, hypot(bx, by))
            let dist = r / max(0.05, sin(halfAng))
            let cx = curr.x + (bx / bl) * dist, cy = curr.y + (by / bl) * dist
            let a1 = atan2(p1.y - cy, p1.x - cx)
            let a2 = atan2(p2.y - cy, p2.x - cx)
            var da = a2 - a1
            while da > .pi { da -= .pi * 2 }
            while da < -.pi { da += .pi * 2 }
            for k in 0...arcSegs {
                let th = a1 + da * Double(k) / Double(arcSegs)
                pts.append(CGPoint(x: cx + r * cos(th), y: cy + r * sin(th)))
            }
        }
        return pts
    }

    /// `count` points evenly spaced along a closed ring by arc length, starting nearest the top
    /// centre: two shapes resampled this way morph point to point.
    public static func resample(_ ring: [CGPoint], count: Int) -> [CGPoint] {
        guard ring.count > 2, count > 2 else { return ring }
        // One winding for every shape (the drop is sampled the other way round), or a morph
        // collapses through the middle.
        var ring = ring
        let area = zip(ring, ring.dropFirst() + [ring[0]]).reduce(0.0) { $0 + ($1.0.x * $1.1.y - $1.1.x * $1.0.y) }
        if area < 0 { ring.reverse() }
        // Start at the point closest to straight up from the centre, so outlines line up.
        let start = ring.indices.min { abs(ring[$0].x - 20) + max(0, ring[$0].y - 20) * 4 < abs(ring[$1].x - 20) + max(0, ring[$1].y - 20) * 4 } ?? 0
        let ordered = Array(ring[start...] + ring[..<start])
        var lengths: [Double] = [0]
        for i in 1...ordered.count {
            let a = ordered[i - 1], b = ordered[i % ordered.count]
            lengths.append(lengths[i - 1] + hypot(b.x - a.x, b.y - a.y))
        }
        let total = lengths.last ?? 1
        var points: [CGPoint] = []
        var segment = 0
        for k in 0..<count {
            let target = total * Double(k) / Double(count)
            while segment < ordered.count - 1, lengths[segment + 1] < target { segment += 1 }
            let a = ordered[segment], b = ordered[(segment + 1) % ordered.count]
            let span = lengths[segment + 1] - lengths[segment]
            let t = span > 0 ? (target - lengths[segment]) / span : 0
            points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
        return points
    }
}

/// A shape as the app draws it: the outline fitted into the 40 × 40 face box. Every shape gets
/// about the same weight (a square no longer looms over a hexagon), sits centred with room to move,
/// and never reaches past the box.
public struct FaceBody: @unchecked Sendable {
    /// Decorative strokes or fills belonging to a shape, already fitted into the 40 × 40 face box.
    public struct Details: @unchecked Sendable {
        public struct Stroke: @unchecked Sendable {
            public let path: CGPath
            public let lineWidth: Double
            public let lineCap: CGLineCap
            public let lineJoin: CGLineJoin
            public let darkInk: FaceInk
            public let lightInk: FaceInk
        }

        public struct Fill: @unchecked Sendable {
            public let path: CGPath
            public let color: FaceInk
        }

        /// Filled behind the body (chip pins).
        public let outerFill: Fill?
        /// Stroked inside the body, clipped to it (gem facets, leaf midrib, gear arc).
        public let innerStroke: Stroke?
        /// Filled inside the body, clipped to it (chip Pin-1 dot).
        public let innerFill: Fill?
    }

    public let shape: FaceShape
    public let style: FaceStyle
    /// 52-point outline (`FaceGeometry.hermesSteps`) after applying `style`.
    public let ring: [CGPoint]
    /// `pointCount` points evenly spaced along the outline, the same way round for every shape and
    /// starting at the top: drawn as is, and morphed point to point.
    public let points: [CGPoint]
    public let path: CGPath
    public let bounds: CGRect
    /// The midpoint between the eyes.
    public let eyes: CGPoint
    /// How far the eyes can look each way and still sit on the body.
    public let gaze: GazeRange
    /// Optional shape-specific exterior/interior details (gem, leaf, chip, gear).
    public let details: Details?
    /// Style-level transformation result and optional decorations (`soft`, `celestial`, `technical`).
    public let styleResult: FaceStyleResult

    public struct GazeRange: Sendable, Equatable {
        public var left: Double
        public var right: Double
        public var up: Double
        public var down: Double

        /// `(x, y)` pulled back inside the range.
        public func clamp(x: Double, y: Double) -> (x: Double, y: Double) {
            (max(-left, min(right, x)), max(-up, min(down, y)))
        }
    }

    public static let pointCount = 240
    /// The eyes' half spacing and size (Hermes's 15.4 / 24.6 and rx 2.2).
    public static let eyeSpread = 4.6
    public static let eyeRadius = 2.2
    /// The weight every shape is fitted to (about a 29.5-unit circle), and the most room one may take.
    static let targetArea = 680.0
    static let maxExtent = 33.0

    private struct CacheKey: Hashable, Sendable {
        let shape: FaceShape
        let style: FaceStyle
    }

    public static func of(_ shape: FaceShape, style: FaceStyle = .classic) -> FaceBody {
        cache[CacheKey(shape: shape, style: style)] ?? make(shape, style: style)
    }

    private static let cache: [CacheKey: FaceBody] = {
        var map: [CacheKey: FaceBody] = [:]
        map.reserveCapacity(FaceShape.allCases.count * FaceStyle.allCases.count)
        for shape in FaceShape.allCases {
            let base = makeBase(shape)
            for style in FaceStyle.allCases {
                map[CacheKey(shape: shape, style: style)] = make(shape, style: style, base: base)
            }
        }
        return map
    }()

    /// The eye line, as a share of the body's height from its top: lower where the top narrows or
    /// carries a cutout.
    static func eyeLine(_ shape: FaceShape) -> Double {
        switch shape {
        case .triangle: 0.62
        case .drop, .cloud: 0.60
        case .moon: 0.58
        case .star: 0.48
        case .pill, .heart, .chip: 0.46
        case .circle, .squircle, .hexagon, .blob, .pebble, .gem, .shield, .leaf, .flower, .gear: 0.44
        }
    }

    private struct FittedBase {
        let fitted: [CGPoint]
        let ring52: [CGPoint]
        let bounds52: CGRect
        let center: CGPoint
        let scale: Double
        let details: Details?
    }

    private static func makeBase(_ shape: FaceShape) -> FittedBase {
        let raw = FaceGeometry.resample(FaceGeometry.ring(shape, steps: 480), count: 480)
        let rawBounds = boundingBox(raw)
        var scale = (targetArea / max(1, area(raw))).squareRoot()
        scale = min(scale, maxExtent / max(rawBounds.width, rawBounds.height))
        let center = CGPoint(x: rawBounds.midX, y: rawBounds.midY)
        let fitted = raw.map { CGPoint(x: 20 + ($0.x - center.x) * scale, y: 20 + ($0.y - center.y) * scale) }
        let ring52 = FaceGeometry.resample(fitted, count: FaceGeometry.hermesSteps)
        let bounds52 = boundingBox(ring52)
        let details = makeDetails(shape, center: center, scale: scale)
        return FittedBase(fitted: fitted, ring52: ring52, bounds52: bounds52, center: center, scale: scale, details: details)
    }

    static func make(_ shape: FaceShape, style: FaceStyle = .classic) -> FaceBody {
        make(shape, style: style, base: makeBase(shape))
    }

    private static func make(_ shape: FaceShape, style: FaceStyle, base: FittedBase) -> FaceBody {
        let styleResult = FaceStyleTransform.apply(style, to: base.ring52, bounds: base.bounds52, shape: shape)
        let points: [CGPoint]
        let pathPoints: [CGPoint]
        switch style {
        case .classic, .celestial, .technical:
            points = FaceGeometry.resample(base.fitted, count: pointCount)
            pathPoints = points
        case .sharp:
            if let verts = styleResult.polygonVertices, !verts.isEmpty {
                points = FaceStyleTransform.subdividePolygon(verts, totalPoints: pointCount)
                pathPoints = verts
            } else {
                points = FaceGeometry.resample(styleResult.ring, count: pointCount)
                pathPoints = styleResult.ring
            }
        case .soft, .organic:
            points = FaceGeometry.resample(styleResult.ring, count: pointCount)
            pathPoints = styleResult.ring
        }
        let path = CGMutablePath()
        path.addLines(between: pathPoints)
        path.closeSubpath()
        let bounds = boundingBox(pathPoints)
        let eyes = CGPoint(x: 20, y: bounds.minY + bounds.height * eyeLine(shape))
        return FaceBody(
            shape: shape,
            style: style,
            ring: styleResult.ring,
            points: points,
            path: path,
            bounds: bounds,
            eyes: eyes,
            gaze: gazeRange(path: path, eyes: eyes),
            details: base.details,
            styleResult: styleResult
        )
    }

    private static func makeDetails(_ shape: FaceShape, center: CGPoint, scale: Double) -> Details? {
        func fit(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: 20 + (x - center.x) * scale, y: 20 + (y - center.y) * scale)
        }
        func fitRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
            let origin = fit(x, y)
            return CGRect(x: origin.x, y: origin.y, width: w * scale, height: h * scale)
        }
        switch shape {
        case .gem:
            let path = CGMutablePath()
            path.move(to: fit(20, 3.5))
            path.addLine(to: fit(11.5, 10.8))
            path.addLine(to: fit(28.5, 10.8))
            path.addLine(to: fit(20, 3.5))
            path.move(to: fit(4.8, 11.5))
            path.addLine(to: fit(11.5, 10.8))
            path.move(to: fit(35.2, 11.5))
            path.addLine(to: fit(28.5, 10.8))
            path.move(to: fit(4.8, 28.5))
            path.addLine(to: fit(20, 26.2))
            path.addLine(to: fit(35.2, 28.5))
            path.move(to: fit(20, 26.2))
            path.addLine(to: fit(20, 36.5))
            return Details(
                outerFill: nil,
                innerStroke: Details.Stroke(
                    path: path, lineWidth: 1.05 * scale, lineCap: .butt, lineJoin: .miter,
                    darkInk: FaceInk(1, 1, 1, 0.34), lightInk: FaceInk(0, 0, 0, 0.28)
                ),
                innerFill: nil
            )
        case .leaf:
            let path = CGMutablePath()
            path.move(to: fit(22.1, 4.6))
            path.addQuadCurve(to: fit(20.8, 12.2), control: fit(21.4, 9.2))
            path.move(to: fit(19.9, 23.0))
            path.addQuadCurve(to: fit(17.8, 35.6), control: fit(19.2, 29.5))
            return Details(
                outerFill: nil,
                innerStroke: Details.Stroke(
                    path: path, lineWidth: 1.15 * scale, lineCap: .round, lineJoin: .round,
                    darkInk: FaceInk(1, 1, 1, 0.28), lightInk: FaceInk(0, 0, 0, 0.22)
                ),
                innerFill: nil
            )
        case .chip:
            let pins = CGMutablePath()
            let pw = 2.2, pl = 3.4
            for p in [13.5, 20.0, 26.5] {
                pins.addRect(fitRect(p - pw / 2, 4.1, pw, pl))
                pins.addRect(fitRect(p - pw / 2, 32.5, pw, pl))
                pins.addRect(fitRect(4.1, p - pw / 2, pl, pw))
                pins.addRect(fitRect(32.5, p - pw / 2, pl, pw))
            }
            let dotCenter = fit(11.0, 11.0)
            let dotR = 1.2 * scale
            let dot = CGPath(ellipseIn: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2), transform: nil)
            return Details(
                outerFill: Details.Fill(path: pins, color: FaceInk(170 / 255, 182 / 255, 198 / 255, 0.92)),
                innerStroke: nil,
                innerFill: Details.Fill(path: dot, color: FaceInk(240 / 255, 133 / 255, 46 / 255, 0.95))
            )
        case .gear:
            let arc = CGMutablePath()
            arc.addArc(center: fit(20, 20), radius: 10.8 * scale, startAngle: -.pi * 0.34, endAngle: -.pi * 0.12, clockwise: false)
            let orange = FaceInk(240 / 255, 133 / 255, 46 / 255, 0.92)
            return Details(
                outerFill: nil,
                innerStroke: Details.Stroke(
                    path: arc, lineWidth: 1.4 * scale, lineCap: .round, lineJoin: .round,
                    darkInk: orange, lightInk: orange
                ),
                innerFill: nil
            )
        default:
            return nil
        }
    }

    /// How far both eyes (with a margin) can move along each axis and stay inside the outline.
    static func gazeRange(path: CGPath, eyes: CGPoint) -> GazeRange {
        func fits(_ dx: Double, _ dy: Double) -> Bool {
            let margin = 1.4
            let reach = eyeRadius + margin
            for side in [-eyeSpread, eyeSpread] {
                let x = eyes.x + side + dx, y = eyes.y + dy
                for (px, py) in [(x - reach, y), (x + reach, y), (x, y - reach - 0.2), (x, y + reach + 0.2),
                                 (x - reach * 0.7, y - reach * 0.7), (x + reach * 0.7, y - reach * 0.7),
                                 (x - reach * 0.7, y + reach * 0.7), (x + reach * 0.7, y + reach * 0.7)] {
                    if !path.contains(CGPoint(x: px, y: py)) { return false }
                }
            }
            return true
        }
        func reach(_ step: (Double) -> (Double, Double)) -> Double {
            var distance = 0.0
            while distance < 3.4 {
                let (dx, dy) = step(distance + 0.1)
                guard fits(dx, dy) else { break }
                distance += 0.1
            }
            return distance
        }
        return GazeRange(
            left: reach { (-$0, 0) }, right: reach { ($0, 0) },
            up: reach { (0, -$0) }, down: reach { (0, $0) }
        )
    }

    static func boundingBox(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func area(_ points: [CGPoint]) -> Double {
        abs(zip(points, points.dropFirst() + [points[0]]).reduce(0.0) { $0 + ($1.0.x * $1.1.y - $1.1.x * $1.0.y) }) / 2
    }
}

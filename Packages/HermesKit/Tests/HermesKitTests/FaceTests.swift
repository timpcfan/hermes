import CoreGraphics
import Foundation
import HermesKit
import Testing
@testable import HermesPush

/// The faces keep Hermes Bot Mode's shapes and colours (`avatar.tsx`, `profile-color.ts`; the expected
/// numbers were worked out independently from its formulas), fitted and moved the app's own way.
@Suite("Bot faces")
struct FaceTests {
    private func near(_ a: CGPoint, _ x: Double, _ y: Double, _ tolerance: Double = 0.001) -> Bool {
        abs(a.x - x) < tolerance && abs(a.y - y) < tolerance
    }

    @Test func outlinesFollowHermesFormulas() {
        let expected: [FaceShape: [(Int, Double, Double)]] = [
            .circle: [(0, 20, 3.8), (7, 32.1259, 9.2574), (13, 36.2, 20), (20, 30.7426, 32.1259), (39, 3.8, 20)],
            .squircle: [(0, 20, 3.8), (7, 34.8487, 6.8452), (13, 36.2, 20), (20, 33.1548, 34.8487), (39, 3.8, 20)],
            .pill: [(0, 20, 8.48), (7, 32.7233, 8.7282), (13, 36, 20), (20, 30.1714, 31.4811), (39, 4, 20)],
            .triangle: [(0, 20, -3.2085), (7, 30.2759, 10.8963), (13, 35.1806, 20), (20, 31.3117, 32.7683), (39, 4.8194, 20)],
            .hexagon: [(0, 20, 3.8), (7, 31.0711, 10.1919), (13, 34.0296, 20), (20, 29.4952, 30.7179), (39, 5.9704, 20)],
        ]
        for (shape, points) in expected {
            let ring = FaceGeometry.ring(shape)
            #expect(ring.count == 52)
            for (index, x, y) in points {
                #expect(near(ring[index], x, y), "\(shape) point \(index): \(ring[index])")
            }
        }
        // Drop: 17 + 18 + 17 points, from the tip.
        let drop = FaceGeometry.ring(.drop)
        #expect(drop.count == 52 && near(drop[0], 20, 3))
    }

    @Test func cloudArcsResolveLikeSVG() {
        let arcs = FaceGeometry.cloudArcs
        let expected: [(Double, Double, Double, Double, Double)] = [
            (11.2038, 24.5028, 7.5, 1.598, 2.9532), (19.5, 14.8, 9.7745, 2.9041, 3.1416), (29.5, 22.25, 9.7628, -1.622, 3.1416),
        ]
        for (arc, e) in zip(arcs, expected) {
            #expect(abs(arc.center.x - e.0) < 0.001 && abs(arc.center.y - e.1) < 0.001)
            #expect(abs(arc.radius - e.2) < 0.001 && abs(arc.start - e.3) < 0.001 && abs(arc.sweep - e.4) < 0.001)
        }
    }

    @Test func morphsKeepEveryOutlineTheSameWayRound() {
        // Halfway between any two shapes the outline stays a body: never thinner than either.
        func width(_ points: [CGPoint]) -> Double { (points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0) }
        for a in FaceShape.allCases {
            for b in FaceShape.allCases where a != b {
                let ra = FaceGeometry.resample(FaceGeometry.ring(a, steps: 160), count: 120)
                let rb = FaceGeometry.resample(FaceGeometry.ring(b, steps: 160), count: 120)
                let half = zip(ra, rb).map { CGPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
                #expect(width(half) > min(width(ra), width(rb)) * 0.8, "\(a) → \(b)")
            }
        }
    }

    @Test func coloursComeFromTheNameAndEyesFromLuminance() {
        // Hermes `hashString` and `defaultShapeFor`.
        #expect(FaceColor.nameHash("researcher") % 360 == 312)
        #expect(FaceShape.forName("researcher") == .hexagon && FaceShape.forName("writer") == .drop)
        // hsl(H 68% 58%): cream eyes exactly on red, blue and violet.
        let cream = FaceColor.swatches.enumerated().filter { $0.element.isDark }.map { $0.offset * 30 }
        #expect(cream == [0, 240, 270])
        #expect(!FaceColor.defaultViolet.isDark)
        // One dark pupil on every body; the old cream-eyed swap only survives on the monogram inks.
        #expect(FaceColor.swatches.allSatisfy { $0.pupil == .pupil && $0.pupilCatchlight == .catchlightWhite })
        #expect(FaceColor.swatches[0].eye == .eyeOnDark && FaceColor.swatches[0].catchlight == .sparkleOnDark)
        #expect(FaceColor.swatches[2].eye == .eyeOnLight && FaceColor.swatches[2].catchlight == .sparkleOnLight)
        // The halo rule: the twelve standard swatches all hold a black pupil (nothing in that set
        // is near-black); the deep row of the app's palette is where the ring earns its keep.
        #expect(FaceColor.swatches.allSatisfy { !$0.needsEyeHalo })
        #expect(FaceColor(hue: 240, saturation: 0.62, lightness: 0.12).needsEyeHalo)
        #expect(!FaceColor.hue(210).needsEyeHalo)
        // Stored forms.
        #expect(FaceColor(css: "hsl(240 68% 58%)") == FaceColor.hue(240))
        #expect(FaceColor(css: "hsl(240, 68%, 58%)") == FaceColor.hue(240))
        #expect(FaceColor(css: "#8b5cf6") == .defaultViolet)
        // The default profile: violet squircle unless customised.
        #expect(FaceLook(profile: "default") == FaceLook(shape: .squircle, color: .defaultViolet))
        #expect(FaceLook(profile: "default", shape: "cloud", customized: true).shape == .cloud)
        #expect(FaceLook(profile: "writer").color == FaceColor.forName("writer"))
    }

    @Test func eighteenShapesAndSquareFrame() {
        #expect(FacePainter.height(forWidth: 40) == 40)
        #expect(FaceShape.allCases.count == 18)
        let extended: [FaceShape] = [.blob, .pebble, .heart, .gem, .shield, .leaf, .flower, .star, .moon, .chip, .gear]
        for shape in extended {
            let ring = FaceGeometry.ring(shape)
            #expect(ring.count == 52, "\(shape) ring count \(ring.count)")
            for pt in ring {
                #expect(pt.x >= 0 && pt.x <= 40 && pt.y >= 0 && pt.y <= 40, "\(shape) point outside 40x40: \(pt)")
            }
        }
        for shape in FaceShape.allCases {
            let resampled = FaceGeometry.resample(FaceGeometry.ring(shape), count: FaceGeometry.hermesSteps)
            #expect(resampled.count == 52)
            let body = FaceBody.of(shape)
            #expect(body.bounds.minX >= 0 && body.bounds.maxX <= 40, "\(shape) x bounds \(body.bounds)")
            #expect(body.bounds.minY >= 0 && body.bounds.maxY <= 40, "\(shape) y bounds \(body.bounds)")
            #expect(body.bounds.width <= 36 && body.bounds.height <= 36, "\(shape) size \(body.bounds.size)")
            #expect(abs(body.bounds.midX - 20) < 1 && abs(body.bounds.midY - 20) < 1, "\(shape) center (\(body.bounds.midX), \(body.bounds.midY))")
        }
    }

    @Test func everyShapeFitsWholeWithRoomToMove() {
        for shape in FaceShape.allCases {
            let body = FaceBody.of(shape)
            // Inside the 40 × 40 face box with room for a lean and a breath.
            #expect(body.bounds.minX >= 3 && body.bounds.maxX <= 37, "\(shape) \(body.bounds)")
            #expect(body.bounds.minY >= 3 && body.bounds.maxY <= 37, "\(shape) \(body.bounds)")
            // About the same weight: no shape looms over another.
            let area = FaceBody.area(body.points)
            #expect(area > 500 && area < 700, "\(shape) area \(area)")
            // Leaning 4° and breathing in, still inside the 40 × 40 canvas.
            let base = body.bounds.maxY, angle = 4.0 * .pi / 180
            for point in body.points {
                let dx = point.x - 20, dy = (point.y - base) * 1.03
                let x = 20 + dx * cos(angle) - dy * sin(angle), y = base + dx * sin(angle) + dy * cos(angle)
                #expect(x > 0.5 && x < 39.5 && y > 0.5 && y < 39.5, "\(shape) leaves the canvas at \(x), \(y)")
            }
        }
    }

    @Test func eyeSafetyZoneContainedWithMargin() {
        let margin = 1.5
        let rx = FaceBody.eyeRadius
        let ry = max(2.3, 2.6 * 0.74)
        for shape in FaceShape.allCases {
            let body = FaceBody.of(shape)
            for side in [-FaceBody.eyeSpread, FaceBody.eyeSpread] {
                let cx = body.eyes.x + side
                let cy = body.eyes.y
                for dx in [-(rx + margin), 0, rx + margin] {
                    for dy in [-(ry + margin), 0, ry + margin] {
                        let pt = CGPoint(x: cx + dx, y: cy + dy)
                        #expect(body.path.contains(pt), "\(shape) misses eye safety point \(pt) around (\(cx), \(cy))")
                    }
                }
            }
        }
    }

    @Test func eyesStayOnTheBodyWhereverTheyLook() {
        for shape in FaceShape.allCases {
            let body = FaceBody.of(shape)
            #expect(body.gaze.left >= 0.8 && body.gaze.right >= 0.8, "\(shape) eyes can hardly move: \(body.gaze)")
            for mood in FaceMood.allCases {
                for step in 0..<400 {
                    let pose = FacePose.of(mood, at: Double(step) * 0.05, seed: 77)
                    let gaze = body.gaze.clamp(x: pose.gazeX, y: pose.gazeY)
                    for side in [-FaceBody.eyeSpread, FaceBody.eyeSpread] {
                        let eye = CGPoint(x: body.eyes.x + side + gaze.x, y: body.eyes.y + gaze.y)
                        for corner in [CGPoint(x: -2.2, y: 0), CGPoint(x: 2.2, y: 0), CGPoint(x: 0, y: -2.6), CGPoint(x: 0, y: 2.6)] {
                            #expect(body.path.contains(CGPoint(x: eye.x + corner.x, y: eye.y + corner.y)), "\(shape) \(mood) eye off the body")
                        }
                    }
                }
            }
        }
    }

    @Test func eachBotKeepsItsOwnTime() {
        // The same Bot moves the same way every time; two Bots don't blink or glance in step.
        let a = (0..<300).map { FacePose.of(.idle, at: Double($0) * 0.05, seed: 1) }
        let again = (0..<300).map { FacePose.of(.idle, at: Double($0) * 0.05, seed: 1) }
        let b = (0..<300).map { FacePose.of(.idle, at: Double($0) * 0.05, seed: 2) }
        #expect(a == again)
        let blinksA = Set(a.indices.filter { a[$0].lid < 0.5 }), blinksB = Set(b.indices.filter { b[$0].lid < 0.5 })
        #expect(!blinksA.isEmpty && !blinksB.isEmpty)
        #expect(blinksA != blinksB)
        #expect(zip(a, b).contains { abs($0.gazeX - $1.gazeX) > 0.5 })
        // Idle eyes look around: not frozen straight ahead.
        #expect(Set(a.map { ($0.gazeX * 10).rounded() }).count > 3)
    }

    @Test func blinksCloseAndOpenSmoothly() {
        #expect(FacePose.lidCurve(-0.1) == 1)
        #expect(FacePose.lidCurve(0.035) > 0 && FacePose.lidCurve(0.035) < 1)
        #expect(FacePose.lidCurve(0.1) == 0)
        #expect(FacePose.lidCurve(0.18) > 0 && FacePose.lidCurve(0.18) < 1)
        #expect(FacePose.lidCurve(0.3) == 1)
        // Half-shut eyes draw as narrower ellipses, then a line.
        #expect(FaceFrame.eyes(for: .idle, pose: FacePose(lid: 1)) == .open(height: 2.3))
        #expect(FaceFrame.eyes(for: .idle, pose: FacePose(lid: 0.5)) == .open(height: 1.15))
        #expect(FaceFrame.eyes(for: .idle, pose: FacePose(lid: 0.05)) == .closed)
        #expect(FaceFrame.eyes(for: .working, pose: FacePose()) == .open(height: 2.6))
        #expect(FaceFrame.eyes(for: .happy, pose: FacePose(lid: 0)) == .happy)
        #expect(FaceFrame(mood: .sleeping, pose: .rest).bodyOpacity == 0.45)
    }

    @Test func busyMoodsDropDotsAndThinkingDimsWithNarrowedUpwardGaze() {
        let think = FacePose.of(.thinking, at: 2, seed: 5)
        #expect(think.gazeY <= -2.3) // eyes raised high
        #expect(think.lid <= 0.74 + 1e-9) // narrowed 26% (or blinking lower)
        #expect(think.tint == 1)
        #expect(abs(think.lean) <= 2.0 + 1e-9)
        let work = (0..<100).map { FacePose.of(.working, at: Double($0) * 0.05, seed: 5) }
        #expect(work.allSatisfy { $0.gazeY > 0.5 && $0.tint == 0 }) // down, on the work
        #expect(work.contains { $0.gazeX < -1 } && work.contains { $0.gazeX > 1 }) // reading along
        // Dots are retained on FacePose for source compatibility, always (0, 0, 0).
        for mood in FaceMood.allCases {
            let pose = FacePose.of(mood, at: 2, seed: 5)
            #expect(pose.dots == (0, 0, 0), "\(mood) dots should stay zero")
            #expect(pose.tint == (mood == .thinking ? 1 : 0))
        }
        #expect(FacePose.of(.sleeping, at: 2).lid == 0)
        // Thinking dim lowers S by 8% and L by 5% in HSL; eye & catchlight inks stay untouched.
        let base = FaceColor.hue(210)
        let dimmed = base.dimmed(by: 1)
        #expect(abs(dimmed.hsl.saturation - base.hsl.saturation * 0.92) < 1e-6)
        #expect(abs(dimmed.hsl.lightness - base.hsl.lightness * 0.95) < 1e-6)
        #expect(base.dimmed(by: 0) == base)
    }

    @Test func moodChangesBlendOverFourTenthsWithEaseOut() {
        var transition = FaceTransition(target: FaceTarget(mood: .idle, seed: 3), at: 10)
        let from = transition.pose(at: 10)
        transition.change(to: FaceTarget(mood: .thinking, seed: 3), at: 10)
        #expect(abs(transition.pose(at: 10).lean - from.lean) < 1e-9)
        #expect(transition.pose(at: 10).tint == 0)
        let half = transition.pose(at: 10.2), think = FacePose.of(.thinking, at: 10.2, seed: 3)
        // 1 − (1 − 0.5)² = 0.75 of the way.
        #expect(abs(half.lean - (from.lean + (think.lean - from.lean) * 0.75)) < 1e-9)
        #expect(abs(half.tint - 0.75) < 1e-9)
        #expect(transition.pose(at: 10.4) == FacePose.of(.thinking, at: 10.4, seed: 3))
        #expect(transition.pose(at: 10.4).tint == 1)
        // Looking at something: up to ±3.2.
        #expect(FaceTarget(mood: .idle, look: CGVector(dx: -2, dy: 0.5)).pose(at: 1).gazeX == -3.2)
    }

    @Test(arguments: [FaceMood.idle, .listening, .thinking, .working])
    func aLoopFollowsTheMoodAndRepeatsWithoutASeam(mood: FaceMood) {
        let target = FaceTarget(mood: mood, seed: 7)
        let shape = FaceShape.hexagon
        let body = FaceBody.of(shape)
        let loop = FaceLoop.make(target, shape: shape, pointSize: 40)
        // Every channel stays within its tolerance of the pose itself, a period later too.
        // On the loop's own samples (60 a second), where its keys are exact.
        for into in stride(from: 0.0, to: loop.duration, by: 22.0 / 60) {
            let pose = target.pose(at: into + FaceTarget.period * 3)
            let gaze = body.gaze.clamp(x: pose.gazeX, y: pose.gazeY)
            #expect(abs(loop.value(of: loop.lean, at: into) - pose.lean) < 0.031)
            #expect(abs(loop.value(of: loop.scaleY, at: into) - pose.breath) < 0.0005)
            #expect(abs(loop.value(of: loop.eyesX, at: into) - (body.eyes.x + gaze.x)) < 0.021)
            #expect(abs(loop.value(of: loop.eyesY, at: into) - (body.eyes.y + gaze.y)) < 0.021)
            #expect(abs(loop.value(of: loop.lid, at: into) - pose.lid) < 0.011)
            #expect(abs(loop.value(of: loop.dots[1], at: into) - pose.dots.1) < 0.011)
        }
        // The last key is the first: no jump where it repeats.
        for track in [loop.lean, loop.scaleX, loop.scaleY, loop.eyesX, loop.eyesY, loop.lid] + loop.dots {
            #expect(track.keyTimes.first == 0 && track.keyTimes.last == 1)
            #expect(abs(track.values.first! - track.values.last!) < 1e-9)
            #expect(zip(track.keyTimes, track.keyTimes.dropFirst()).allSatisfy { $0 <= $1 })
        }
        // The motion itself wraps: the end of a period runs into the start of the next.
        let end = target.pose(at: FaceTarget.period - 0.001), next = target.pose(at: FaceTarget.period)
        #expect(abs(end.lean - next.lean) < 0.01 && abs(end.gazeX - next.gazeX) < 0.01 && abs(end.lid - next.lid) < 0.05)
        // Thinned: far fewer keys than the 2,400 samples.
        #expect(loop.lean.values.count < 600 && loop.scaleY.values.count < 600)
    }

    @Test func aLoopsEyesShutAndLoseTheirCatchlightAsThePainterDraws() {
        let loop = FaceLoop.make(FaceTarget(mood: .idle, seed: 2), shape: .circle, pointSize: 40)
        // Discrete tracks: one more key time than values, for Core Animation.
        #expect(loop.open.keyTimes.count == loop.open.values.count + 1)
        #expect(loop.catchlight.keyTimes.count == loop.catchlight.values.count + 1)
        // Idle blinks about every 4.4 s, so a 40 s loop shuts its eyes several times.
        #expect(loop.open.values.filter { $0 == 0 }.count >= 5)
        for sample in 0..<2300 {
            // Halfway to the next sample: the step the sample began.
            let lid = FacePose.of(.idle, at: Double(sample) / 60, seed: 2).lid
            let shown = loop.value(of: loop.open, at: (Double(sample) + 0.5) / 60)
            if 2.3 * lid < 0.3 { #expect(shown == 0) }
            if 2.3 * lid > 0.4 { #expect(shown == 1) }
        }
        // Small faces draw no catchlight at all.
        let small = FaceLoop.make(FaceTarget(mood: .idle, seed: 2), shape: .circle, pointSize: 22)
        #expect(small.catchlight.values == [0])
        // Reduce Motion: no sway or glance, the blinks stay.
        let still = FaceLoop.make(FaceTarget(mood: .idle, seed: 2), shape: .circle, pointSize: 40, stilled: true)
        #expect(still.lean.constant == 0 && still.eyesX.constant == FaceBody.of(.circle).eyes.x)
        #expect(still.open.values.contains(0))
    }

    @Test func increaseContrastOutlinesPaleBodies() {
        let darkWindow = FaceColor(hex: 0x1C1C1E)
        #expect(FaceColor.hue(60).contrast(with: .white) < 3 && FaceColor.hue(240).contrast(with: darkWindow) < 3)
        #expect(FacePainter.contrastOutline(for: .hue(30), on: .white, separator: .gray) != nil) // orange is 2.3:1 too
        #expect(FacePainter.contrastOutline(for: .hue(240), on: .white, separator: .gray) == nil)
    }

    @Test func faceStyleLabelsMatchRawValues() {
        let expected: [(FaceStyle, String, String)] = [
            (.classic, "classic", "经典"),
            (.soft, "soft", "软萌"),
            (.sharp, "sharp", "硬边"),
            (.organic, "organic", "有机"),
            (.celestial, "celestial", "星夜"),
            (.technical, "technical", "工程"),
        ]
        #expect(FaceStyle.allCases.count == 6)
        for (style, raw, label) in expected {
            #expect(style.rawValue == raw)
            #expect(style.label == label)
            #expect(FaceStyle(rawValue: raw) == style)
        }
    }

    @Test func all108StyleShapeTransformsKeep52PointsInBoxAndEyeSafety() {
        let margin = 1.5
        let rx = FaceBody.eyeRadius
        let ry = max(2.3, 2.6 * 0.74)
        var checked = 0

        for style in FaceStyle.allCases {
            for shape in FaceShape.allCases {
                let body = FaceBody.of(shape, style: style)
                #expect(body.ring.count == 52, "\(style.rawValue)/\(shape.rawValue) ring count \(body.ring.count)")
                #expect(!FaceStyleTransform.hasSelfIntersection(body.ring), "\(style.rawValue)/\(shape.rawValue) self-intersects")

                for pt in body.ring {
                    #expect(pt.x >= 0 && pt.x <= 40 && pt.y >= 0 && pt.y <= 40, "\(style.rawValue)/\(shape.rawValue) outside 40x40: \(pt)")
                }
                #expect(body.bounds.minX >= 0 && body.bounds.maxX <= 40, "\(style.rawValue)/\(shape.rawValue) x bounds \(body.bounds)")
                #expect(body.bounds.minY >= 0 && body.bounds.maxY <= 40, "\(style.rawValue)/\(shape.rawValue) y bounds \(body.bounds)")

                // Eye safety zone with 1.5 margin must be contained in both the rendered path and the 52-pt ring.
                let ringPath = CGMutablePath()
                ringPath.addLines(between: body.ring)
                ringPath.closeSubpath()
                for side in [-FaceBody.eyeSpread, FaceBody.eyeSpread] {
                    let cx = body.eyes.x + side
                    let cy = body.eyes.y
                    for dx in [-(rx + margin), 0, rx + margin] {
                        for dy in [-(ry + margin), 0, ry + margin] {
                            let pt = CGPoint(x: cx + dx, y: cy + dy)
                            #expect(body.path.contains(pt), "\(style.rawValue)/\(shape.rawValue) body misses eye safety point \(pt) around (\(cx), \(cy))")
                            #expect(ringPath.contains(pt), "\(style.rawValue)/\(shape.rawValue) ring misses eye safety point \(pt) around (\(cx), \(cy))")
                        }
                    }
                }

                // Style-specific decoration contracts.
                let deco = body.styleResult.decorations
                switch style {
                case .classic:
                    #expect(deco.isEmpty)
                case .soft:
                    #expect(deco.innerStroke == .init(lineWidth: 0.8, lightnessDelta: 0.18))
                case .sharp:
                    #expect(deco.isEmpty)
                    #expect((body.styleResult.polygonVertices?.count ?? 0) <= 24)
                case .organic:
                    #expect(deco.isEmpty)
                case .celestial:
                    #expect(deco.outerHalo == .init(radiusOffset: 1.4, opacity: 0.12))
                    #expect(deco.stars.count == 8)
                    for star in deco.stars {
                        #expect(abs(star.radius - 0.35) < 1e-9)
                        #expect(star.center.x >= 0 && star.center.x <= 40 && star.center.y >= 0 && star.center.y <= 40)
                    }
                    // Deterministic across calls (no flicker).
                    let again = FaceStyleTransform.apply(.celestial, to: FaceBody.of(shape, style: .classic).ring, bounds: body.bounds, shape: shape)
                    #expect(again.decorations.stars == deco.stars)
                case .technical:
                    #expect(deco.innerStroke == .init(lineWidth: 0.6, lightnessDelta: -0.12))
                    #expect(deco.rivets.count == 4)
                    #expect(abs(deco.rivetLightnessDelta - (-0.20)) < 1e-9)
                    for rivet in deco.rivets {
                        #expect(abs(rivet.radius - 0.7) < 1e-9)
                        #expect(body.path.contains(rivet.center), "technical/\(shape.rawValue) rivet outside body: \(rivet.center)")
                    }
                }

                checked += 1
            }
        }
        #expect(checked == 108)
    }

    @Test func faceStyleMissingOrUnknownFallsBackToClassic() throws {
        #expect(FaceLook(shape: .squircle, color: .defaultViolet).style == .classic)
        #expect(FaceLook(profile: "writer").style == .classic)
        #expect(FaceLook(profile: "writer", shape: "cloud", style: nil).style == .classic)
        #expect(FaceLook(profile: "writer", shape: "cloud", style: "").style == .classic)
        #expect(FaceLook(profile: "writer", shape: "cloud", style: "unknown-style").style == .classic)
        #expect(FaceLook(profile: "writer", shape: "cloud", style: "celestial").style == .celestial)

        // Parsing from BotProfile ui_meta['hermes-bots'].
        let missingJSON = try #require(JSONValue.parse(##"{"name":"ada","ui_meta":{"hermes-bots":{"shape":"hexagon","color":"#22c55e","custom":true}}}"##))
        let bogusJSON = try #require(JSONValue.parse(#"{"name":"ada","ui_meta":{"hermes-bots":{"shape":"hexagon","faceStyle":"cyber-3d","custom":true}}}"#))
        let validJSON = try #require(JSONValue.parse(#"{"name":"ada","ui_meta":{"hermes-bots":{"shape":"hexagon","faceStyle":"technical","custom":true}}}"#))

        let missingLook = FaceLook(profile: BotProfile(json: missingJSON))
        let bogusLook = FaceLook(profile: BotProfile(json: bogusJSON))
        let validLook = FaceLook(profile: BotProfile(json: validJSON))

        #expect(missingLook.shape == .hexagon && missingLook.style == .classic)
        #expect(bogusLook.shape == .hexagon && bogusLook.style == .classic)
        #expect(validLook.shape == .hexagon && validLook.style == .technical)

        // Older Codable payloads without `style` (or with an unknown style) decode as `.classic`.
        let legacyData = Data(#"{"shape":"circle","color":{"red":0.5,"green":0.5,"blue":0.8}}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(FaceLook.self, from: legacyData)
        #expect(decodedLegacy.shape == .circle && decodedLegacy.style == .classic)

        let futureData = Data(#"{"shape":"circle","color":{"red":0.5,"green":0.5,"blue":0.8},"style":"future-v9"}"#.utf8)
        let decodedFuture = try JSONDecoder().decode(FaceLook.self, from: futureData)
        #expect(decodedFuture.shape == .circle && decodedFuture.style == .classic)
    }

    @Test func sharpCircleIsLowVertexStraightSidedPolygon() throws {
        let body = FaceBody.of(.circle, style: .sharp)
        let vertices = try #require(body.styleResult.polygonVertices)
        #expect(vertices.count <= 24)
        #expect(vertices.count == FaceStyleTransform.sharpVertexCount(for: .circle))
        #expect(body.ring.count == 52)

        // Non-collinear corners in the 52-point ring must not exceed 20, and the remaining
        // points must lie strictly collinearly on the straight edges.
        let corners = FaceStyleTransform.cornerCount(of: body.ring, tolerance: 1e-4)
        #expect(corners <= 24 && corners == vertices.count)
        let collinearCount = body.ring.count - corners
        #expect(collinearCount == 52 - vertices.count)
    }
}

/// A Bot's photo is fetched once per revision, and once more after memory pressure drops it
/// (`FacePhotoBook`, docs/bots-groups-skills.md §1).
@Suite("Bot photos")
struct FacePhotoBookTests {
    @Test func aPhotoIsFetchedOncePerRevision() {
        var book = FacePhotoBook()
        #expect(book.needsFetch("ops", revision: 3))
        let ticket = book.begin("ops", revision: 3)
        // Refreshes while it runs, even of a newer revision, start nothing.
        #expect(!book.needsFetch("ops", revision: 3))
        #expect(!book.needsFetch("ops", revision: 4))
        let finished = book.finish("ops", ticket: ticket, outcome: .photo)
        #expect(finished)
        #expect(book.state(of: "ops") == .shown(revision: 3))
        #expect(!book.needsFetch("ops", revision: 3))
        #expect(book.needsFetch("ops", revision: 4))
    }

    @Test func aDroppedPhotoIsFetchedAgainOnceWhateverAsks() {
        var book = FacePhotoBook()
        let first = book.begin("ops", revision: 3)
        book.finish("ops", ticket: first, outcome: .photo)
        // Every face that redraws after the drop asks; only the first ask fetches.
        let firstAskFetches = book.missed("ops", revision: 3)
        #expect(firstAskFetches)
        let secondAskFetches = book.missed("ops", revision: 3)
        #expect(!secondAskFetches)
        #expect(book.needsFetch("ops", revision: 3))
        let again = book.begin("ops", revision: 3)
        let askWhileFetchingFetches = book.missed("ops", revision: 3)
        #expect(!askWhileFetchingFetches)
        #expect(!book.needsFetch("ops", revision: 3))
        book.finish("ops", ticket: again, outcome: .photo)
        #expect(!book.needsFetch("ops", revision: 3))
        // A later drop is a new one, fetched again.
        let laterDropFetches = book.missed("ops", revision: 3)
        #expect(laterDropFetches)
    }

    @Test func anAskForAnOlderRevisionOrAMissingPhotoFetchesNothing() {
        var book = FacePhotoBook()
        let ticket = book.begin("ops", revision: 4)
        book.finish("ops", ticket: ticket, outcome: .photo)
        let olderRevisionFetches = book.missed("ops", revision: 3)
        #expect(!olderRevisionFetches)
        let unknownBotFetches = book.missed("ada", revision: 1)
        #expect(!unknownBotFetches)

        let none = book.begin("ada", revision: 2)
        book.finish("ada", ticket: none, outcome: .absent)
        let missingPhotoFetches = book.missed("ada", revision: 2)
        #expect(!missingPhotoFetches)
        #expect(!book.needsFetch("ada", revision: 2))
    }

    @Test func aFailedFetchIsAskedAgainAtTheNextRefreshOnly() {
        var book = FacePhotoBook()
        let ticket = book.begin("ops", revision: 3)
        book.finish("ops", ticket: ticket, outcome: .failed)
        #expect(book.state(of: "ops") == nil)
        let failedFetchRefetches = book.missed("ops", revision: 3)
        #expect(!failedFetchRefetches)
        #expect(book.needsFetch("ops", revision: 3))
    }

    @Test func aFetchFromBeforeAResetChangesNothing() {
        var book = FacePhotoBook()
        let stale = book.begin("ops", revision: 3)
        book.reset()
        let fresh = book.begin("ops", revision: 3)
        let staleFinished = book.finish("ops", ticket: stale, outcome: .failed)
        #expect(!staleFinished)
        #expect(book.state(of: "ops") == .fetching(revision: 3, ticket: fresh))
        let freshFinished = book.finish("ops", ticket: fresh, outcome: .photo)
        #expect(freshFinished)
        #expect(book.state(of: "ops") == .shown(revision: 3))
    }

    @Test func keysKeepGatewaysApartAndReadBack() {
        let a = FacePhotoBook.key(scope: "A", name: "ops", revision: 3)
        let b = FacePhotoBook.key(scope: "B", name: "ops", revision: 3)
        #expect(a != b)
        let parsed = FacePhotoBook.parse(a, scope: "A")
        #expect(parsed?.name == "ops" && parsed?.revision == 3)
        #expect(FacePhotoBook.parse(a, scope: "B") == nil)
        #expect(FacePhotoBook.parse("face://A/#3", scope: "A") == nil)
        #expect(FacePhotoBook.parse("face://A/ops", scope: "A") == nil)
        #expect(FacePhotoBook.parse("data:image/png;base64,AAAA", scope: "A") == nil)
    }
}

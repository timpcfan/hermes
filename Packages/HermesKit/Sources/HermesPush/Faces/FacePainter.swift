import SwiftUI

/// Everything about one frame beyond the pose: the eyes, and the app's squash, hop and fades.
public struct FaceFrame: Sendable {
    public var pose: FacePose
    public var eyes: FaceEyes
    /// The whole face scaled about the bottom of the body (boop, voice level).
    public var squash = CGSize(width: 1, height: 1)
    /// Face units up (the happy hop).
    public var hop: Double = 0
    /// Sleeping faces are at 45%.
    public var bodyOpacity: Double = 1
    /// Increase Contrast: a 1 pt outline when the body is too close to the background.
    public var outline: Color?
    /// Morphing from another shape: that shape and how far along (0…1).
    public var morph: (from: FaceShape, progress: Double)?

    public init(pose: FacePose, eyes: FaceEyes) {
        self.pose = pose
        self.eyes = eyes
    }

    /// The eyes a mood shows with this pose: happy and sleeping draw their strokes; the eyelids
    /// close the others smoothly; busy and listening eyes are 2.6 tall.
    public static func eyes(for mood: FaceMood, pose: FacePose) -> FaceEyes {
        switch mood {
        case .happy: return .happy
        case .sleeping: return .sleeping
        default: break
        }
        let height = (mood.isBusy || mood == .listening ? 2.6 : 2.3) * max(0, min(1, pose.lid))
        return height < 0.35 ? .closed : .open(height: height)
    }

    public init(mood: FaceMood, pose: FacePose) {
        self.init(pose: pose, eyes: Self.eyes(for: mood, pose: pose))
        if mood == .sleeping { bodyOpacity = 0.45 }
    }
}

/// Draws a Bot's face in the 40 × 40 face box (`docs/bot-faces.md` §1): a flat body fitted into the
/// box (`FaceBody`) and two eyes with a catchlight. No gradient, gloss, glow or shadow. The body
/// only moves as a whole, so its outline keeps its shape.
public enum FacePainter {
    /// The height a face of `width` points takes (1:1 square box).
    public static func height(forWidth width: CGFloat) -> CGFloat { width }

    /// The body outline, in face units: the fitted shape (with `style`), or a blend while it morphs.
    public static func body(_ shape: FaceShape, style: FaceStyle = .classic, morph: (from: FaceShape, progress: Double)? = nil) -> Path {
        if let morph, morph.progress < 1, morph.from != shape {
            let a = FaceBody.of(morph.from, style: style).points, b = FaceBody.of(shape, style: style).points
            let p = max(0, min(1, morph.progress))
            var path = Path()
            path.addLines(zip(a, b).map { CGPoint(x: $0.x + ($1.x - $0.x) * p, y: $0.y + ($1.y - $0.y) * p) })
            path.closeSubpath()
            return path
        }
        return Path(FaceBody.of(shape, style: style).path)
    }

    /// Where the eyes sit (their midpoint) and how far they may look: blended while morphing.
    static func eyeAnchor(_ shape: FaceShape, style: FaceStyle = .classic, morph: (from: FaceShape, progress: Double)?) -> (CGPoint, FaceBody.GazeRange) {
        let body = FaceBody.of(shape, style: style)
        guard let morph, morph.progress < 1, morph.from != shape else { return (body.eyes, body.gaze) }
        let from = FaceBody.of(morph.from, style: style)
        let p = max(0, min(1, morph.progress))
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * p }
        return (
            CGPoint(x: mix(from.eyes.x, body.eyes.x), y: mix(from.eyes.y, body.eyes.y)),
            FaceBody.GazeRange(left: min(from.gaze.left, body.gaze.left), right: min(from.gaze.right, body.gaze.right),
                               up: min(from.gaze.up, body.gaze.up), down: min(from.gaze.down, body.gaze.down))
        )
    }

    /// Draws `look` filling `size` (width = the face's point size, height = width).
    public static func draw(_ look: FaceLook, frame: FaceFrame, in context: inout GraphicsContext, size: CGSize) {
        let pointSize = size.width
        let scale = pointSize / 40
        context.scaleBy(x: scale, y: scale)
        let bodyInfo = FaceBody.of(look.shape, style: look.style)
        let base = bodyInfo.bounds.maxY
        // Hop up; squash and breathe about the bottom of the body; lean about it too.
        if frame.hop != 0 { context.translateBy(x: 0, y: -frame.hop) }
        let breath = frame.pose.breath
        let sx = frame.squash.width * (1 - (breath - 1) * 0.5), sy = frame.squash.height * breath
        if sx != 1 || sy != 1 {
            context.translateBy(x: 20, y: base)
            context.scaleBy(x: sx, y: sy)
            context.translateBy(x: -20, y: -base)
        }
        if frame.pose.lean != 0 {
            context.translateBy(x: 20, y: base)
            context.rotate(by: .degrees(frame.pose.lean))
            context.translateBy(x: -20, y: -base)
        }

        let isMorphing = frame.morph.map { $0.progress < 1 && $0.from != look.shape } ?? false
        // Thinking dims the body in HSL while keeping eyes and catchlights at full contrast.
        let tintedBodyColor = frame.pose.tint > 0 ? look.color.dimmed(by: frame.pose.tint) : look.color
        let bodyColor = Color(tintedBodyColor)
        let body = Self.body(look.shape, style: look.style, morph: frame.morph)
        let styleDecorations = bodyInfo.styleResult.decorations

        if let halo = styleDecorations.outerHalo {
            context.stroke(
                body,
                with: .color(bodyColor.opacity(halo.opacity * frame.bodyOpacity)),
                style: StrokeStyle(lineWidth: halo.radiusOffset * 2, lineCap: .round, lineJoin: .round)
            )
        }
        if !isMorphing, !styleDecorations.stars.isEmpty {
            let starColor = Color(tintedBodyColor.adjustingLightness(by: 0.14)).opacity(0.85 * frame.bodyOpacity)
            for star in styleDecorations.stars {
                let rect = CGRect(x: star.center.x - star.radius, y: star.center.y - star.radius, width: star.radius * 2, height: star.radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(starColor))
            }
        }
        if !isMorphing, let outer = bodyInfo.details?.outerFill {
            context.fill(Path(outer.path), with: .color(Color(outer.color).opacity(frame.bodyOpacity)))
        }

        context.fill(body, with: .color(bodyColor.opacity(frame.bodyOpacity)))

        let hasShapeInner = !isMorphing && bodyInfo.details != nil
        let hasStyleInner = styleDecorations.innerStroke != nil || (!isMorphing && !styleDecorations.rivets.isEmpty)
        if hasShapeInner || hasStyleInner {
            var clipped = context
            clipped.clip(to: body)
            if !isMorphing, let details = bodyInfo.details {
                if let stroke = details.innerStroke {
                    let ink = look.color.isDark ? stroke.darkInk : stroke.lightInk
                    clipped.stroke(
                        Path(stroke.path),
                        with: .color(Color(ink).opacity(frame.bodyOpacity)),
                        style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: stroke.lineCap, lineJoin: stroke.lineJoin)
                    )
                }
                if let fill = details.innerFill {
                    clipped.fill(Path(fill.path), with: .color(Color(fill.color).opacity(frame.bodyOpacity)))
                }
            }
            if let innerStroke = styleDecorations.innerStroke {
                let strokeColor = Color(tintedBodyColor.adjustingLightness(by: innerStroke.lightnessDelta))
                clipped.stroke(
                    body,
                    with: .color(strokeColor.opacity(frame.bodyOpacity)),
                    style: StrokeStyle(lineWidth: innerStroke.lineWidth * 2, lineCap: .round, lineJoin: .round)
                )
            }
            if !isMorphing, !styleDecorations.rivets.isEmpty {
                let rivetColor = Color(tintedBodyColor.adjustingLightness(by: styleDecorations.rivetLightnessDelta))
                for rivet in styleDecorations.rivets {
                    let rect = CGRect(x: rivet.center.x - rivet.radius, y: rivet.center.y - rivet.radius, width: rivet.radius * 2, height: rivet.radius * 2)
                    clipped.fill(Path(ellipseIn: rect), with: .color(rivetColor.opacity(frame.bodyOpacity)))
                }
            }
        }

        if let outline = frame.outline {
            context.stroke(body, with: .color(outline), lineWidth: 1 / scale)
        }

        drawEyes(look, frame: frame, in: &context, pointSize: pointSize)
    }

    static func drawEyes(_ look: FaceLook, frame: FaceFrame, in context: inout GraphicsContext, pointSize: CGFloat) {
        let eye = Color(look.color.pupil)
        let halo = look.color.needsEyeHalo ? Color(FaceInk.eyeHaloWhite) : nil
        let (anchor, range) = eyeAnchor(look.shape, style: look.style, morph: frame.morph)
        let gaze = range.clamp(x: frame.pose.gazeX, y: frame.pose.gazeY)
        let y = anchor.y + gaze.y
        let xs = [anchor.x - FaceBody.eyeSpread + gaze.x, anchor.x + FaceBody.eyeSpread + gaze.x]
        let stroke = StrokeStyle(lineWidth: 2, lineCap: .round)
        switch frame.eyes {
        case .open(let height):
            let sparkle = Color(look.color.pupilCatchlight)
            let rx = FaceBody.eyeRadius
            for x in xs {
                if let halo {
                    let pad = 0.55
                    context.fill(Path(ellipseIn: CGRect(x: x - rx - pad, y: y - height - pad,
                                                        width: (rx + pad) * 2, height: (height + pad) * 2)), with: .color(halo))
                }
                context.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - height, width: rx * 2, height: height * 2)), with: .color(eye))
                // Catchlights only where they read, and only while the eye is open enough to hold one.
                if pointSize >= 24, height > 1.4 {
                    context.fill(Path(ellipseIn: CGRect(x: x - 0.6 - 0.65, y: y - 0.7 - 0.65, width: 1.3, height: 1.3)), with: .color(sparkle))
                }
            }
        case .closed:
            var path = Path()
            for x in xs {
                path.move(to: CGPoint(x: x - 2.4, y: y))
                path.addLine(to: CGPoint(x: x + 2.4, y: y))
            }
            if let halo { context.stroke(path, with: .color(halo), style: StrokeStyle(lineWidth: 4, lineCap: .round)) }
            context.stroke(path, with: .color(eye), style: stroke)
        case .happy:
            var path = Path()
            for x in xs {
                path.move(to: CGPoint(x: x - 2.6, y: y + 1))
                path.addQuadCurve(to: CGPoint(x: x + 2.6, y: y + 1), control: CGPoint(x: x, y: y - 3.4))
            }
            if let halo { context.stroke(path, with: .color(halo), style: StrokeStyle(lineWidth: 4.2, lineCap: .round)) }
            context.stroke(path, with: .color(eye), style: stroke)
        case .sleeping:
            var path = Path()
            for x in xs {
                path.move(to: CGPoint(x: x - 2.4, y: y + 0.6))
                path.addQuadCurve(to: CGPoint(x: x + 2.4, y: y + 0.6), control: CGPoint(x: x, y: y + 2.6))
            }
            if let halo { context.stroke(path, with: .color(halo), style: StrokeStyle(lineWidth: 4, lineCap: .round)) }
            context.stroke(path, with: .color(eye.opacity(frame.bodyOpacity < 1 ? 0.9 : 1)), style: stroke)
        }
    }

    /// Increase Contrast: the outline a body needs on this background (contrast under 3:1).
    public static func contrastOutline(for color: FaceColor, on background: FaceColor, separator: Color) -> Color? {
        color.contrast(with: background) < 3 ? separator : nil
    }

    /// The surface faces mostly sit on: the window in light mode, a raised card in dark mode.
    public static func background(dark: Bool) -> FaceColor {
        dark ? FaceColor(hex: 0x1C1C1E) : .white
    }

    /// The system separator, for the Increase Contrast outline.
    public static var separator: Color {
        #if os(iOS)
        Color(uiColor: .separator)
        #elseif os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color.gray.opacity(0.5)
        #endif
    }
}

extension Color {
    /// A face colour, in sRGB.
    public init(_ face: FaceColor) {
        self.init(.sRGB, red: face.red, green: face.green, blue: face.blue)
    }

    public init(_ ink: FaceInk) {
        self.init(.sRGB, red: ink.red, green: ink.green, blue: ink.blue, opacity: ink.alpha)
    }
}

/// A still face (widgets, the Live Activity, notification avatars): one pose, no clock.
public struct StillFace: View {
    public let look: FaceLook
    public let mood: FaceMood
    public var size: CGFloat
    /// Seconds on the face clock: which moment of the mood's motion to show.
    public var time: Double

    public init(look: FaceLook, mood: FaceMood = .idle, size: CGFloat, time: Double = 0) {
        self.look = look
        self.mood = mood
        self.size = size
        self.time = time
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public var body: some View {
        let outline = contrast == .increased
            ? FacePainter.contrastOutline(for: look.color, on: FacePainter.background(dark: colorScheme == .dark), separator: FacePainter.separator)
            : nil
        Canvas { context, canvasSize in
            // A still frame: eyes open (slightly narrowed while thinking), looking ahead, body at rest.
            var pose = FacePose.of(mood, at: time).stilled
            pose.lid = mood == .sleeping ? 0 : (mood == .thinking ? 0.74 : 1)
            var frame = FaceFrame(mood: mood, pose: pose)
            frame.outline = outline
            FacePainter.draw(look, frame: frame, in: &context, size: canvasSize)
        }
        .frame(width: size, height: FacePainter.height(forWidth: size))
        .accessibilityHidden(true)
    }
}

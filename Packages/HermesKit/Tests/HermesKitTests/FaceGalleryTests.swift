import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import HermesPush

/// Renders all 18 geometric face shapes across `[idle, thinking]` into a 2× PNG collage at
/// `$TMPDIR/face-gallery.png` (160 pt cells) for visual review without UI or network.
@Suite("Face gallery")
struct FaceGalleryTests {
    private static let palette: [FaceShape: FaceColor] = [
        .circle: FaceColor.hue(210),
        .squircle: FaceColor.defaultViolet,
        .pill: FaceColor.hue(150),
        .triangle: FaceColor.hue(30),
        .hexagon: FaceColor.hue(180),
        .cloud: FaceColor.hue(330),
        .drop: FaceColor.hue(240),
        .blob: FaceColor.hue(90),
        .pebble: FaceColor.hue(0),
        .heart: FaceColor(css: "hsl(352 82% 65%)") ?? FaceColor.hue(352),
        .gem: FaceColor(css: "hsl(192 78% 50%)") ?? FaceColor.hue(192),
        .shield: FaceColor(css: "hsl(252 68% 58%)") ?? FaceColor.hue(252),
        .leaf: FaceColor(css: "hsl(132 54% 48%)") ?? FaceColor.hue(132),
        .flower: FaceColor(css: "hsl(338 66% 64%)") ?? FaceColor.hue(338),
        .star: FaceColor(css: "hsl(44 82% 60%)") ?? FaceColor.hue(44),
        .moon: FaceColor(css: "hsl(258 66% 52%)") ?? FaceColor.hue(258),
        .chip: FaceColor(css: "hsl(216 18% 42%)") ?? FaceColor.hue(216),
        .gear: FaceColor(css: "hsl(215 16% 50%)") ?? FaceColor.hue(215),
    ]

    private static let titles: [FaceShape: String] = [
        .circle: "circle · 圆",
        .squircle: "squircle · 超椭圆方",
        .pill: "pill · 胶囊",
        .triangle: "triangle · 三角",
        .hexagon: "hexagon · 六边",
        .cloud: "cloud · 云",
        .drop: "drop · 水滴",
        .blob: "blob · 三瓣团块",
        .pebble: "pebble · 鹅卵石",
        .heart: "heart · 圆角心",
        .gem: "gem · 六边宝石",
        .shield: "shield · 切角盾形",
        .leaf: "leaf · 中脉叶片",
        .flower: "flower · 六瓣花",
        .star: "star · 圆角五角星",
        .moon: "moon · 新月",
        .chip: "chip · 芯片方",
        .gear: "gear · 外齿齿轮",
    ]

    @MainActor
    @Test func renderEighteenShapesIdleAndThinkingCollage() throws {
        let shapes = FaceShape.allCases
        #expect(shapes.count == 18)

        let cellSize: CGFloat = 160
        let pairsPerRow = 3 // 3 shapes × 2 moods = 6 cells per row × 6 rows
        let rows = (shapes.count + pairsPerRow - 1) / pairsPerRow

        let collage = VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 14) {
                    ForEach(0..<pairsPerRow, id: \.self) { col in
                        let index = row * pairsPerRow + col
                        if index < shapes.count {
                            let shape = shapes[index]
                            let color = Self.palette[shape] ?? .defaultViolet
                            let look = FaceLook(shape: shape, color: color)
                            VStack(spacing: 6) {
                                Text(Self.titles[shape] ?? shape.rawValue)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(white: 0.92))
                                HStack(spacing: 8) {
                                    ForEach([FaceMood.idle, FaceMood.thinking], id: \.self) { mood in
                                        VStack(spacing: 4) {
                                            Canvas { ctx, sz in
                                                let pose = Self.galleryPose(for: mood)
                                                let frame = FaceFrame(mood: mood, pose: pose)
                                                FacePainter.draw(look, frame: frame, in: &ctx, size: sz)
                                            }
                                            .frame(width: cellSize, height: FacePainter.height(forWidth: cellSize))
                                            .background(Color(red: 0.08, green: 0.09, blue: 0.12))
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            Text(mood.rawValue)
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                .foregroundStyle(Color(white: 0.65))
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color(red: 0.12, green: 0.14, blue: 0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(Color(red: 0.06, green: 0.07, blue: 0.09))

        let renderer = ImageRenderer(content: collage)
        renderer.scale = 2
        let cgImage = try #require(renderer.cgImage, "ImageRenderer failed to produce CGImage")
        #expect(cgImage.width >= Int(cellSize * 6 * 2))
        #expect(cgImage.height >= Int(cellSize * 6 * 2))

        let tmpDir = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let outputURL = URL(fileURLWithPath: tmpDir, isDirectory: true).appendingPathComponent("face-gallery.png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil),
            "Failed to create PNG destination at \(outputURL.path)"
        )
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(FileManager.default.fileExists(atPath: outputURL.path))
    }

    /// Renders the same 18 shapes at their **real 40 pt size** (3× for inspection) so the small-size
    /// check is done by the same Core Graphics path the app draws with, not by downscaling a big one.
    @MainActor
    @Test func renderFortyPointStripForLegibility() throws {
        let shapes = FaceShape.allCases
        let side: CGFloat = 40
        let perRow = 6
        let rows = (shapes.count + perRow - 1) / perRow

        let strip = VStack(alignment: .leading, spacing: 10) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(0..<perRow, id: \.self) { col in
                        let index = row * perRow + col
                        if index < shapes.count {
                            let shape = shapes[index]
                            VStack(spacing: 3) {
                                Canvas { ctx, sz in
                                    let frame = FaceFrame(mood: .idle, pose: Self.galleryPose(for: .idle))
                                    FacePainter.draw(FaceLook(shape: shape, color: Self.palette[shape] ?? .defaultViolet), frame: frame, in: &ctx, size: sz)
                                }
                                .frame(width: side, height: FacePainter.height(forWidth: side))
                                .background(Color(red: 0.08, green: 0.09, blue: 0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Text(shape.rawValue)
                                    .font(.system(size: 6.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color(white: 0.6))
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color(red: 0.06, green: 0.07, blue: 0.09))

        let renderer = ImageRenderer(content: strip)
        renderer.scale = 4
        let cgImage = try #require(renderer.cgImage, "ImageRenderer failed to produce CGImage")

        let tmpDir = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let outputURL = URL(fileURLWithPath: tmpDir, isDirectory: true).appendingPathComponent("face-gallery-40.png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil),
            "Failed to create PNG destination at \(outputURL.path)"
        )
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Renders the full 6 styles × 18 shapes matrix into `$TMPDIR/face-style-gallery.png` (80 pt cells, 2×).
    @MainActor
    @Test func renderSixByEighteenStyleGallery() throws {
        let styles = FaceStyle.allCases
        let shapes = FaceShape.allCases
        #expect(styles.count == 6 && shapes.count == 18)

        let cellSize: CGFloat = 80
        let labelWidth: CGFloat = 112

        let matrix = VStack(alignment: .leading, spacing: 10) {
            // Column headers (18 shapes).
            HStack(spacing: 8) {
                Color.clear.frame(width: labelWidth, height: 18)
                ForEach(shapes, id: \.self) { shape in
                    Text(shape.rawValue)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(white: 0.85))
                        .frame(width: cellSize)
                }
            }
            ForEach(styles, id: \.self) { style in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(style.label)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(white: 0.95))
                        Text(style.rawValue)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color(white: 0.6))
                    }
                    .frame(width: labelWidth, alignment: .leading)

                    ForEach(shapes, id: \.self) { shape in
                        let color = Self.palette[shape] ?? .defaultViolet
                        let look = FaceLook(shape: shape, color: color, style: style)
                        Canvas { ctx, sz in
                            let frame = FaceFrame(mood: .idle, pose: Self.galleryPose(for: .idle))
                            FacePainter.draw(look, frame: frame, in: &ctx, size: sz)
                        }
                        .frame(width: cellSize, height: FacePainter.height(forWidth: cellSize))
                        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(8)
                .background(Color(red: 0.12, green: 0.14, blue: 0.18))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(16)
        .background(Color(red: 0.06, green: 0.07, blue: 0.09))

        let renderer = ImageRenderer(content: matrix)
        renderer.scale = 2
        let cgImage = try #require(renderer.cgImage, "ImageRenderer failed to produce style gallery CGImage")
        #expect(cgImage.width >= Int((labelWidth + cellSize * 18) * 2))
        #expect(cgImage.height >= Int(cellSize * 6 * 2))

        let tmpDir = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let outputURL = URL(fileURLWithPath: tmpDir, isDirectory: true).appendingPathComponent("face-style-gallery.png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil),
            "Failed to create PNG destination at \(outputURL.path)"
        )
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(FileManager.default.fileExists(atPath: outputURL.path))
    }

    /// Renders the 6 styles × 18 shapes matrix at **real 40 pt size** (4× for crisp pixel inspection)
    /// into `$TMPDIR/face-style-gallery-40.png`.
    @MainActor
    @Test func renderSixByEighteenFortyPointStyleGallery() throws {
        let styles = FaceStyle.allCases
        let shapes = FaceShape.allCases
        let side: CGFloat = 40
        let labelWidth: CGFloat = 68

        let matrix = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Color.clear.frame(width: labelWidth, height: 12)
                ForEach(shapes, id: \.self) { shape in
                    Text(shape.rawValue)
                        .font(.system(size: 6.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(white: 0.8))
                        .frame(width: side)
                }
            }
            ForEach(styles, id: \.self) { style in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(style.label)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color(white: 0.94))
                        Text(style.rawValue)
                            .font(.system(size: 6.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color(white: 0.6))
                    }
                    .frame(width: labelWidth, alignment: .leading)

                    ForEach(shapes, id: \.self) { shape in
                        let color = Self.palette[shape] ?? .defaultViolet
                        let look = FaceLook(shape: shape, color: color, style: style)
                        Canvas { ctx, sz in
                            let frame = FaceFrame(mood: .idle, pose: Self.galleryPose(for: .idle))
                            FacePainter.draw(look, frame: frame, in: &ctx, size: sz)
                        }
                        .frame(width: side, height: FacePainter.height(forWidth: side))
                        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                .padding(5)
                .background(Color(red: 0.12, green: 0.14, blue: 0.18))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(10)
        .background(Color(red: 0.06, green: 0.07, blue: 0.09))

        let renderer = ImageRenderer(content: matrix)
        renderer.scale = 4
        let cgImage = try #require(renderer.cgImage, "ImageRenderer failed to produce 40pt style gallery CGImage")

        let tmpDir = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let outputURL = URL(fileURLWithPath: tmpDir, isDirectory: true).appendingPathComponent("face-style-gallery-40.png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil),
            "Failed to create PNG destination at \(outputURL.path)"
        )
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(FileManager.default.fileExists(atPath: outputURL.path))
    }

    /// Deterministic non-blinking pose that highlights each mood's signature expression.
    private static func galleryPose(for mood: FaceMood) -> FacePose {
        switch mood {
        case .thinking:
            return FacePose(lean: 1.8, breath: 1.0, gazeX: 1.5, gazeY: -2.6, lid: 0.74, dots: (0, 0, 0), tint: 1)
        default:
            return FacePose(lean: 0, breath: 1.0, gazeX: 0, gazeY: 0, lid: 1.0, dots: (0, 0, 0), tint: 0)
        }
    }
}

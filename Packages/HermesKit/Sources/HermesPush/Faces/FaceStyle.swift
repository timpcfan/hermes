import Foundation

/// A Bot's body (`docs/bot-faces.md` §1): Hermes Bot Mode's seven flat shapes plus eleven
/// Hermes-app-exclusive geometric shapes.
public enum FaceShape: String, CaseIterable, Sendable, Codable {
    case circle, squircle, pill, triangle, hexagon, cloud, drop
    case blob, pebble, heart, gem, shield, leaf, flower, star, moon, chip, gear

    /// The seven shapes Hermes Desktop derives from a profile name, in Desktop's fixed order.
    public static let hermesDefaults: [FaceShape] = [.circle, .squircle, .pill, .triangle, .hexagon, .cloud, .drop]

    /// Hermes's `defaultShapeFor`: the shape a Bot gets from its name when none is picked.
    /// Kept strictly mod 7 over `hermesDefaults` so existing Bots keep their faces.
    public static func forName(_ name: String) -> FaceShape {
        // Hermes walks code points (`for … of`) and takes each one's first UTF-16 unit.
        let hash = name.unicodeScalars.reduce(UInt32(0)) { $0 &* 31 &+ UInt32(String($1).utf16.first ?? 0) }
        return hermesDefaults[Int(hash % UInt32(hermesDefaults.count))]
    }
}

/// A Bot face's visual style layer (`ui_meta['hermes-bots'].faceStyle`), applied on top of its
/// base `FaceShape` without altering the stored `shape` id.
public enum FaceStyle: String, CaseIterable, Sendable, Codable {
    case classic, soft, sharp, organic, celestial, technical

    public var label: String {
        switch self {
        case .classic: "经典"
        case .soft: "软萌"
        case .sharp: "硬边"
        case .organic: "有机"
        case .celestial: "星夜"
        case .technical: "工程"
        }
    }
}

/// A Bot's colour in sRGB, and the eye colours that go with it (§2).
public struct FaceColor: Hashable, Sendable, Codable {
    /// 0…1.
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The saturation and lightness of every Bot hue (Hermes `profile-color.ts`).
    public static let saturation = 0.68
    public static let lightness = 0.58

    /// `hsl(H, 68%, 58%)`.
    public static func hue(_ degrees: Double) -> FaceColor {
        FaceColor(hue: degrees, saturation: saturation, lightness: lightness)
    }

    /// The colour a Bot without a pick wears: its name's hue (`profileColor`).
    public static func forName(_ name: String) -> FaceColor {
        hue(Double(nameHash(name) % 360))
    }

    /// The default profile's violet (`PRIMARY_AVATAR_COLOR`).
    public static let defaultViolet = FaceColor(hex: 0x8B5CF6)

    /// The picker's twelve swatches, H = 0, 30 … 330.
    public static let swatches: [FaceColor] = (0..<12).map { hue(Double($0 * 30)) }

    /// Hermes's `hashString`: `h = h × 31 + code unit`, unsigned 32-bit.
    public static func nameHash(_ text: String) -> UInt32 {
        text.utf16.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) }
    }

    public init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// CSS HSL (`hsl(h s% l%)`), converted the way browsers do.
    public init(hue: Double, saturation: Double, lightness: Double) {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let a = saturation * min(lightness, 1 - lightness)
        func channel(_ n: Double) -> Double {
            let k = (n + h / 30).truncatingRemainder(dividingBy: 12)
            return lightness - a * max(-1, min(k - 3, 9 - k, 1))
        }
        self.init(red: channel(0), green: channel(8), blue: channel(4))
    }

    /// The two forms Hermes stores: `#rrggbb` and `hsl(h s% l%)` (commas allowed).
    public init?(css text: String) {
        let value = text.trimmingCharacters(in: .whitespaces).lowercased()
        if value.hasPrefix("#") {
            var digits = String(value.dropFirst())
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            guard digits.count == 6, let rgb = UInt32(digits, radix: 16) else { return nil }
            self.init(hex: rgb)
            return
        }
        if value.hasPrefix("hsl") {
            let numbers = value.drop { $0 != "(" }.dropFirst()
                .split(whereSeparator: { " ,%/)".contains($0) }).compactMap { Double($0.replacingOccurrences(of: "deg", with: "")) }
            guard numbers.count >= 3 else { return nil }
            self.init(hue: numbers[0], saturation: numbers[1] / 100, lightness: numbers[2] / 100)
            return
        }
        return nil
    }

    /// CSS HSL `(hue 0…360, saturation 0…1, lightness 0…1)` from double-precision sRGB.
    public var hsl: (hue: Double, saturation: Double, lightness: Double) {
        let hi = max(red, green, blue)
        let lo = min(red, green, blue)
        let lightness = (hi + lo) / 2
        guard hi != lo else { return (0, 0, lightness) }
        let delta = hi - lo
        let saturation = lightness > 0.5 ? delta / (2 - hi - lo) : delta / (hi + lo)
        let sector: Double
        if hi == red {
            sector = (green - blue) / delta + (green < blue ? 6 : 0)
        } else if hi == green {
            sector = (blue - red) / delta + 2
        } else {
            sector = (red - green) / delta + 4
        }
        return (sector * 60, saturation, lightness)
    }

    /// Thinking dim: lowers saturation by 8% and lightness by 5% at `amount = 1`, keeping the body
    /// readable without touching eye contrast.
    public func dimmed(by amount: Double) -> FaceColor {
        let t = max(0, min(1, amount))
        guard t > 0 else { return self }
        let (h, s, l) = hsl
        return FaceColor(hue: h, saturation: s * (1 - 0.08 * t), lightness: l * (1 - 0.05 * t))
    }

    /// Shifts HSL lightness by `delta` (e.g. `+0.18` for L+18%, `-0.12` for L-12%), clamped to 0…1.
    public func adjustingLightness(by delta: Double) -> FaceColor {
        let (h, s, l) = hsl
        return FaceColor(hue: h, saturation: s, lightness: max(0, min(1, l + delta)))
    }

    /// 0.2126 R + 0.7152 G + 0.0722 B on 0–255 (Hermes `isDarkColor`).
    public var luminance: Double { (0.2126 * red + 0.7152 * green + 0.0722 * blue) * 255 }

    /// Below 110 the eyes turn cream (red, violet and blue among the swatches).
    public var isDark: Bool { luminance < 110 }

    /// WCAG relative luminance, for the Increase Contrast outline.
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Contrast ratio against another colour.
    public func contrast(with other: FaceColor) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public static let white = FaceColor(red: 1, green: 1, blue: 1)
    public static let black = FaceColor(red: 0, green: 0, blue: 0)
}

/// One RGBA colour of a face's parts.
public struct FaceInk: Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `faces.eye-on-dark`: cream, `rgba(232, 220, 195, 0.95)`.
    public static let eyeOnDark = FaceInk(232 / 255, 220 / 255, 195 / 255, 0.95)
    /// `faces.eye-on-light`: `rgba(0, 0, 0, 0.85)`.
    public static let eyeOnLight = FaceInk(0, 0, 0, 0.85)
    /// `faces.sparkle-on-dark`: `rgba(0, 0, 0, 0.6)`.
    public static let sparkleOnDark = FaceInk(0, 0, 0, 0.6)
    /// `faces.sparkle-on-light`: `rgba(255, 255, 255, 0.85)`.
    public static let sparkleOnLight = FaceInk(1, 1, 1, 0.85)

    /// The pupil every drawn face wears, on every body colour: `rgba(8, 10, 14, 0.92)`.
    public static let pupil = FaceInk(8 / 255, 10 / 255, 14 / 255, 0.92)
    /// The catchlight on that pupil: `rgba(255, 255, 255, 0.95)`.
    public static let catchlightWhite = FaceInk(1, 1, 1, 0.95)
    /// A white ring under the eyes, only where the body is too dark for a black pupil to read:
    /// `rgba(255, 255, 255, 0.34)`.
    public static let eyeHaloWhite = FaceInk(1, 1, 1, 0.34)
}

extension FaceColor {
    /// The eyes, and the closed and happy strokes: one dark pupil on every body — the face keeps
    /// its expression instead of swapping inks. `eye`/`catchlight` stay for the monogram, which
    /// needs contrast against the square rather than a pupil.
    public var eye: FaceInk { isDark ? .eyeOnDark : .eyeOnLight }
    /// The catchlight follows the pupil: a dark one on cream eyes, a white one on dark eyes.
    public var catchlight: FaceInk { isDark ? .sparkleOnDark : .sparkleOnLight }

    /// The drawn face's pupil, the same ink on every colour.
    public var pupil: FaceInk { .pupil }
    /// The catchlight on that pupil, the same white on every colour.
    public var pupilCatchlight: FaceInk { .catchlightWhite }

    /// A black pupil reads down to about 2.6:1 against its body. Under that (the deep greens and
    /// blues, near-black), the eyes get a white ring so they don't disappear.
    public var needsEyeHalo: Bool { contrast(with: .black) < 2.6 }
}

/// How a Bot looks (Hermes `botAppearance`): its shape, colour and style.
public struct FaceLook: Hashable, Sendable, Codable {
    public var shape: FaceShape
    public var color: FaceColor
    public var style: FaceStyle

    public init(shape: FaceShape, color: FaceColor, style: FaceStyle = .classic) {
        self.shape = shape
        self.color = color
        self.style = style
    }

    /// Hermes's rules: a stored pick wins; otherwise the shape and hue come from the name. The
    /// default profile wears the violet squircle unless the person customised it. Missing or
    /// unrecognised `style` always falls back to `.classic`.
    public init(profile: String, shape storedShape: String? = nil, color storedColor: String? = nil, style storedStyle: String? = nil, customized: Bool = false) {
        let name = profile.trimmingCharacters(in: .whitespaces)
        let style = storedStyle.flatMap { FaceStyle(rawValue: $0) } ?? .classic
        if name.lowercased() == "default" && !customized {
            self.init(shape: .squircle, color: .defaultViolet, style: style)
            return
        }
        let shape = storedShape.flatMap { FaceShape(rawValue: $0) } ?? FaceShape.forName(name)
        let color = storedColor.flatMap(FaceColor.init(css:)) ?? (name.isEmpty ? .defaultViolet : .forName(name))
        self.init(shape: shape, color: color, style: style)
    }

    enum CodingKeys: String, CodingKey {
        case shape, color, style
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = try c.decode(FaceShape.self, forKey: .shape)
        color = try c.decode(FaceColor.self, forKey: .color)
        if let raw = try c.decodeIfPresent(String.self, forKey: .style) {
            style = FaceStyle(rawValue: raw) ?? .classic
        } else {
            style = .classic
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(shape, forKey: .shape)
        try c.encode(color, forKey: .color)
        try c.encode(style, forKey: .style)
    }
}

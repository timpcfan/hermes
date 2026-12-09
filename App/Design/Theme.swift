import SwiftUI

/// Hermes' visual language: a monochrome canvas where content, not chrome, carries the colour.
nonisolated enum Theme {
    // MARK: Colours
    //
    // The values come from the Elyx design tokens (Palette.swift, generated). These are the
    // names the views use.

    /// The app canvas: pure white in Light Mode; on macOS Dark Mode a comfortable dark paper
    /// (`#18181B`) that completes the monotonic Rail → Sidebar → Canvas ladder, while iOS keeps
    /// pure OLED black (`Palette.canvas`).
    #if os(macOS)
    static let canvas = Color(
        light: Color(.sRGB, red: 1, green: 1, blue: 1),
        dark: Color(.sRGB, red: 0.0941, green: 0.0941, blue: 0.1059),
        increasedContrastLight: Color(.sRGB, red: 1, green: 1, blue: 1),
        increasedContrastDark: Color(.sRGB, red: 0.0784, green: 0.0784, blue: 0.0902)
    )
    #else
    static let canvas = Palette.canvas
    #endif
    /// The leftmost Profile Rail: a subtle step deeper than the chat sidebar so the three columns
    /// (rail, sidebar, canvas) step monotonically (`#EFEFF2 → #F7F7F8 → #FFFFFF` light,
    /// `#0C0C0E → #121215 → #18181B` macOS dark) with only a hairline between them.
    static let rail = Color(
        light: Color(.sRGB, red: 0.9373, green: 0.9373, blue: 0.949),
        dark: Color(.sRGB, red: 0.0471, green: 0.0471, blue: 0.0549),
        increasedContrastLight: Color(.sRGB, red: 0.902, green: 0.902, blue: 0.9216),
        increasedContrastDark: Color(.sRGB, red: 0.0353, green: 0.0353, blue: 0.0431)
    )
    /// The sidebar's background, a half-step off the canvas and a half-step lighter than the rail.
    static let sidebar = Color(
        light: Color(.sRGB, red: 0.9686, green: 0.9686, blue: 0.9725),
        dark: Color(.sRGB, red: 0.0706, green: 0.0706, blue: 0.0824),
        increasedContrastLight: Color(.sRGB, red: 0.949, green: 0.949, blue: 0.9608),
        increasedContrastDark: Color(.sRGB, red: 0.0627, green: 0.0627, blue: 0.0745)
    )
    /// User bubbles, code blocks, chips, cards in the transcript. On macOS Dark Mode lifted one
    /// step above the `#18181B` canvas so bubbles and code cards stay clearly separated.
    #if os(macOS)
    static let surface = Color(
        light: Color(.sRGB, red: 0.9451, green: 0.9451, blue: 0.9451),
        dark: Color(.sRGB, red: 0.1373, green: 0.1373, blue: 0.1529),
        increasedContrastLight: Color(.sRGB, red: 0.902, green: 0.902, blue: 0.902),
        increasedContrastDark: Color(.sRGB, red: 0.1608, green: 0.1608, blue: 0.1804)
    )
    /// Pressed rows and nested surfaces.
    static let surfaceRaised = Color(
        light: Color(.sRGB, red: 0.9059, green: 0.9059, blue: 0.9059),
        dark: Color(.sRGB, red: 0.1725, green: 0.1725, blue: 0.1922),
        increasedContrastLight: Color(.sRGB, red: 0.851, green: 0.851, blue: 0.851),
        increasedContrastDark: Color(.sRGB, red: 0.2078, green: 0.2078, blue: 0.2314)
    )
    #else
    static let surface = Palette.surface
    /// Pressed rows and nested surfaces.
    static let surfaceRaised = Palette.surfaceRaised
    #endif
    /// A selected sidebar row: a quiet wash that reads on the vibrant Mac and iPad sidebars (the
    /// design's surface-raised over the sidebar). Increase Contrast deepens it, but in Dark Mode
    /// only so far that a status line in the row (warning orange) keeps 4.5:1 on the Mac's
    /// vibrant sidebar.
    static let rowSelected = Color(
        light: .black.opacity(0.075), dark: .white.opacity(0.11),
        increasedContrastLight: .black.opacity(0.16), increasedContrastDark: .white.opacity(0.15)
    )
    /// A sidebar row under the pointer.
    static let rowHover = Color(
        light: .black.opacity(0.035),
        dark: .white.opacity(0.05),
        increasedContrastLight: .black.opacity(0.08),
        increasedContrastDark: .white.opacity(0.09)
    )
    /// Opaque composite of `rowHover` over `sidebar`, used for zero-reflow fade masks behind
    /// hovered row actions.
    static let rowHoverOpaque = Color(
        light: Color(.sRGB, red: 0.9347, green: 0.9347, blue: 0.9385),
        dark: Color(.sRGB, red: 0.1171, green: 0.1171, blue: 0.1283),
        increasedContrastLight: Color(.sRGB, red: 0.8731, green: 0.8731, blue: 0.8839),
        increasedContrastDark: Color(.sRGB, red: 0.1471, green: 0.1471, blue: 0.1578)
    )
    /// Opaque composite of `rowSelected` over `sidebar`, used for zero-reflow fade masks behind
    /// hovered actions on a selected row.
    static let rowSelectedOpaque = Color(
        light: Color(.sRGB, red: 0.896, green: 0.896, blue: 0.8996),
        dark: Color(.sRGB, red: 0.1728, green: 0.1728, blue: 0.1833),
        increasedContrastLight: Color(.sRGB, red: 0.7972, green: 0.7972, blue: 0.8071),
        increasedContrastDark: Color(.sRGB, red: 0.2033, green: 0.2033, blue: 0.2133)
    )
    /// Quiet capsule surface for floating hover actions (`Settle`, `Un-settle`, `Un-snooze`).
    static let hoverPillFill = Color(
        light: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.92),
        dark: Color(.sRGB, red: 0.1451, green: 0.1451, blue: 0.1647),
        increasedContrastLight: Color(.sRGB, red: 1, green: 1, blue: 1),
        increasedContrastDark: Color(.sRGB, red: 0.1804, green: 0.1804, blue: 0.2039)
    )
    /// Hovered state for floating row action capsules: lifts cleanly in Dark Mode (`#2E2E35`) and
    /// steps ≥8 levels in Light Mode so pointer feedback never collapses into a darker cavity.
    static let hoverPillFillHover = Color(
        light: Color(.sRGB, red: 0.9412, green: 0.9412, blue: 0.9529),
        dark: Color(.sRGB, red: 0.1804, green: 0.1804, blue: 0.2078),
        increasedContrastLight: Color(.sRGB, red: 0.898, green: 0.898, blue: 0.9176),
        increasedContrastDark: Color(.sRGB, red: 0.2275, green: 0.2275, blue: 0.2588)
    )
    /// Unfocused sidebar search field: a light paper lift clearly separated from `rowSelected`.
    static let searchFieldFill = Color(
        light: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.75),
        dark: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.06),
        increasedContrastLight: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.92),
        increasedContrastDark: Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.1)
    )
    /// Focused or non-empty sidebar search field: pure white in Light Mode, lifted `#1D1D22` in
    /// Dark Mode so focus elevates instead of sinking toward `Theme.canvas`.
    static let searchFieldFillFocused = Color(
        light: Color(.sRGB, red: 1, green: 1, blue: 1),
        dark: Color(.sRGB, red: 0.1137, green: 0.1137, blue: 0.1333),
        increasedContrastLight: Color(.sRGB, red: 1, green: 1, blue: 1),
        increasedContrastDark: Color(.sRGB, red: 0.1373, green: 0.1373, blue: 0.1608)
    )
    /// Hovered fill for the pinned Bot main chat card in the sidebar.
    static let botCardHoverFill = Color(
        light: Color(.sRGB, red: 0.9725, green: 0.9725, blue: 0.9804),
        dark: Color(.sRGB, red: 0.1216, green: 0.1216, blue: 0.1412),
        increasedContrastLight: Color(.sRGB, red: 0.949, green: 0.949, blue: 0.9608),
        increasedContrastDark: Color(.sRGB, red: 0.1412, green: 0.1412, blue: 0.1647)
    )
    /// Monochrome selected fill for the pinned Bot main chat card in the sidebar.
    static let botCardSelectedFill = Color(
        light: Color(.sRGB, red: 0.9333, green: 0.9333, blue: 0.949),
        dark: Color(.sRGB, red: 0.1412, green: 0.1412, blue: 0.1647),
        increasedContrastLight: Color(.sRGB, red: 0.8902, green: 0.8902, blue: 0.9098),
        increasedContrastDark: Color(.sRGB, red: 0.1725, green: 0.1725, blue: 0.2)
    )
    /// A row's swipe actions. The system draws their symbols white on the tint in both modes, so
    /// ink (white in Dark Mode) hid Read's envelope: the main action is ink in Light Mode and a
    /// raised grey in Dark Mode, the others a quieter grey; white clears 4.5:1 on all of them.
    static let swipeAction = Color(
        light: Color(.sRGB, red: 0.0588, green: 0.0588, blue: 0.0588), dark: Color(.sRGB, red: 0.388, green: 0.388, blue: 0.4),
        increasedContrastLight: .black, increasedContrastDark: Color(.sRGB, red: 0.333, green: 0.333, blue: 0.345)
    )
    static let swipeActionQuiet = Color(
        light: Color(.sRGB, red: 0.431, green: 0.431, blue: 0.451), dark: Color(.sRGB, red: 0.227, green: 0.227, blue: 0.235),
        increasedContrastLight: Color(.sRGB, red: 0.333, green: 0.333, blue: 0.345), increasedContrastDark: Color(.sRGB, red: 0.18, green: 0.18, blue: 0.188)
    )
    static let hairline = Palette.hairline
    static let separator = Palette.separator
    /// Softened list row divider: quiet enough to sit beside rounded row selection without fighting it.
    static let rowSeparator = Color(
        light: .black.opacity(0.055), dark: .white.opacity(0.06),
        increasedContrastLight: .black.opacity(0.24), increasedContrastDark: .white.opacity(0.24)
    )
    /// Softened region divider: a subtle step above the row separator.
    static let sectionSeparator = Color(
        light: .black.opacity(0.16), dark: .white.opacity(0.17),
        increasedContrastLight: .black.opacity(0.32), increasedContrastDark: .white.opacity(0.32)
    )
    static let primaryText = Palette.textPrimary
    // Both greys clear WCAG AA (4.5:1) on every surface, light and dark, and keep their order:
    // secondary stronger than tertiary.
    static let secondaryText = Palette.textSecondary
    static let tertiaryText = Palette.textTertiary
    /// Quiet metadata on sidebar rows and region headers (model, source, relative time): softer
    /// than `tertiaryText` at normal contrast so titles lead, keeping full contrast under Increase
    /// Contrast.
    static let mutedMetaText = Color(
        light: Color(.sRGB, red: 0.3294, green: 0.3294, blue: 0.3294, opacity: 0.68),
        dark: Color(.sRGB, red: 0.6784, green: 0.6784, blue: 0.6784, opacity: 0.68),
        increasedContrastLight: Color(.sRGB, red: 0.2588, green: 0.2588, blue: 0.2588),
        increasedContrastDark: Color(.sRGB, red: 0.749, green: 0.749, blue: 0.749)
    )
    /// Placeholders and disabled glyphs.
    static let placeholderText = Palette.textPlaceholder
    /// The monochrome action colour: the one primary action in a group. Not the app's accent;
    /// links and selection stay system blue.
    static let ink = Palette.ink
    static let inkForeground = Palette.onInk
    static let inkForegroundSecondary = Palette.onInkSecondary
    static let success = Palette.success
    /// A chat Hermes is working on: blue, so it reads as in-progress rather than finished
    /// (`docs/inbox.md` §2). The same blue as links, which already clears 4.5:1 on both themes.
    static let working = Palette.link
    /// A switch that's on: the system green, brighter than `success`, which is for text.
    static let switchOn = Palette.switchOn
    static let warning = Palette.warning
    static let danger = Palette.danger
    static let link = Palette.link
    static let controlFill = Palette.controlFill
    static let groupedBackground = Palette.groupedBackground
    static let groupedCell = Palette.groupedCell
    static let sheetBackground = Palette.sheetBackground
    static let sheetCell = Palette.sheetCell
    static let scrim = Palette.scrim
    static let shadow = Palette.shadow
    static let thinkingShimmer = Palette.thinkingShimmer
    static let mediaDim = Palette.mediaDim
    static let successTint = Palette.successTint
    static let successHalo = Palette.successHalo
    static let warningTint = Palette.warningTint
    static let warningHalo = Palette.warningHalo
    static let dangerTint = Palette.dangerTint
    static let dangerWash = Palette.dangerWash
    static let dangerBorder = Palette.dangerBorder
    static let dangerHalo = Palette.dangerHalo
    /// Worth knowing, nothing to do: widgets' `info` state (`docs/widgets.md` §9).
    static let info = Palette.info
    static let infoTint = Palette.infoTint
    static let infoHalo = Palette.infoHalo
    /// "Active now" on Bots.
    static let active = Palette.Faces.active

    // MARK: Code syntax tints (Xcode's themes; 4.5:1 on code blocks, 7:1 with Increase Contrast)

    enum Syntax {
        static let plain = Palette.Syntax.plain
        static let keyword = Palette.Syntax.keyword
        static let type = Palette.Syntax.type
        static let string = Palette.Syntax.string
        static let number = Palette.Syntax.number
        static let comment = Palette.Syntax.comment
        static let function = Palette.Syntax.function
        static let property = Palette.Syntax.function
        static let meta = Palette.Syntax.meta
        static let inserted = Palette.Syntax.inserted
        static let deleted = Palette.Syntax.deleted
    }

    // MARK: Typography

    /// Reading sizes for transcripts. macOS has no Dynamic Type and a 13 pt body,
    /// which is too small for long-form chat, so it gets its own scale.
    enum Typography {
        #if os(macOS)
        static let message = Font.system(size: 15)
        static let compactMessage = Font.system(size: 13)
        static let messageLineSpacing: CGFloat = 4
        static let code = Font.system(size: 12.5, design: .monospaced)
        static let inlineCode = Font.system(size: 13, design: .monospaced)
        static let caption = Font.system(size: 12)
        static func heading(_ level: Int) -> Font {
            switch level {
            case 1: .system(size: 22, weight: .bold)
            case 2: .system(size: 19, weight: .semibold)
            case 3: .system(size: 16.5, weight: .semibold)
            default: .system(size: 15, weight: .semibold)
            }
        }
        #else
        static let message = Font.body
        static let compactMessage = Font.subheadline
        static let messageLineSpacing: CGFloat = 3
        static let code = Font.system(.footnote, design: .monospaced)
        static let inlineCode = Font.system(.subheadline, design: .monospaced)
        static let caption = Font.caption
        static func heading(_ level: Int) -> Font {
            switch level {
            case 1: .title2.bold()
            case 2: .title3.weight(.semibold)
            case 3: .headline
            default: .subheadline.weight(.semibold)
            }
        }
        #endif
    }

    // MARK: Metrics

    enum Radius {
        static let bubble: CGFloat = 22
        static let composer: CGFloat = 28
        static let card: CGFloat = 18
        static let code: CGFloat = 14
        static let row: CGFloat = 12
    }

    /// Comfortable reading width for transcripts on wide screens.
    static let readableWidth: CGFloat = 760

    // MARK: Motion

    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let snappy = Animation.spring(response: 0.26, dampingFraction: 0.9)
    static let gentle = Animation.easeInOut(duration: 0.24)
    /// A request or approval card rising out of the composer, or sinking back into it.
    static let cardMotion = Animation.spring(duration: 0.42, bounce: 0.16)
}

// MARK: - Dynamic colours

nonisolated extension Color {
    /// A colour that resolves differently in light and dark appearances.
    ///
    /// The provider must not be main-actor isolated: SwiftUI resolves colours on its
    /// render thread too.
    /// With Increase Contrast on, the `increasedContrast…` colours are used when given.
    init(light: Color, dark: Color, increasedContrastLight: Color? = nil, increasedContrastDark: Color? = nil) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { @Sendable appearance in
            let match = appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let isHigh = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
            let color = isHigh ? (isDark ? increasedContrastDark ?? dark : increasedContrastLight ?? light) : (isDark ? dark : light)
            return NSColor(color)
        })
        #else
        self.init(uiColor: UIColor { @Sendable traits in
            let isDark = traits.userInterfaceStyle == .dark
            let color = traits.accessibilityContrast == .high
                ? (isDark ? increasedContrastDark ?? dark : increasedContrastLight ?? light)
                : (isDark ? dark : light)
            return UIColor(color)
        })
        #endif
    }
}

// MARK: - Bot accents

/// The small palette a bot's avatar can wear. Everything else stays monochrome.
nonisolated enum BotAccent: String, CaseIterable, Codable, Sendable, Identifiable {
    case graphite, gold, ember, rose, violet, ocean, mint, lime

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .graphite: Palette.Accents.graphite
        case .gold: Palette.Accents.gold
        case .ember: Palette.Accents.ember
        case .rose: Palette.Accents.rose
        case .violet: Palette.Accents.violet
        case .ocean: Palette.Accents.ocean
        case .mint: Palette.Accents.mint
        case .lime: Palette.Accents.lime
        }
    }

    /// The bottom stop of the avatar's gradient.
    var deep: Color {
        switch self {
        case .graphite: Palette.Accents.graphiteDeep
        case .gold: Palette.Accents.goldDeep
        case .ember: Palette.Accents.emberDeep
        case .rose: Palette.Accents.roseDeep
        case .violet: Palette.Accents.violetDeep
        case .ocean: Palette.Accents.oceanDeep
        case .mint: Palette.Accents.mintDeep
        case .lime: Palette.Accents.limeDeep
        }
    }

    var name: String { rawValue.capitalized }
}

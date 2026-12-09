import HermesKit
import HermesPush
import SwiftUI

/// OpenBot-style bouncing three-color working dots pill, anchored at the bottom-right corner of
/// `ProfileAvatarView`. Completely orthogonal to the top-right corner badge so both can show at once.
struct ProfileWorkingDots: View {
    enum Style {
        /// Mac / iPad vertical profile rail (4.5 pt dots, 13 pt pill height).
        case rail
        /// iPhone horizontal profile strip (5 pt dots, 14 pt pill height).
        case strip

        var dotSize: CGFloat {
            switch self {
            case .rail: 4.5
            case .strip: 5
            }
        }

        var pillHeight: CGFloat {
            switch self {
            case .rail: 13
            case .strip: 14
            }
        }

        var horizontalPadding: CGFloat {
            switch self {
            case .rail: 3.5
            case .strip: 4
            }
        }

        var pillWidth: CGFloat {
            3 * dotSize + 2 * 2.5 + 2 * horizontalPadding
        }
    }

    var style: Style = .rail
    var isBackgroundOnly = false
    var isOffline = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pausesDecorativeMotion) private var motionPaused

    private static let dotColors: [Color] = [
        Color(.sRGB, red: 0.7804, green: 0.5804, blue: 0.8745), // #C794DF
        Color(.sRGB, red: 0.4078, green: 0.7882, blue: 0.6353), // #68C9A2
        Color(.sRGB, red: 0.9333, green: 0.3059, blue: 0.5137), // #EE4E83
    ]

    private var isFrozen: Bool {
        reduceMotion || motionPaused || isOffline || PowerState.shared.isLowPower
    }

    private var period: Double {
        isBackgroundOnly ? 2.2 : 1.15
    }

    private var baseOpacity: Double {
        isBackgroundOnly ? 0.65 : 1.0
    }

    var body: some View {
        Group {
            if isFrozen {
                dotsRow(time: nil)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    dotsRow(time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .padding(.horizontal, style.horizontalPadding)
        .frame(height: style.pillHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dotsRow(time: Double?) -> some View {
        HStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { index in
                let lift = dotLift(index: index, time: time)
                Circle()
                    .fill(Self.dotColors[index])
                    .frame(width: style.dotSize, height: style.dotSize)
                    .opacity(baseOpacity * (0.72 + 0.28 * lift))
                    .offset(y: -3.0 * lift)
            }
        }
    }

    /// 0...1 vertical bounce curve mirroring v4 `@keyframes dotBounce` (0–60% wave, 60–100% rest).
    private func dotLift(index: Int, time: Double?) -> Double {
        guard let time else { return 0 }
        let stagger = Double(index) * 0.16
        let phase = (time - stagger).truncatingRemainder(dividingBy: period)
        let normalized = (phase < 0 ? phase + period : phase) / period
        guard normalized < 0.6 else { return 0 }
        return sin((normalized / 0.6) * .pi)
    }
}

/// Unified Profile avatar atom with the v4 dual-corner status system:
/// - Top-right (at most 1): orange `!` + soft pulse halo (Needs You) > red `×` (Failed) > green
///   pure numeric pill (Unread, never a checkmark) > gray pure numeric pill (Muted Unread).
/// - Bottom-right (orthogonal, can coexist with top-right): `ProfileWorkingDots`.
/// - Offline: sleeping `BotFace` + 0.52 opacity on photo/monogram fallbacks; animations frozen.
struct ProfileAvatarView: View {
    let profile: String
    let workspace: BotWorkspace
    let state: ProfileAvatarState
    var size: CGFloat = 32
    var dotsStyle: ProfileWorkingDots.Style = .rail
    /// Optional selection ring (used on iPhone's horizontal strip; Mac/iPad rail uses its left bar).
    var showsSelectionRing = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pausesDecorativeMotion) private var motionPaused

    private static let cutoutRing: CGFloat = 1.5
    private static let cornerOffset = CGSize(width: 5, height: -5)
    private static let workOffset = CGSize(width: 5, height: 2)

    private var appearance: BotAppearance? {
        guard let roster = workspace.roster, let bot = roster.bot(named: profile) else { return nil }
        return roster.appearance(for: bot)
    }

    var body: some View {
        ZStack {
            // Punched avatar layer: `.destinationOut` carves a 1.5 pt transparent halo for both
            // badges so any underlying surface (rail, hovered, selected, light/dark) shows through
            // cleanly with zero mismatched cutout color.
            ZStack {
                avatarBase
                    .overlay {
                        if showsSelectionRing {
                            RoundedRectangle(cornerRadius: size * 0.28 + 3, style: .continuous)
                                .strokeBorder(Theme.link, lineWidth: 2)
                                .padding(-3.5)
                        }
                    }
            }
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                cornerBadgeCutout
                    .blendMode(.destinationOut)
            }
            .overlay(alignment: .bottomTrailing) {
                workBadgeCutout
                    .blendMode(.destinationOut)
            }
            .compositingGroup()

            Color.clear
                .frame(width: size, height: size)
                .overlay(alignment: .topTrailing) {
                    cornerBadge
                }
                .overlay(alignment: .bottomTrailing) {
                    workBadge
                }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var avatarBase: some View {
        if let appearance {
            let hasPhoto = appearance.imageURL.map(FaceImageCache.canDraw) == true
            BotFace(
                appearance: appearance,
                size: size,
                mood: state.isOffline ? .sleeping : .idle,
                needsYou: false,
                dots: false
            )
            // Drawn sleeping faces already dim their body inside `BotFace`; photo faces need the
            // matching 0.52 dimming explicitly when offline.
            .opacity(state.isOffline && hasPhoto ? 0.52 : 1)
        } else {
            monogram
                .opacity(state.isOffline ? 0.52 : 1)
        }
    }

    private var monogram: some View {
        let color = ProfileMonogram.color(for: profile)
        return RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color(color))
            .frame(width: size, height: size)
            .overlay {
                Text(ProfileMonogram.initial(profile))
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(Color(color.eye))
            }
            .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 1)
    }

    @ViewBuilder
    private var cornerBadgeCutout: some View {
        switch state.corner {
        case .none:
            EmptyView()
        case .needsYou, .failed:
            Circle()
                .fill(.black)
                .frame(width: 16 + Self.cutoutRing * 2, height: 16 + Self.cutoutRing * 2)
                .offset(Self.cornerOffset)
        case .unread, .mutedUnread:
            if let text = state.unreadText {
                Text(text)
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.clear)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .padding(Self.cutoutRing)
                    .background(.black, in: Capsule())
                    .offset(Self.cornerOffset)
            }
        }
    }

    @ViewBuilder
    private var workBadgeCutout: some View {
        switch state.work {
        case .idle:
            EmptyView()
        case .working, .backgroundOnly:
            Capsule()
                .fill(.black)
                .frame(
                    width: dotsStyle.pillWidth + Self.cutoutRing * 2,
                    height: dotsStyle.pillHeight + Self.cutoutRing * 2
                )
                .offset(Self.workOffset)
        }
    }

    @ViewBuilder
    private var cornerBadge: some View {
        switch state.corner {
        case .none:
            EmptyView()
        case .needsYou:
            ZStack {
                NeedsYouPulseHalo(isFrozen: reduceMotion || motionPaused || state.isOffline || PowerState.shared.isLowPower)
                Text(verbatim: "!")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Theme.warning, in: Circle())
                    .shadow(color: Color.black.opacity(0.06), radius: 1, y: 0.5)
            }
            .offset(Self.cornerOffset)
        case .failed:
            Image(systemName: "xmark")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Theme.danger, in: Circle())
                .shadow(color: Color.black.opacity(0.06), radius: 1, y: 0.5)
                .offset(Self.cornerOffset)
        case .unread:
            if let text = state.unreadText {
                numericBadge(text: text, fill: Theme.success, foreground: .white)
            }
        case .mutedUnread:
            if let text = state.unreadText {
                numericBadge(text: text, fill: Theme.surfaceRaised, foreground: Theme.secondaryText)
            }
        }
    }

    private func numericBadge(text: String, fill: Color, foreground: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 15, minHeight: 15)
            .background(fill, in: Capsule())
            .shadow(color: Color.black.opacity(0.06), radius: 1, y: 0.5)
            .offset(Self.cornerOffset)
    }

    @ViewBuilder
    private var workBadge: some View {
        switch state.work {
        case .idle:
            EmptyView()
        case .working:
            ProfileWorkingDots(style: dotsStyle, isBackgroundOnly: false, isOffline: state.isOffline)
                .offset(Self.workOffset)
        case .backgroundOnly:
            ProfileWorkingDots(style: dotsStyle, isBackgroundOnly: true, isOffline: state.isOffline)
                .offset(Self.workOffset)
        }
    }
}

private struct NeedsYouPulseHalo: View {
    let isFrozen: Bool
    @State private var pulsing = false

    var body: some View {
        if !isFrozen {
            Circle()
                .fill(Theme.warning)
                .frame(width: 20, height: 20)
                .scaleEffect(pulsing ? 1.18 : 1.0)
                .opacity(pulsing ? 0.12 : 0.55)
                .animation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: pulsing)
                .onAppear { pulsing = true }
                .allowsHitTesting(false)
        }
    }
}

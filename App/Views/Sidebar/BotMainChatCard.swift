import HermesKit
import SwiftUI

/// Floating rounded card pinned as row 1 of the current profile's list when `showsBotMainChat` is
/// on and the profile has a Bot in the roster. Visually distinct from regular 2-line task threads
/// and intentionally does not offer Settle.
struct BotMainChatCard: View {
    enum Style {
        /// Mac / iPad sidebar card (`Theme.canvas` fill, `r=10`, 34 pt avatar).
        case sidebar
        /// iPhone card (`Theme.surface` fill, `r=14`, 40 pt avatar).
        case ios

        var avatarSize: CGFloat {
            switch self {
            case .sidebar: 34
            case .ios: 40
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .sidebar: 10
            case .ios: 14
            }
        }
    }

    let bot: BotProfile
    let roster: BotRoster
    let workspace: BotWorkspace
    var style: Style = .sidebar
    var onError: (HermesError) -> Void = { _ in }

    @Environment(\.sidebarShowsSelection) private var showsSelection
    @Environment(SidebarHoverModel.self) private var hoverModel: SidebarHoverModel?

    var body: some View {
        let hoverTarget = SidebarHoverModel.Target.botCard(bot.name)
        let isHovered = hoverModel?.isHovered(hoverTarget) ?? false
        let key = UnreadStore.botKey(bot.name)
        let unread = workspace.unread
        let badge = BadgeScope.rowBadge(unread.badge(for: key), key: key, open: unread.openKey)
        let muted = unread.isMuted(key)
        let line = workspace.activity.line(for: key)
        let draft = RowDraft.shown(
            roster.botConversations[bot.name].flatMap { $0.hasDraftText ? $0.draft : nil },
            key: key,
            open: unread.openKey
        )
        let lastLine = unread.lastLines[key]
        let date = roster.rowTime(for: bot)
        let mood = ActivityLine.faceMood(
            for: line,
            justReplied: workspace.activity.justReplied.contains(bot.name),
            muted: muted,
            otherwise: roster.faceMood(for: bot.name)
        )
        let isSelected = showsSelection && workspace.selection == .bot(bot.name)

        Button {
            workspace.pick(.bot(bot.name))
        } label: {
            HStack(spacing: style == .sidebar ? 10 : 12) {
                BotFace(
                    appearance: roster.appearance(for: bot),
                    size: style.avatarSize,
                    mood: mood,
                    needsYou: false,
                    dots: false
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(bot.title)
                            .font(titleFont)
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                        Text("Bot")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Theme.controlFill, in: Capsule())
                        Spacer(minLength: 4)
                        if let date {
                            if style == .ios {
                                InboxTimeText(date: date, emphasized: badge.isUnread || (line?.isLive ?? false))
                            } else {
                                ChatRowAgoText(date: date)
                                    .font(.system(size: 11))
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        previewView(line: line, draft: draft, lastLine: lastLine, bright: badge.isUnread)
                            .lineLimit(1)
                        if line?.needsYou == true {
                            Spacer(minLength: 4)
                            Text(verbatim: "!")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 17, height: 17)
                                .background(Theme.warning, in: Circle())
                        } else if let unreadLabel = unreadText(for: badge) {
                            Spacer(minLength: 4)
                            Text(unreadLabel)
                                .font(.system(size: 10, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(muted ? Theme.secondaryText : .white)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 5)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(muted ? Theme.surfaceRaised : Theme.success, in: Capsule())
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, style == .sidebar ? 8 : 12)
            .padding(.vertical, style == .sidebar ? 9 : 11)
            .background(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .fill(cardFill(isSelected: isSelected, isHovered: isHovered))
            )
            .overlay(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .strokeBorder(cardBorder(isSelected: isSelected, isHovered: isHovered), lineWidth: isSelected ? 1 : 0.5)
            )
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .shadow(
                color: style == .sidebar ? Color.black.opacity(0.04) : .clear,
                radius: style == .sidebar ? 2 : 0,
                y: style == .sidebar ? 1 : 0
            )
            .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hoverModel?.set(hoverTarget, hovering: $0) }
        .contextMenu {
            BotActions(roster: roster, bot: bot, onError: onError)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(InboxRowSpoken.text(
            title: bot.title,
            badge: badge,
            muted: muted,
            pinned: bot.meta.isPinned,
            line: line,
            date: date,
            preview: lastLine?.text ?? bot.preview
        ))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sidebar.botMainChat.\(bot.name)")
    }

    private var titleFont: Font {
        switch style {
        case .sidebar:
            #if os(macOS)
            .system(size: 13.5, weight: .bold)
            #else
            .subheadline.weight(.bold)
            #endif
        case .ios:
            .headline.weight(.bold)
        }
    }

    private func cardFill(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return style == .sidebar ? Theme.botCardSelectedFill : Theme.surfaceRaised
        }
        if isHovered, style == .sidebar {
            return Theme.botCardHoverFill
        }
        return style == .sidebar ? Theme.canvas : Theme.surface
    }

    private func cardBorder(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected { return Theme.ink.opacity(0.22) }
        return isHovered ? Theme.separator.opacity(0.45) : Theme.hairline
    }

    private func unreadText(for badge: UnreadBadge) -> String? {
        switch badge {
        case .count(let count) where count > 0:
            count > 99 ? "99+" : "\(count)"
        case .dot:
            "1"
        default:
            nil
        }
    }

    @ViewBuilder
    private func previewView(line: ActivityLine?, draft: String?, lastLine: LastLine?, bright: Bool) -> some View {
        if let line {
            ActivityLineView(line: line)
        } else if let draft {
            RowPreview(prefix: String(localized: "Draft:"), prefixIsInk: true, text: LastLine.flatten(draft), bright: false)
        } else if let lastLine {
            RowPreview(lastLine, bright: bright)
        } else {
            Text(bot.preview ?? bot.role ?? String(localized: "Say hi to \(bot.title)"))
                .font(style == .sidebar ? .system(size: 12) : .footnote)
                .foregroundStyle(bright ? Theme.primaryText : Theme.secondaryText)
        }
    }
}

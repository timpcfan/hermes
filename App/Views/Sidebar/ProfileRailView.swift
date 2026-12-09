import HermesKit
import SwiftUI

/// Single-select Profile Rail on the leading edge of Mac and iPad split views (and compact Mac
/// narrow overlays). Clicking a profile switches only the sidebar's chat list and never touches
/// `workspace.selection`.
struct ProfileRailView: View {
    let workspace: BotWorkspace
    /// Overrides the width mode when non-nil (e.g., `true` in `SidebarOverChat`). On macOS when
    /// nil, follows `@AppStorage("railShowsNames")`; on iPad always shows names (68 pt).
    var compactOverride: Bool?
    /// Top inset reserved for window chrome (e.g. macOS traffic lights).
    var topSafePadding: CGFloat = 0

    @AppStorage(PreferenceKey.railShowsNames) private var railShowsNames = true
    @AppStorage(PreferenceKey.showsBotMainChat) private var showsBotMainChat = true
    @State private var dragTarget: String?

    private var isCompact: Bool {
        if let compactOverride { return compactOverride }
        #if os(macOS)
        return !railShowsNames
        #else
        return false
        #endif
    }

    private var railWidth: CGFloat {
        isCompact ? 54 : 68
    }

    var body: some View {
        let profiles = workspace.orderedProfiles
        let selected = workspace.selectedProfile
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(Array(profiles.enumerated()), id: \.element) { index, profile in
                        ProfileRailItem(
                            profile: profile,
                            index: index,
                            isSelected: profile == selected,
                            isCompact: isCompact,
                            isDropTargeted: dragTarget == profile,
                            showsBotMainChat: showsBotMainChat,
                            allowsToggleNames: compactOverride == nil,
                            railShowsNames: $railShowsNames,
                            workspace: workspace
                        )
                        .draggable(profile)
                        .dropDestination(for: String.self) { items, _ in
                            dragTarget = nil
                            guard let dropped = items.first, dropped != profile else { return false }
                            withAnimation(Theme.snappy) {
                                workspace.moveProfile(dropped, to: profile)
                            }
                            return true
                        } isTargeted: { targeted in
                            if targeted {
                                dragTarget = profile
                            } else if dragTarget == profile {
                                dragTarget = nil
                            }
                        }
                    }
                }
                .padding(.top, max(6, topSafePadding))
                .padding(.bottom, 8)
                .padding(.horizontal, 4)
            }

            if let roster = workspace.roster {
                railFooter(roster: roster)
            }
        }
        .frame(width: railWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.rail)
        .animation(Theme.snappy, value: isCompact)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Profiles")
    }

    private func railFooter(roster: BotRoster) -> some View {
        VStack(spacing: 6) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 42, height: 0.5)
            RailNewBotButton(isEnabled: roster.isConnected) {
                roster.isCreatingBot = true
            }
        }
        .padding(.bottom, 8)
    }
}

private struct ProfileRailItem: View {
    let profile: String
    let index: Int
    let isSelected: Bool
    let isCompact: Bool
    let isDropTargeted: Bool
    let showsBotMainChat: Bool
    let allowsToggleNames: Bool
    @Binding var railShowsNames: Bool
    let workspace: BotWorkspace

    @State private var isHovered = false

    private var shortcutLabel: String? {
        index < 9 ? "⌘\(index + 1)" : nil
    }

    private var state: ProfileAvatarState {
        _ = showsBotMainChat
        return workspace.profileAvatarState(for: profile)
    }

    var body: some View {
        Button {
            // Only switches the active profile in the sidebar; never touches `workspace.selection`.
            workspace.selectProfile(profile)
        } label: {
            VStack(spacing: isCompact ? 0 : 2) {
                ProfileAvatarView(
                    profile: profile,
                    workspace: workspace,
                    state: state,
                    size: 32,
                    cutoutColor: Theme.rail,
                    dotsStyle: .rail
                )
                if !isCompact {
                    Text(profile)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Theme.primaryText : Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 54)
                        .opacity(state.isOffline ? 0.6 : 1)
                }
            }
            .frame(width: isCompact ? 42 : 56)
            .frame(minHeight: isCompact ? 42 : 54)
            .padding(.vertical, isCompact ? 0 : 4)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Theme.rowSelected : (isHovered ? Theme.rowHover : .clear))
            )
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.link, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .overlay(alignment: .leading) {
                if isSelected {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 3,
                        topTrailingRadius: 3
                    )
                    .fill(Theme.link)
                    .frame(width: 3.5)
                    .padding(.vertical, 10)
                    .offset(x: -6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isHovered, let shortcutLabel {
                    Text(shortcutLabel)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.trailing, 3)
                        .padding(.bottom, 2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
        .contextMenu { contextMenuContent }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("rail.profile.\(profile)")
    }

    private var helpText: String {
        if let shortcutLabel {
            return "\(profile) (\(shortcutLabel))"
        }
        return profile
    }

    private var spokenLabel: String {
        var parts = [profile]
        switch state.corner {
        case .needsYou: parts.append(String(localized: "needs you"))
        case .failed: parts.append(String(localized: "failed"))
        case .unread(let count): parts.append(String(localized: "\(count) unread"))
        case .mutedUnread(let count): parts.append(String(localized: "\(count) muted unread"))
        case .none: break
        }
        switch state.work {
        case .working: parts.append(String(localized: "working"))
        case .backgroundOnly: parts.append(String(localized: "background work running"))
        case .idle: break
        }
        if state.isOffline { parts.append(String(localized: "offline")) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        Button("New Chat in \(profile)", systemImage: "square.and.pencil") {
            workspace.selectProfile(profile)
            workspace.startNewChat()
        }
        if let roster = workspace.roster, let bot = roster.bot(named: profile) {
            Button("Open Bot Chat", systemImage: "bubble.left") {
                workspace.selectProfile(profile)
                workspace.pick(.bot(bot.name))
            }
            Divider()
            Button("Edit Bot…", systemImage: "slider.horizontal.3") {
                roster.editingBot = bot.name
            }
            Button("Routines…", systemImage: "alarm") {
                roster.routinesBot = bot.name
            }
        }
        #if os(macOS)
        if allowsToggleNames {
            Divider()
            Toggle("Show Profile Names", isOn: $railShowsNames)
        }
        #endif
    }
}

private struct RailNewBotButton: View {
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isHovered && isEnabled ? Theme.primaryText : Theme.secondaryText)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered && isEnabled ? Theme.rowHover : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovered = $0 }
        .help("New Bot (⇧⌘N)")
        .accessibilityLabel("New Bot")
        .accessibilityIdentifier("rail.newBot")
    }
}

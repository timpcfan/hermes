import HermesKit
import SwiftUI

/// The sidebar's top-right menu on iPad and Mac (`docs/inbox.md` §5): switches between Chats and
/// Bots (with the other mode's unread count), toggles Hide Empty Chats, and runs Mark All as Read.
/// Always shown in both Chats and Bots modes so switching back is always one tap away.
struct SidebarModeMenu: View {
    let workspace: BotWorkspace

    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var scaledIcon: CGFloat = 15
    private var iconSize: CGFloat { min(scaledIcon, 22) }
    private var buttonSize: CGFloat { max(32, iconSize + 12) }
    #endif

    private var currentModeLabel: String {
        workspace.sidebarMode == .bots && workspace.roster != nil
            ? String(localized: "Bots")
            : String(localized: "Chats")
    }

    var body: some View {
        Menu {
            SidebarModeMenuContent(workspace: workspace)
        } label: {
            Image(systemName: "arrow.left.arrow.right")
                #if os(macOS)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 28, height: 28)
                #else
                .font(.system(size: iconSize, weight: .medium))
                .frame(minWidth: buttonSize, minHeight: buttonSize)
                #endif
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.secondaryText)
        .accessibilityLabel("Chats and Bots")
        .accessibilityValue(currentModeLabel)
        .accessibilityIdentifier("sidebar.modeMenu")
        #if os(macOS)
        .help("Chats and Bots")
        #endif
    }
}

/// Contents of `SidebarModeMenu`. Kept in its own view so `workspace.unread` and
/// `workspace.inboxScope` are observed only inside the menu, never by the sidebar body.
struct SidebarModeMenuContent: View {
    @Bindable var workspace: BotWorkspace

    var body: some View {
        let hasBots = workspace.roster != nil
        let effectiveMode: SidebarMode = hasBots ? workspace.sidebarMode : .chats
        let chatsUnread = effectiveMode != .chats ? workspace.unread.unreadCount(inBots: false) : 0
        let botsUnread = hasBots && effectiveMode != .bots ? workspace.unread.unreadCount(inBots: true) : 0
        let hasUnreadChats = !workspace.unreadChatKeys.isEmpty

        Section {
            Toggle(isOn: Binding(get: { effectiveMode == .chats }, set: { if $0 { workspace.sidebarMode = .chats } })) {
                Text("Chats")
                if chatsUnread > 0 { Text("\(chatsUnread)") }
            }
            if hasBots {
                Toggle(isOn: Binding(get: { effectiveMode == .bots }, set: { if $0 { workspace.sidebarMode = .bots } })) {
                    Text("Bots")
                    if botsUnread > 0 { Text("\(botsUnread)") }
                }
            } else {
                Toggle(isOn: .constant(false)) {
                    Text("Bots")
                    Text("Needs Bot Mode")
                }
                .disabled(true)
            }
        }
        Section {
            Toggle("Hide Empty Chats", isOn: $workspace.inboxScope.hidesEmpty)
            Button("Mark All as Read", systemImage: "envelope.open") {
                Task { await workspace.unread.markAllRead(workspace.unreadChatKeys) }
            }
            .disabled(!hasUnreadChats)
        }
    }
}

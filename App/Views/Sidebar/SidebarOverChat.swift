#if os(macOS)
import HermesKit
import SwiftUI

/// A narrow Mac window's sidebar (`docs/chat.md` §4, `macNarrow600Sidebar`): the same 240 pt
/// glass panel, over the chat with a deeper shadow, and the chat stays where it is underneath.
/// Picking a chat, clicking the chat, Esc or its sidebar button puts it away. Showing it never
/// resizes the window.
struct SidebarOverChat: View {
    let workspace: BotWorkspace
    let router: WindowRouter

    @AccessibilityFocusState private var voiceOverInPanel: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            // A click on the chat puts the sidebar away; the click goes no further.
            Color.black.opacity(0.001)
                .onTapGesture { close() }
                .accessibilityHidden(true)
            panel
        }
        .ignoresSafeArea()
        .onAppear {
            voiceOverInPanel = true
            if router.searchesWhenSidebarShows {
                router.searchesWhenSidebarShows = false
                router.focusSidebarSearch()
            }
        }
    }

    private var panel: some View {
        HStack(spacing: 0) {
            // Compact 54 pt rail inside the narrow overlay: switching profile only updates the
            // list and keeps the overlay open until a specific chat is chosen. Unify the top 36 pt
            // strip (window y 8...44) with `Theme.sidebar` so no tint seam passes near the traffic lights.
            ProfileRailView(workspace: workspace, compactOverride: true, topSafePadding: 38)
                .overlay(alignment: .top) {
                    Theme.sidebar
                        .frame(height: 36)
                        .allowsHitTesting(false)
                }
            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 0.5)
                .padding(.top, 36)
            VStack(spacing: 0) {
                // Keep `topRow` above `SidebarView`'s soft top scroll-edge effect so the profile
                // title, filter and collapse buttons stay crisp.
                topRow
                    .zIndex(1)
                SidebarView(workspace: workspace, showsTopTitleRow: false)
                    .environment(\.windowIsNarrow, true)
            }
            .background(Theme.sidebar)
        }
        .frame(width: 308)
        .frame(maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
        .shadow(color: Theme.shadow, radius: 20, y: 12)
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Sidebar")
    }

    /// Profile title + gateway status dot on the left, filter and sidebar collapse on the right.
    private var topRow: some View {
        let status = ConnectionStatus(workspace)
        return HStack(spacing: 4) {
            HStack(spacing: 7) {
                Text(workspace.selectedProfile)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                StatusDot(color: status.color, size: 6)
            }
            .help(Text(verbatim: "\(workspace.bot.name) · \(status.line)"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(workspace.selectedProfile), \(workspace.bot.name), \(status.line)"))

            Spacer(minLength: 4)

            InboxFilterButton(workspace: workspace, isSidebarIcon: true)
            OverChatCollapseButton(action: close)
                .accessibilityFocused($voiceOverInPanel)
            // Esc puts the sidebar away from anywhere in the window. The chat's own Esc (an
            // approval's Deny) steps aside while it shows (`panelOverChat`).
            Button("Hide Sidebar", action: close)
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        // Panel sits at x 8 + 54 pt rail + 0.5 pt hairline = 62.5 pt; 32 pt leading puts the title
        // at x 94.5 pt, leaving 16 pt clear of the third traffic light (right edge ~78.5 pt).
        .padding(.leading, 32)
        .padding(.trailing, 10)
        .frame(height: 40)
    }

    private func close() {
        router.layout.closeSidebarOver()
    }
}

private struct OverChatCollapseButton: View {
    let action: () -> Void

    @Environment(\.appearsActive) private var appearsActive
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(isHovered ? Theme.primaryText : Theme.secondaryText)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isHovered ? Theme.rowHover : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 && appearsActive }
        .onChange(of: appearsActive) { _, active in
            if !active { isHovered = false }
        }
        .onDisappear { isHovered = false }
        .accessibilityLabel("Hide Sidebar")
        .help("Hide Sidebar (⌃⌘S)")
    }
}
#endif

#if os(iOS)
import HermesKit
import SwiftUI

/// The iPhone's root: Chats, Stats and Settings pages switched by a floating bottom bar that
/// hugs its buttons, plus the compose circle beside it (4 slots total; the Bots tab is merged
/// into Chats via the horizontal Profile strip and each profile's Bot Main Chat card). iPad and
/// Mac keep the split view in `MainView`; this file is only compiled for iOS and only shown at a
/// compact width.
///
/// The pages still switch through the system's `TabView`, but its own bar is hidden: the system
/// bar stretches its items across the whole width, while the bar here takes only the width its
/// buttons need (`bottomBar`, `docs/inbox.md` §10) — two tabs would leave a two-tab-wide capsule,
/// not a full-width one. A picked chat, Bot chat, group or page pushes over the Chats list with
/// the system's back button and swipe (`docs/design-to-swiftui.md` §6), and the custom bar steps
/// aside for it. The selection itself stays in `BotWorkspace`, so notifications, search and links
/// open screens exactly as they do on iPad and Mac.
struct IOSMainView: View {
    @Bindable var workspace: BotWorkspace
    /// The window was left on the list (not in a pushed screen), kept with the window.
    var onListChanged: (Bool) -> Void = { _ in }

    @Environment(AppModel.self) private var app
    @Environment(WindowRouter.self) private var router

    @State private var tab = IOSMainTab.chats
    /// The selection the bar shows. It mirrors `tab` (set on every pick, and on every change of
    /// `tab` from elsewhere); the compose circle never holds it.
    @State private var barSelection = IOSMainTab.chats
    /// The Chats tab's pushed screen (sessions, Bot main chats, groups, tasks, skills).
    @State private var chatPath: [DetailRoute] = []

    private var showsDetail: Bool { !chatPath.isEmpty }

    var body: some View {
        tabs
            .onChange(of: workspace.navigation.pushes) {
                pushSelection()
            }
            .onChange(of: workspace.navigation.pops) { popToRoot() }
            .onDisappear { router.monitoringTabIsSelected = false }
            .onAppear {
                router.monitoringTabIsSelected = tab == .stats
                guard !showsDetail else { return }
                if workspace.sidebarMode != .chats { workspace.sidebarMode = .chats }
                workspace.setShowsDetail(false)
                onListChanged(true)
            }
            .onChange(of: showsDetail) { _, shows in
                workspace.setShowsDetail(shows)
                onListChanged(!shows)
            }
            .onChange(of: barSelection) { _, picked in
                pickFromBar(picked)
            }
            .onChange(of: tab) { _, newTab in
                router.monitoringTabIsSelected = newTab == .stats
                if barSelection != newTab { barSelection = newTab }
                guard !showsDetail else { return }
                if newTab == .chats, workspace.sidebarMode != .chats {
                    workspace.sidebarMode = .chats
                }
                Keyboard.dismiss()
            }
    }

    /// The pages switch through the system's `TabView`; the bar drawn under them is `bottomBar`,
    /// a capsule that hugs its buttons, so the system's own bar (which stretches its items across
    /// the full width) is hidden. The compose circle rides in that same bottom inset as a separate
    /// glass button beside the capsule — never part of its width — so the capsule's width follows
    /// the tab count alone. A pick on the capsule sets `barSelection`; `pickFromBar` settles it
    /// into `tab` and drives everything (monitoring, sidebar mode, keyboard) from there. Each page
    /// keeps its own stack and scroll position across switches.
    @ViewBuilder private var tabs: some View {
        TabView(selection: $barSelection) {
            chatsTab
            statsTab
            settingsTab
            // Never shown: picking the circle acts instead (`pickFromBar`).
            Tab(composeTitle, systemImage: "square.and.pencil", value: IOSMainTab.compose) {
                Color.clear
                    .toolbar(.hidden, for: .tabBar)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, alignment: .center, spacing: 0) {
            bottomBar
        }
    }

    /// The section's bottom bar (§10): the tab capsule plus the compose circle beside it. The
    /// capsule is an `HStack` of its buttons in a glass capsule, so its width is exactly its
    /// buttons' width plus its padding — adding or removing a tab widens or narrows it by that
    /// button, and the stretch to the screen edges stays clear instead of being drawn as bar.
    /// The circle sits a fixed gap past the capsule, so the two never drift apart however many
    /// tabs there are. Hidden while a chat is pushed: the pushed screen covers the whole window,
    /// bar included, as the system's bar did.
    @ViewBuilder private var bottomBar: some View {
        if !showsDetail {
            HStack(alignment: .center, spacing: 12) {
                tabCapsule
                IOSComposeButton(tab: .chats, workspace: workspace) {
                    Task { composeDirect() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    /// The tab capsule itself: one button per tab, the selected one filled. Each button keeps
    /// its icon and title at the largest text sizes (`fixedSize` horizontally), so a long title
    /// grows the capsule instead of truncating.
    private var tabCapsule: some View {
        HStack(spacing: 4) {
            tabButton(.chats, title: "Chats", systemImage: "bubble.left")
            tabButton(.stats, verbatimTitle: Self.statsTabTitle, systemImage: "chart.bar")
            tabButton(.settings, title: "Settings", systemImage: "gearshape")
        }
        .padding(6)
        .glassEffect(.regular, in: .capsule)
    }

    private func tabButton(
        _ tab: IOSMainTab, title: LocalizedStringKey, systemImage: String
    ) -> some View {
        tabButton(tab, systemImage: systemImage) {
            Label(title, systemImage: systemImage)
        }
    }

    /// The Stats button: its title is the bare string (`Self.statsTabTitle`), shown verbatim in
    /// every language, so it never goes through the catalog.
    private func tabButton(
        _ tab: IOSMainTab, verbatimTitle: String, systemImage: String
    ) -> some View {
        tabButton(tab, systemImage: systemImage) {
            Label(verbatimTitle, systemImage: systemImage)
        }
    }

    private func tabButton<LabelContent: View>(
        _ tab: IOSMainTab, systemImage: String, @ViewBuilder label: () -> LabelContent
    ) -> some View {
        let selected = barSelection == tab
        return Button {
            barSelection = tab
        } label: {
            label()
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background {
                    if selected {
                        Capsule().fill(Theme.secondaryText.opacity(0.18))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Theme.link : Theme.secondaryText)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var chatsTab: some TabContent<IOSMainTab> {
        Tab("Chats", systemImage: "bubble.left", value: IOSMainTab.chats) {
            stack(path: $chatPath) { IOSChatList(workspace: workspace) }
                .toolbar(.hidden, for: .tabBar)
        }
    }

    /// The bottom tab is `Stats` in every language (USER-SCOPE-3), so its name is a `String`:
    /// SwiftUI shows that verbatim instead of looking it up in the catalog, while the page inside
    /// keeps its own localized title (统计).
    private static let statsTabTitle = "Stats"

    /// Stats is the monitor link, not a gateway's page: it opens with no chat connection and
    /// never changes which list the sidebar is on.
    private var statsTab: some TabContent<IOSMainTab> {
        Tab(Self.statsTabTitle, systemImage: "chart.bar", value: IOSMainTab.stats) {
            MonitoringView(model: app.monitoring)
                .toolbar(.hidden, for: .tabBar)
        }
    }

    private var settingsTab: some TabContent<IOSMainTab> {
        Tab("Settings", systemImage: "gearshape", value: IOSMainTab.settings) {
            // Settings brings its own NavigationStack; a second one around it would nest.
            SettingsView(allowsDismiss: false)
                .toolbar(.hidden, for: .tabBar)
        }
    }

    /// VoiceOver label for the prominent compose circle.
    private var composeTitle: LocalizedStringResource {
        "New Chat in \(workspace.selectedProfile)"
    }

    /// Picking the compose circle acts and leaves the bar on Chats: that tab has no screen behind
    /// it, and left selected it showed a black one with no way back. The action waits a turn: run
    /// inside the selection change, the screen it pushes hides and shows the bar while the bar is
    /// still settling.
    private func pickFromBar(_ picked: IOSMainTab) {
        guard picked == .compose else {
            tab = picked
            return
        }
        barSelection = .chats
        Task { composeDirect() }
    }

    /// Starts a new chat directly in the currently selected Profile, switching back to Chats first
    /// if the user tapped compose from Stats or Settings.
    private func composeDirect() {
        if tab != .chats {
            tab = .chats
            barSelection = .chats
        }
        IOSComposeButton.startNewChat(in: workspace)
    }

    /// The Chats list and any pushed detail screen. The bottom bar steps aside for a pushed
    /// screen, as the system's tab bar did; the list keeps its own header in place of a
    /// navigation bar. The system's bar stays hidden on every screen here: the modifier sits
    /// on the stack's roots, where SwiftUI picks the tab bar's visibility up.
    private func stack(path: Binding<[DetailRoute]>, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: path) {
            root()
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
                .navigationDestination(for: DetailRoute.self) { _ in
                    DetailView(workspace: workspace)
                        .toolbar(.hidden, for: .tabBar)
                }
        }
    }

    /// A selection asked to be seen (`CompactNavigation.pushes`): New Chat, a row, a Bot main
    /// chat, a search result, a notification or a link. Always pushes over `chatPath` so `.bot`
    /// and `.group` deep links work seamlessly without a dedicated Bots tab.
    private func pushSelection() {
        let route = workspace.detailRoute(compact: true)
        if route == .botsHome {
            tab = .chats
            popToRoot()
            return
        }
        if tab != .chats {
            tab = .chats
            barSelection = .chats
        }
        push(route, on: &chatPath)
    }

    private func push(_ route: DetailRoute, on path: inout [DetailRoute]) {
        if path.isEmpty {
            path = [route]
        } else {
            path[path.count - 1] = route
        }
    }

    /// The screen on show went away under the person (its chat deleted or archived): back to the
    /// list, as a collapsed split view does.
    private func popToRoot() {
        if !chatPath.isEmpty { chatPath.removeAll() }
    }
}

/// The tabs, in the order the bar shows them. `compose` is the round button beside the bar: an
/// action only in form, so it is never the selection.
enum IOSMainTab: Hashable {
    case chats, stats, settings, compose
}

/// The round button beside the tab capsule, on the same bottom line as it: directly creates a
/// new chat in the currently selected Profile with a subtle profile-color indicator dot in its
/// bottom-right corner (`ux-design-v4.html` Panel 5). It is drawn separately from the capsule,
/// never part of its width, so the capsule narrows and widens with the tab count alone.
struct IOSComposeButton: View {
    let tab: IOSMainTab
    let workspace: BotWorkspace
    var onCompose: (() -> Void)?

    var body: some View {
        switch tab {
        case .chats, .stats:
            let profile = workspace.selectedProfile
            let dotColor = accentColor(for: profile)
            Button {
                if let onCompose {
                    onCompose()
                } else {
                    Self.startNewChat(in: workspace)
                }
            } label: {
                Label("New Chat in \(profile)", systemImage: "square.and.pencil")
                    .labelStyle(.iconOnly)
            }
            .buttonBorderShape(.circle)
            .controlSize(.extraLarge)
            .glassButton()
            .overlay(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(dotColor)
                    .frame(width: 14, height: 14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .stroke(Theme.canvas, lineWidth: 2)
                    )
                    .offset(x: 1, y: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel("New Chat in \(profile)")
            .accessibilityIdentifier("tab.compose")
        case .settings, .compose:
            EmptyView()
        }
    }

    private func accentColor(for profile: String) -> Color {
        if let roster = workspace.roster, let bot = roster.bot(named: profile) {
            return roster.appearance(for: bot).color
        }
        return Color(ProfileMonogram.color(for: profile))
    }

    /// Starts a new chat in the currently selected profile. The draft is a Chats-mode screen: make
    /// sure the mode agrees before the detail resolves its route.
    static func startNewChat(in workspace: BotWorkspace) {
        if workspace.sidebarMode != .chats { workspace.sidebarMode = .chats }
        workspace.startNewChat()
    }
}
#endif

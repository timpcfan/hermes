import HermesKit
import os
import SwiftUI

/// The split view's sidebar: gateway status, search, the Chats scope filters, then the history or
/// the roster (Elyx `blocks/sidebar.elyx`). On iPad and Mac it carries its own header and the
/// four-icon footer. Compact iOS retains its large title, connection subtitle, mode switcher and
/// navigation rows (`docs/design-to-swiftui.md` §6).
struct SidebarView: View {
    @Bindable var workspace: BotWorkspace
    /// False inside `SidebarOverChat`, which renders the top bar itself above the scroll edge.
    var showsTopTitleRow = true

    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(AppModel.self) private var app
    @AppStorage(PreferenceKey.showsBotMainChat) private var showsBotMainChat = true
    @AppStorage(PreferenceKey.railShowsNames) private var railShowsNames = true
    #if os(iOS)
    @Environment(\.sidebarIsCompact) private var windowIsCompact
    @FocusState private var searchFocused: Bool
    #else
    @Environment(\.windowIsNarrow) private var windowIsNarrow
    #endif
    @State private var renaming: HermesSession?
    @State private var renameText = ""
    @State private var deleting: HermesSession?
    @State private var actionError: HermesError?
    /// The custom snooze being set: a date and time from the menu's "Custom…".
    @State private var customSnooze: SnoozeCustom?
    /// Until the window is on screen the chats list one screenful, so the window shows without
    /// laying out every kept chat first (`docs/inbox.md` §1).
    @State private var isFirstFrame = true
    /// Single-select hover state injected via environment; `SidebarView.body` never reads
    /// `hoverModel.active` so pointer motion triggers O(1) row/divider redraws only (`F-P0-1`).
    @State private var hoverModel = SidebarHoverModel()
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var query: String { workspace.searchText.trimmingCharacters(in: .whitespaces) }
    private var isSearching: Bool { !query.isEmpty }

    /// iPhone's connection status: the subtitle under the large title, or from AX1 up the list's
    /// first row, where it wraps instead of being cut off (`docs/design-to-swiftui.md` §6).
    private var statusPlacement: ConnectionStatusPlacement {
        ConnectionStatusPlacement(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize, isSearching: isSearching)
    }

    /// iPhone (and an iPad window as narrow as one): the list is a screen of its own.
    private var isCompact: Bool {
        #if os(iOS)
        windowIsCompact
        #else
        false
        #endif
    }

    /// The Bot profile for the currently selected Profile Rail item, when the Bot Main Chat card
    /// is enabled and available.
    private var currentProfileBot: (roster: BotRoster, bot: BotProfile)? {
        guard !isCompact, showsBotMainChat, !isSearching,
              let roster = workspace.roster,
              let bot = roster.bot(named: workspace.selectedProfile) else { return nil }
        return (roster, bot)
    }

    /// The chats in order: a chat with new activity springs to the top (`docs/inbox.md` §3).
    private var chatOrder: [String] {
        !isSearching ? workspace.inboxSessions.map(\.stableID) : []
    }

    private var listMotion: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.85)
    }

    private var searchPrompt: String {
        String(localized: "Search \(workspace.selectedProfile)…")
    }

    var body: some View {
        lists
            // Plain rows: the sidebar list style adds its own insets and selection, which the
            // design doesn't use.
            .listStyle(.plain)
            .scrollContentBackground(isCompact ? .automatic : .hidden)
            .background(isCompact ? Theme.canvas : Theme.sidebar)
            .environment(\.defaultMinListRowHeight, 10)
            .environment(\.sidebarShowsSelection, !isCompact)
            .modifier(SidebarHoverResets(workspace: workspace, hoverModel: hoverModel, appearsActive: appearsActive))
            .onAppear {
                workspace.activity.listAppeared()
                if !isCompact, workspace.sidebarMode != .chats {
                    workspace.sidebarMode = .chats
                }
            }
            .task {
                #if os(macOS)
                // The list's own task runs before the window's first frame is drawn.
                await WindowOnScreen.wait()
                #endif
                isFirstFrame = false
                LaunchTrace.mark("every chat listed (\(workspace.inboxSessions.count))", id: "every chat listed")
            }
            .onDisappear { workspace.activity.listDisappeared() }
            .modifier(ArchivedToast(workspace: workspace) { actionError = $0 })
            .refreshable { await refresh() }
            // Bars, not insets: rows scrolling under the header and footer get the soft scroll-edge
            // effect. iPhone has neither: its navigation bar and toolbar say the same.
            .safeAreaBar(edge: .top, spacing: 0) {
                if !isCompact { header }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !isCompact { SidebarFooter(workspace: workspace) }
            }
            .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
            .overlay {
                if currentProfileBot == nil {
                    stateView
                        .padding(.top, isSearching ? 0 : navigationHeight)
                }
            }
            #if os(iOS)
            .toolbar { toolbar }
            .modifier(CompactListChrome(workspace: workspace, isCompact: isCompact, statusPlacement: statusPlacement, prompt: searchPrompt, searchFocused: $searchFocused))
            .onChange(of: router?.sidebarSearchFocus) { if isCompact { searchFocused = true } }
            #else
            .ignoresSafeArea(.container, edges: windowIsNarrow ? [] : .top)
            #endif
            .onChange(of: workspace.searchText, initial: true) {
                if workspace.search.query != workspace.searchText {
                    workspace.search.query = workspace.searchText
                }
            }
            .alert("Rename Chat", isPresented: renameBinding) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { commitRename() }
                    .keyboardShortcut(.defaultAction)
            }
            .alert(
                deleting.map { String(localized: "Delete “\($0.displayTitle)”?") } ?? "",
                isPresented: deleteBinding,
                presenting: deleting
            ) { session in
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { delete(session) }
            } message: { session in
                if workspace.waitingChat(forKey: session.stableID) != nil {
                    Text("Its message waits for \(workspace.bot.name) and won't be sent.")
                } else {
                    Text("The conversation is removed from Hermes on every device.")
                }
            }
            .alert("Something went wrong", isPresented: errorBinding, presenting: actionError) { _ in
                Button("OK", role: .cancel) {}
            } message: { error in
                Text(error.errorDescription ?? "")
            }
            .sheet(item: $customSnooze) { custom in
                SnoozeCustomSheet(title: custom.session.displayTitle, isChange: custom.isChange,
                                  date: custom.date) { date in
                    setSnooze(custom.session, until: date, isChange: custom.isChange)
                }
            }
    }

    #if os(macOS)
    private var lists: some View {
        KeptList(isShown: true, onScrollStart: { hoverModel.clear() }) {
            rowContent(searching: isSearching)
        }
        .animation(listMotion, value: keptChatOrder)
        .onChange(of: keptChatOrder) {
            hoverModel.clear()
            hoverModel.pruneIfNeeded()
        }
    }

    private var keptChatOrder: [String] {
        isSearching ? [] : workspace.inboxSessions.map(\.stableID)
    }
    #else
    /// One list for every filter and search, with no identity that changes when a reply arrives:
    /// VoiceOver's place and the scroll position survive (`docs/inbox.md` §6).
    private var lists: some View {
        List { rowContent(searching: isSearching) }
            .animation(listMotion, value: chatOrder)
            .onChange(of: chatOrder) {
                hoverModel.clear()
                hoverModel.pruneIfNeeded()
            }
    }
    #endif

    @ViewBuilder
    private func rowContent(searching isSearching: Bool) -> some View {
        if isCompact, statusPlacement.showsRow {
            ConnectionStatusLabel(workspace: workspace)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
                .modifier(SidebarRowInsets())
        }
        if !isSearching {
            navigationRows
        }
        if isSearching {
            // What was said, not only titles (`docs/search.md`).
            SearchResultsSection(workspace: workspace)
        } else {
            sessionSections
        }
    }

    // MARK: Toolbar

    #if os(iOS)
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isCompact {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { router?.sheet = .settings }
            }
            ToolbarItem(placement: .bottomBar) { InboxFilterButton(workspace: workspace) }
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { compose }
        }
    }
    #endif

    private var compose: some View {
        Button("New Chat", systemImage: "square.and.pencil") {
            workspace.startNewChat()
        }
        .accessibilityIdentifier("sidebar.compose")
    }

    // MARK: Header

    /// Harmonized 2-layer header: (1) current profile name + 7 pt gateway status dot + right-side
    /// filter & collapse icon buttons; (2) soft rounded-rectangle search box.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTopTitleRow {
                topTitleRow
            }
            SearchField(text: $workspace.searchText, prompt: searchPrompt, focusRequest: router?.sidebarSearchFocus ?? 0)
                .padding(.horizontal, SidebarMetrics.listInset)
                .padding(.top, showsTopTitleRow ? 0 : 4)
                .padding(.bottom, 10)
        }
        .background(Theme.sidebar)
    }

    private var topTitleRow: some View {
        let status = ConnectionStatus(workspace)
        return HStack(spacing: 6) {
            Menu {
                GatewayMenuContent(workspace: workspace)
            } label: {
                HStack(spacing: 7) {
                    Text(workspace.selectedProfile)
                        #if os(macOS)
                        .font(.system(size: 15, weight: .bold))
                        #else
                        .font(.headline.weight(.bold))
                        #endif
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    StatusDot(color: status.color, size: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(Text(verbatim: "\(workspace.bot.name) · \(status.line)"))
            .accessibilityLabel(Text("\(workspace.selectedProfile), \(workspace.bot.name), \(status.line)"))
            .accessibilityHint(Text("Switches gateways, or adds or pairs one."))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("sidebar.gatewayMenu")

            Spacer(minLength: 4)

            InboxFilterButton(workspace: workspace, isSidebarIcon: true)
            #if os(macOS)
            if !windowIsNarrow {
                SidebarCollapseButton {
                    router?.toggleSidebar()
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(height: 52)
        // Leave extra leading space when the compact 54 pt rail sits beside macOS traffic lights;
        // at 82 pt the traffic lights live inside the rail so the title aligns on the 18 pt grid.
        .padding(.leading, (!windowIsNarrow && !railShowsNames) ? 34 : 18)
        .padding(.trailing, 10)
        #else
        .frame(height: 44)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        #endif
    }

    // MARK: Navigation rows

    @ViewBuilder
    private var navigationRows: some View {
        #if os(iOS)
        if isCompact {
            DestinationRow(workspace: workspace, title: "Tasks", symbol: "calendar.badge.clock", item: .tasks, shortcut: "⇧⌘1")
            DestinationRow(workspace: workspace, title: "Skills", symbol: "book.closed", item: .skills, shortcut: "⇧⌘2")
            // Stats is the app-wide monitor link, not a gateway page: it opens over the window and
            // leaves the sidebar's selection where it was.
            SidebarNavRow(localizedTitle: statsString("Stats"), symbol: "chart.bar") {
                router?.sheet = .monitoring
            }
        }
        #endif
    }

    /// The rows above the list's own, so states centre in the space below them.
    private var navigationHeight: CGFloat {
        #if os(iOS)
        if isCompact {
            return 3 * SidebarMetrics.rowHeight
        }
        #endif
        return 0
    }

    // MARK: Sessions

    /// The Mark All button's place in the dividers' plan: it is a row of the list, not a chat.
    private static let markAllRowID = "sidebar.markAll"

    /// The Chats inbox (`docs/inbox.md` §2a): Pinned and Main, then Working while something runs,
    /// then Settled. One pass builds the regions (`inboxSections`); a folded region keeps no rows,
    /// and Working, with nothing running, not even its header.
    @ViewBuilder
    private var sessionSections: some View {
        let botCard = currentProfileBot
        let sections = workspace.inboxSections
        let top = sections.pinned + sections.main
        let listed = Array(ChatListSnapshot.listed(top, firstFrame: isFirstFrame))
        // Nothing goes below a list cut for the first frame: it is whole a moment later.
        let isWhole = listed.count == top.count
        let hasMarkAll = isWhole && workspace.inboxScope.unreadOnly && !top.isEmpty
        let hasWorking = isWhole && !sections.working.isEmpty
        let workingShown = hasWorking && workspace.workingExpanded
        let hasSnoozed = isWhole && snoozedRegionShown
        let snoozedRows = isWhole ? snoozedShownRows : []
        let hasSettled = isWhole && settledHeaderShown
        let settledRows = isWhole ? settledShownRows : []
        let dividers = chatDividers(top: listed, hasMarkAll: hasMarkAll, hasWorking: hasWorking,
                                    workingShown: workingShown, hasSnoozed: hasSnoozed,
                                    snoozedRows: snoozedRows, hasSettled: hasSettled,
                                    settledRows: settledRows, working: Array(sections.working))

        if let botCard {
            BotMainChatCard(bot: botCard.bot, roster: botCard.roster, workspace: workspace, style: .sidebar) {
                actionError = $0
            }
            .listRowInsets(SidebarMetrics.cardRowInsets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        ForEach(Array(listed.enumerated()), id: \.element.stableID) { index, session in
            let nextID = listed.indices.contains(index + 1) ? listed[index + 1].stableID : nil
            sessionRow(session)
                .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none,
                                   currentID: session.stableID, nextID: nextID, workspace: workspace)
        }
        if hasMarkAll {
            // Mark All as Read, at the end of the Unread list as in the filter menu
            // (`docs/inbox.md` §5).
            Button("Mark All as Read") {
                Task { await workspace.unread.markAllRead(workspace.unreadChatKeys) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.primaryText)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .modifier(SidebarRowInsets())
            .sidebarRowDivider(dividers[Self.markAllRowID] ?? SidebarRowDivider.none)
        }
        if hasWorking {
            SidebarRegionHeader(
                title: String(localized: "Working"),
                count: sections.working.count,
                isExpanded: $workspace.workingExpanded,
                showsActivity: !workspace.workingExpanded
            )
            if workingShown {
                let workingList = Array(sections.working)
                ForEach(Array(workingList.enumerated()), id: \.element.stableID) { index, session in
                    let nextID = workingList.indices.contains(index + 1) ? workingList[index + 1].stableID : nil
                    sessionRow(session)
                        .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none,
                                           currentID: session.stableID, nextID: nextID, workspace: workspace)
                }
            }
        }
        if isWhole {
            // Snoozed sits between Working and Settled (`docs/inbox.md` §2a): set aside, but not
            // done, so it comes before the person's finished chats.
            if hasSnoozed {
                snoozedRegion(rows: snoozedRows, dividers: dividers)
            }
            settledRegion(rows: settledRows, dividers: dividers)
        }
        if botCard != nil, isWhole, listed.isEmpty, !hasWorking, !hasSnoozed {
            stateView
                .padding(.vertical, 12)
                .modifier(SidebarRowInsets())
        }
        // The next page loads at the very end, so Working and Settled follow the chats listed so
        // far rather than waiting for every page (`docs/inbox.md` §5 Paging).
        if isWhole, workspace.hasMoreSessions, !workspace.inboxScope.narrowsMain {
            pageLoader
                .modifier(SidebarRowInsets())
                // Keyed to the paging position: a page can bring too few rows the list shows to
                // push this off screen (This App on a gateway used mostly from Telegram), and it
                // would then wait for a scroll that can't come (`docs/inbox.md` §5).
                .task(id: workspace.nextSessionOffset) { await workspace.loadMoreSessions() }
        }
    }

    /// Soft inset dividers between chat rows inside each region. Region headers use whitespace and
    /// capsule counts instead of heavy section bars.
    private func chatDividers(top: [HermesSession], hasMarkAll: Bool, hasWorking: Bool,
                              workingShown: Bool, hasSnoozed: Bool, snoozedRows: [HermesSession],
                              hasSettled: Bool, settledRows: [HermesSession],
                              working: [HermesSession]) -> [String: SidebarRowDivider] {
        var plan = RowDividerPlan<String>()
        plan.add(top.map(\.stableID), boundary: hasMarkAll ? .line : .none)
        if hasMarkAll {
            plan.add([Self.markAllRowID], boundary: .none)
        }
        if workingShown {
            plan.add(working.map(\.stableID), boundary: .none)
        }
        plan.add(snoozedRows.map(\.stableID), boundary: .none)
        plan.add(settledRows.map(\.stableID), boundary: .none)
        return plan.dividers
    }

    /// The row the next page loads from, below Settled (`docs/inbox.md` §5 Paging). It draws
    /// nothing: a refresh reads at most 200 chats, so on a longer list the loading rows came back
    /// below Settled after each one and stood there like an empty state.
    private var pageLoader: some View {
        Color.clear
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    /// Settled (`docs/inbox.md` §2a): folded by default, its header counting every settled chat.
    /// Open, ten rows and then 25 more at a time; folded, none, except a settled chat opened from
    /// search while it's open. Not there without the Dashboard backend that lists them.
    @ViewBuilder
    private func settledRegion(rows: [HermesSession], dividers: [String: SidebarRowDivider]) -> some View {
        @Bindable var settled = workspace.settled
        // Nothing settled yet: no region, as Working with nothing running.
        if (settled.isAvailable && settled.count > 0) || settled.revealed != nil {
            SidebarRegionHeader(
                title: String(localized: "Settled"),
                count: settled.list.total != nil ? settled.count : nil,
                isExpanded: $settled.isExpanded,
                showsActivity: settled.hasActivity
            )
            ForEach(Array(rows.enumerated()), id: \.element.stableID) { index, session in
                let nextID = rows.indices.contains(index + 1) ? rows[index + 1].stableID : nil
                settledRow(session)
                    .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none,
                                       currentID: session.stableID, nextID: nextID, workspace: workspace)
            }
            if settled.isExpanded {
                // A reload keeps the rows it has (`SettledChats.reload`): the skeleton is only for
                // a first page nothing sits behind, or it would flash the region on every refresh.
                if settled.isLoading && settled.rows.isEmpty {
                    SkeletonRows(count: 2)
                        .padding(.vertical, 4)
                        .modifier(SidebarRowInsets())
                } else if settled.list.hasMore {
                    SettledMoreRow(settled: settled)
                }
            }
        }
    }

    /// Whether Settled has a header to draw, folded or open.
    private var settledHeaderShown: Bool {
        guard let settled = workspace.settled else { return false }
        return (settled.isAvailable && settled.count > 0) || settled.revealed != nil
    }

    /// Settled's rows as the list shows them: open, its pages; folded, only a settled chat revealed
    /// from search, if one is. The revealed chat is first when its page doesn't hold it.
    private var settledShownRows: [HermesSession] {
        guard let settled = workspace.settled else { return [] }
        var rows = settled.isExpanded ? settled.rows : []
        if let revealed = settled.revealed, !rows.contains(where: { $0.stableID == revealed.stableID }) {
            rows.insert(revealed, at: 0)
        }
        return rows
    }

    /// A settled chat reads like a Main row — the same face, title and line three — because it is
    /// one of the person's chats (`docs/inbox.md` §2a). Under the pointer its state gives way to
    /// Un-settle, the way a Main row's gives way to Settle.
    @ViewBuilder
    private func settledRow(_ session: HermesSession) -> some View {
        SessionRow(session: session, workspace: workspace, hoverAction: .unsettle { unsettle(session) })
            .contextMenu {
                Button("Un-settle", systemImage: "tray.and.arrow.up") { unsettle(session) }
                Divider()
                Button("Rename…", systemImage: "pencil") {
                    renameText = session.title ?? ""
                    renaming = session
                }
                Button("Auto-name", systemImage: "wand.and.rays") {
                    autoName(session)
                }
                .disabled(!workspace.canAutoName(session))
                Button("Copy Session ID", systemImage: "number") { Pasteboard.copy(session.id) }
                Divider()
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = session }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Un-settle", systemImage: "tray.and.arrow.up") { unsettle(session) }
                    .tint(Theme.swipeAction)
            }
            #if os(macOS)
            .accessibilityAction(named: Text("Un-settle")) { unsettle(session) }
            #endif
    }

    // MARK: Snoozed (`docs/inbox.md` §2a Snoozed)

    /// Snoozed: set-aside chats, the soonest back on top, between Working and Settled. Folded, it
    /// still counts them; a snoozed chat opened from search shows even then. Absent when no plugin
    /// answered for the profile, or nothing is set aside.
    @ViewBuilder
    private func snoozedRegion(rows: [HermesSession], dividers: [String: SidebarRowDivider]) -> some View {
        @Bindable var snoozed = workspace.snoozed
        SidebarRegionHeader(title: String(localized: "Snoozed"), count: snoozedCount,
                            isExpanded: $snoozed.isExpanded, showsActivity: snoozed.hasActivity)
        ForEach(Array(rows.enumerated()), id: \.element.stableID) { index, session in
            let nextID = rows.indices.contains(index + 1) ? rows[index + 1].stableID : nil
            snoozedRow(session)
                .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none,
                                   currentID: session.stableID, nextID: nextID, workspace: workspace)
        }
    }

    /// Whether Snoozed has a header to draw, folded or open.
    private var snoozedRegionShown: Bool {
        snoozedCount > 0
    }

    /// The region's count: its rows the filter holds, plus a chat opened from search that the
    /// filter leaves out (`docs/inbox.md` §5).
    private var snoozedCount: Int {
        let listed = workspace.inboxSections.snoozed
        guard let revealed = workspace.snoozed.revealed else { return listed.count }
        return listed.count + (listed.contains { $0.stableID == revealed.stableID } ? 0 : 1)
    }

    /// Snoozed's rows as the list shows them: open, all of them; folded, only a snoozed chat
    /// revealed from search, if one is. The revealed chat is first when the list doesn't hold it.
    private var snoozedShownRows: [HermesSession] {
        var rows = workspace.snoozed.isExpanded ? workspace.inboxSections.snoozed : []
        if let revealed = workspace.snoozed.revealed, !rows.contains(where: { $0.stableID == revealed.stableID }) {
            rows.insert(revealed, at: 0)
        }
        return rows
    }

    /// A snoozed chat reads like a Main row, with its countdown at the line's end in place of the
    /// state. Under the pointer its state gives way to Un-snooze, and its menu can change the
    /// countdown.
    @ViewBuilder
    private func snoozedRow(_ session: HermesSession) -> some View {
        SessionRow(session: session, workspace: workspace,
                   hoverAction: .unsnooze { unSnooze(session) },
                   trailingText: SnoozedTimeText.short(for: session, workspace: workspace))
            .contextMenu {
                Button("Un-snooze", systemImage: "bell") { unSnooze(session) }
                Menu("Change Snooze", systemImage: "clock.arrow.circlepath") {
                    SnoozeMenuContent(workspace: workspace, session: session, isChange: true,
                                      onPick: { setSnooze(session, duration: $0, isChange: true) },
                                      onCustom: { customSnooze = SnoozeCustom(session: session, isChange: true) })
                }
                .disabled(!workspace.snoozed.canWrite(session))
                Divider()
                Button("Rename…", systemImage: "pencil") {
                    renameText = session.title ?? ""
                    renaming = session
                }
                Button("Auto-name", systemImage: "wand.and.rays") {
                    autoName(session)
                }
                .disabled(!workspace.canAutoName(session))
                Button("Copy Session ID", systemImage: "number") { Pasteboard.copy(session.id) }
                Divider()
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = session }
            }
            // One phase: the menu alone, no swipe (`docs/inbox.md` §2a Snoozed).
            .accessibilityAction(named: Text("Un-snooze")) { unSnooze(session) }
    }

    private func unSnooze(_ session: HermesSession) {
        Task { await run { try await workspace.unSnooze(session) } }
    }

    /// A menu pick sets the countdown, or changes a snoozed chat's (`docs/inbox.md` §5 Snooze).
    private func setSnooze(_ session: HermesSession, duration: SnoozeDuration, isChange: Bool) {
        guard let until = duration.until(from: .now) else {
            setSnooze(session, until: nil, isChange: isChange)
            return
        }
        setSnooze(session, until: until, isChange: isChange)
    }

    private func setSnooze(_ session: HermesSession, until: Date?, isChange: Bool) {
        Task {
            await run {
                if isChange {
                    try await workspace.changeSnoozeDuration(session, until: until)
                } else {
                    try await workspace.snooze(session, until: until)
                }
            }
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: HermesSession) -> some View {
        if workspace.waitingChat(forKey: session.stableID) != nil {
            waitingRow(session)
        } else {
            listedRow(session)
        }
    }

    /// A new chat whose first message waits for the gateway (`docs/chat.md` §4): nothing to mark,
    /// pin or archive on Hermes yet, so Delete is all it offers.
    @ViewBuilder
    private func waitingRow(_ session: HermesSession) -> some View {
        SessionRow(session: session, workspace: workspace)
            .contextMenu {
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = session }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = session }
            }
            // VoiceOver on iPhone and iPad already offers the swipe actions as the row's actions.
            #if os(macOS)
            .accessibilityAction(named: Text("Delete")) { deleting = session }
            #endif
    }

    @ViewBuilder
    private func listedRow(_ session: HermesSession) -> some View {
        let key = session.stableID
        let isUnread = workspace.unread.badge(for: key).isUnread || workspace.unread.readMark(for: key) == .markedUnread
        let muted = workspace.unread.isMuted(key)
        SessionRow(session: session, workspace: workspace, hoverAction: .settle { archive(session) })
            .contextMenu { contextMenu(for: session) }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button(isUnread ? "Read" : "Unread", systemImage: isUnread ? "envelope.open" : "envelope.badge") { toggleRead(key, isUnread: isUnread) }
                    .tint(Theme.swipeAction)
                Button(session.pinned ? "Unpin" : "Pin", systemImage: session.pinned ? "pin.slash" : "pin") { togglePin(session) }
                    .tint(Theme.swipeActionQuiet)
            }
            // Settle first: a full swipe settles (`docs/inbox.md` §5).
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Settle", systemImage: "tray.and.arrow.down") { archive(session) }
                    .tint(Theme.swipeAction)
                Button(muted ? "Unmute" : "Mute", systemImage: muted ? "bell" : "bell.slash") { toggleMute(key, muted: muted) }
                    .tint(Theme.swipeActionQuiet)
            }
            // VoiceOver on iPhone and iPad already offers the swipe actions as the row's actions.
            #if os(macOS)
            .accessibilityAction(named: isUnread ? Text("Mark as Read") : Text("Mark as Unread")) { toggleRead(key, isUnread: isUnread) }
            .accessibilityAction(named: session.pinned ? Text("Unpin") : Text("Pin")) { togglePin(session) }
            .accessibilityAction(named: muted ? Text("Unmute") : Text("Mute")) { toggleMute(key, muted: muted) }
            .accessibilityAction(named: Text("Settle")) { archive(session) }
            #endif
    }

    private func toggleRead(_ key: String, isUnread: Bool) {
        if isUnread { workspace.unread.markRead(key) } else { workspace.unread.markUnread(key) }
    }

    private func togglePin(_ session: HermesSession) {
        Task { await run { try await workspace.setPinned(session, !session.pinned) } }
    }

    /// Swiped: until turned back on (a swipe undoes it); the menu offers the shorter ones.
    private func toggleMute(_ key: String, muted: Bool) {
        if muted { workspace.unread.unmute(key) } else { workspace.unread.mute(key, for: .untilTurnedOff) }
    }

    /// Settle: Hermes archives it, and it moves to Settled.
    private func archive(_ session: HermesSession) {
        Task { await run { try await workspace.archive(session) } }
    }

    private func unsettle(_ session: HermesSession) {
        Task { await run { try await workspace.unarchive(session) } }
    }

    @ViewBuilder
    private func contextMenu(for session: HermesSession) -> some View {
        let key = session.stableID
        let isUnread = workspace.unread.badge(for: key).isUnread || workspace.unread.readMark(for: key) == .markedUnread
        Button(isUnread ? "Mark as Read" : "Mark as Unread", systemImage: isUnread ? "envelope.open" : "envelope.badge") {
            toggleRead(key, isUnread: isUnread)
        }
        Button(session.pinned ? "Unpin" : "Pin", systemImage: session.pinned ? "pin.slash" : "pin") {
            togglePin(session)
        }
        MuteMenu(unread: workspace.unread, key: key)
        Divider()
        Button("Rename…", systemImage: "pencil") {
            renameText = session.title ?? ""
            renaming = session
        }
        Button("Auto-name", systemImage: "wand.and.rays") {
            autoName(session)
        }
        .disabled(!workspace.canAutoName(session))
        if workspace.capabilities?.features.sessionFork != false {
            Button("Branch", systemImage: "arrow.triangle.branch") {
                Task { await run { try await workspace.fork(session) } }
            }
        }
        // Checkpoints live on the gateway's socket (Bot Mode).
        if workspace.roster?.isConnected == true {
            Button("Checkpoints…", systemImage: "clock.arrow.circlepath") {
                workspace.showCheckpoints(for: session)
            }
        }
        Button("Copy Session ID", systemImage: "number") {
            Pasteboard.copy(session.id)
        }
        Divider()
        // Snooze (`docs/inbox.md` §5 Snooze): the one place a chat is set aside for a while. Greyed
        // where the gateway's plugin can't take it.
        Menu("Snooze", systemImage: "moon.zzz") {
            SnoozeMenuContent(workspace: workspace, session: session,
                              onPick: { setSnooze(session, duration: $0, isChange: false) },
                              onCustom: { customSnooze = SnoozeCustom(session: session) })
        }
        .disabled(!workspace.snoozed.canWrite(session))
        // Every platform: the menu is how a Mac and iPad settle (with ⇧⌘S for the open chat).
        Button("Settle", systemImage: "tray.and.arrow.down") {
            archive(session)
        }
        Button("Delete…", systemImage: "trash", role: .destructive) {
            deleting = session
        }
    }

    // MARK: States

    @ViewBuilder
    private var stateView: some View {
        if isSearching {
            if workspace.search.isEmpty {
                SearchEmptyState(search: workspace.search)
            }
        } else if workspace.scopeHoldsNothing {
            if !hasChats(in: workspace.selectedProfile) {
                CaughtUpState(profile: workspace.selectedProfile)
            } else {
                // The gateway has chats, none of them from the sources picked (`docs/inbox.md` §5), so
                // that is what Unread or Needs You on top of it shows too.
                CaughtUpState(sources: ())
            }
        } else if workspace.inboxScope.narrowsMain {
            if workspace.inboxSessions.isEmpty {
                CaughtUpState(scope: workspace.inboxScope)
            }
        } else if workspace.allSessions.isEmpty, !workspace.isLoadingSessions {
            // Nothing at all, runs included: on a gateway with only runs, Scheduled Tasks lists them.
            switch workspace.connection {
            case .online:
                SidebarState(
                    symbol: "bubble.left.and.bubble.right",
                    title: String(localized: "No chats yet"),
                    message: String(localized: "Your conversations with \(workspace.bot.name) appear here, including ones from Telegram, Discord and the CLI.")
                )
            case .connecting, .idle:
                SidebarState(isLoading: true, title: String(localized: "Connecting to \(workspace.bot.name)…"))
            case .failed(let error):
                SidebarState(
                    symbol: "wifi.slash",
                    title: String(localized: "Can't reach \(workspace.bot.name)"),
                    message: error.errorDescription,
                    actionTitle: String(localized: "Retry")
                ) {
                    Task { await workspace.connect() }
                }
            }
        }
    }

    // MARK: Actions

    private func refresh() async {
        await workspace.refreshSessions()
    }

    private func commitRename() {
        guard let session = renaming else { return }
        let title = renameText
        Task { await run { try await workspace.rename(session, to: title) } }
    }

    private func autoName(_ session: HermesSession) {
        Task { await run { try await workspace.autoName(session) } }
    }

    private func delete(_ session: HermesSession) {
        Task { await run { try await workspace.delete(session) } }
    }

    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
        } catch {
            actionError = error as? HermesError ?? .invalidResponse(error.localizedDescription)
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })
    }

    /// Whether any chat in the list ran in the profile. Read only while the list holds nothing, so
    /// the walk never runs as rows draw.
    private func hasChats(in profile: String) -> Bool {
        let home = workspace.bot.profileName
        return workspace.allSessions.contains { ProfileRows.profileName(of: $0, home: home) == profile }
    }
}

/// Injects `SidebarHoverModel` and attaches its reset points (`F-P0-1`) plus profile-change
/// hooks (`F-P1-4`, `F-P1-5`) without bloating `SidebarView.body`'s modifier chain.
private struct SidebarHoverResets: ViewModifier {
    let workspace: BotWorkspace
    let hoverModel: SidebarHoverModel
    let appearsActive: Bool

    func body(content: Content) -> some View {
        content
            .environment(hoverModel)
            .onHover { hovering in
                if !hovering { hoverModel.clear() }
            }
            .onChange(of: appearsActive) { _, active in
                if !active { hoverModel.clear() }
            }
            .onScrollPhaseChange { _, phase in
                if phase != .idle { hoverModel.clear() }
            }
            .onChange(of: workspace.selectedProfile) {
                hoverModel.clear()
                workspace.settled.profileChanged()
                workspace.search.profileChanged()
            }
            .onChange(of: workspace.workingExpanded) { hoverModel.clear() }
            .onChange(of: workspace.snoozed.isExpanded) { hoverModel.clear() }
            .onChange(of: workspace.settled.isExpanded) { hoverModel.clear() }
    }
}

/// A chat in the list. It reads the selection and its state itself, so picking a chat redraws
/// rows, not the whole sidebar.
private struct SessionRow: View {
    let session: HermesSession
    let workspace: BotWorkspace
    var hoverAction: ChatRowHoverAction?
    var trailingText: String?

    var body: some View {
        let item = SidebarItem.session(session.stableID)
        let isSelected = workspace.selection == item
        SidebarRow(isSelected: isSelected, height: SidebarMetrics.chatRowHeight, hoverID: session.stableID) {
            workspace.pick(item)
        } label: {
            SidebarChatRow(session: session, workspace: workspace, hoverAction: hoverAction,
                           trailingText: trailingText)
        }
        #if DEBUG
        .onAppear { LaunchTrace.mark("first chat row on screen (\(workspace.sessions.count) chats)", id: "first chat row") }
        #endif
    }
}

#if os(macOS)
private struct SidebarCollapseButton: View {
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
        .onHover { isHovered = $0 }
        .onDisappear { isHovered = false }
        .onChange(of: appearsActive) { _, active in
            if !active { isHovered = false }
        }
        .accessibilityLabel("Hide Sidebar")
        .help("Hide Sidebar (⌃⌘S)")
    }
}
#endif

/// All Bots, Tasks, Skills: reads the selection itself, like `SessionRow`.
private struct DestinationRow: View {
    let workspace: BotWorkspace
    let title: LocalizedStringKey
    let symbol: String
    let item: SidebarItem?
    var shortcut: String?

    var body: some View {
        SidebarNavRow(title: title, symbol: symbol, isSelected: workspace.selection == item, shortcut: shortcut) {
            workspace.pick(item)
        }
    }
}

/// The gateways to switch between, then Add Gateway, Pair a Device and Edit Gateways.
struct GatewayMenuContent: View {
    let workspace: BotWorkspace
    @Environment(AppModel.self) private var app
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(\.displayScale) private var displayScale
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        Section("Hermes Gateways") {
            ForEach(app.bots) { bot in
                // This window's gateway: switching here leaves the other windows on theirs.
                Toggle(isOn: Binding(get: { bot.id == workspace.id }, set: { if $0 { app.select(bot.id, in: router?.windowID) } })) {
                    Label {
                        Text(bot.name)
                        Text(subtitle(for: bot))
                    } icon: {
                        GatewayAvatarImage(bot: bot, scale: displayScale)
                    }
                }
            }
        }
        Divider()
        Button("Add Gateway…", systemImage: "plus") {
            router?.sheet = .addGateway
        }
        Button("Pair a Device…", systemImage: "qrcode") {
            router?.sheet = .pairing(workspace.bot.id)
        }
        Button("Edit Gateways…", systemImage: "gearshape") {
            #if os(macOS)
            openSettings()
            #else
            router?.sheet = .settings
            #endif
        }
    }

    /// Connection state for this window's server; the address for the others.
    private func subtitle(for bot: BotConfiguration) -> String {
        guard bot.id == workspace.id else { return bot.displayAddress }
        if bot.isAwaitingBackendMigration {
            return String(localized: "Update server address")
        }
        return switch workspace.connection {
        case .online: String(localized: "Connected")
        case .connecting, .idle: String(localized: "Connecting…")
        case .failed: String(localized: "Offline")
        }
    }
}

#if os(iOS)
/// iPhone's list screen: the gateway as the large title, the connection under it (from AX1 up the
/// list's first row says it instead, `ConnectionStatusPlacement`), the gateway menu
/// leading the top bar, search in the bottom bar, and the unread count on the back button of what
/// is pushed over it (`docs/design-to-swiftui.md` §6).
private struct CompactListChrome: ViewModifier {
    @Bindable var workspace: BotWorkspace
    let isCompact: Bool
    let statusPlacement: ConnectionStatusPlacement
    let prompt: String
    var searchFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if isCompact {
            content
                .navigationTitle(workspace.bot.name)
                .navigationBarTitleDisplayMode(.large)
                // The system draws the subtitle on one line, so at the accessibility sizes it would
                // stop mid-word: it stays empty there and the list's first row says it in full.
                .navigationSubtitle(statusPlacement.showsSubtitle ? ConnectionStatus(workspace).line : "")
                // A large title shows no menu mark and opens nothing until it collapses, so the
                // switcher is a button of its own; the collapsed title opens the same menu.
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { GatewayToolbarMenu(workspace: workspace) }
                }
                .toolbarTitleMenu { GatewayMenuContent(workspace: workspace) }
                .searchable(text: $workspace.searchText, prompt: prompt)
                .searchFocused(searchFocused)
                .background {
                    BackButtonCount(count: workspace.unread.unreadElsewhere)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                    GatewayMenuHint(gateway: workspace.bot.name)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
        } else {
            content
        }
    }
}

/// iPhone's gateway switcher: a system toolbar menu with the `server.rack` symbol, so it shows at
/// rest as a glass button and keeps its size at the largest text sizes. It holds the same menu as
/// the iPad and Mac header, and with one gateway shows it checked above Add, Pair and Manage.
private struct GatewayToolbarMenu: View {
    let workspace: BotWorkspace

    var body: some View {
        Menu {
            GatewayMenuContent(workspace: workspace)
        } label: {
            Label(workspace.bot.name, systemImage: "server.rack")
        }
        .accessibilityLabel(Text("Gateway, \(workspace.bot.name)"))
        .accessibilityIdentifier("sidebar.gatewayMenu")
    }
}

/// The system back button over a pushed chat counts the unread chats it goes back to
/// (`docs/design-to-swiftui.md` §6), as Mail and Messages do. SwiftUI has no say over the back
/// button's title, so this sets it on the list's own navigation item; the button stays the
/// system's, with its swipe. With nothing unread it shows the chevron alone.
private struct BackButtonCount: UIViewControllerRepresentable {
    let count: Int

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.count = count
        probe.apply()
    }

    final class Probe: UIViewController {
        var count = 0

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        func apply() {
            guard let item = navigationScreen?.navigationItem else { return }
            if count > 0 {
                let title = count.formatted()
                guard item.backBarButtonItem?.title != title else { return }
                let button = UIBarButtonItem(title: title, style: .plain, target: nil, action: nil)
                button.accessibilityLabel = String(localized: "Back, \(count) unread")
                item.backBarButtonItem = button
                item.backButtonDisplayMode = .default
            } else if item.backBarButtonItem != nil || item.backButtonDisplayMode != .minimal {
                item.backBarButtonItem = nil
                item.backButtonDisplayMode = .minimal
            }
        }
    }
}

/// VoiceOver's hint for the gateway menu. SwiftUI hands a toolbar menu's label and identifier to
/// its bar button but drops its hint (and its help text), and clears one set on the bar button
/// item, so this sets it on the button the navigation bar draws, found by the menu's identifier.
/// The bar builds that button again whenever SwiftUI hands it new items, so the hint goes back on
/// each time, once the bar has laid the new button out.
private struct GatewayMenuHint: UIViewControllerRepresentable {
    /// Unused by the probe itself: a new gateway is what makes SwiftUI hand the bar new items, and
    /// passing it here runs `updateUIViewController` then, so the hint goes back on.
    let gateway: String

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.applySoon()
    }

    final class Probe: UIViewController {
        private weak var observedItem: UINavigationItem?
        private var itemsObservation: NSKeyValueObservation?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applySoon()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applySoon()
        }

        func applySoon() {
            Task { @MainActor [weak self] in self?.apply() }
        }

        private func apply() {
            guard let screen = navigationScreen, let bar = screen.navigationController?.navigationBar else { return }
            // On a cold launch the probe joins the hierarchy before its screen joins the navigation
            // controller, so the items are watched from the first time the screen's item is found.
            if observedItem !== screen.navigationItem {
                observedItem = screen.navigationItem
                itemsObservation = screen.navigationItem.observe(\.leadingItemGroups) { [weak self] _, _ in
                    Task { @MainActor in self?.applySoon() }
                }
            }
            bar.layoutIfNeeded()
            guard let button = bar.descendant(identified: "sidebar.gatewayMenu") else {
                #if DEBUG
                // No UI test can read a hint, so a bar that no longer carries the menu's identifier
                // on the button it draws shows up here, rather than as VoiceOver going quiet. A chat
                // pushed over the list takes the bar, and the menu with it, so that isn't counted.
                if bar.topItem === screen.navigationItem {
                    Logger(subsystem: "co.caffeinatedcode.hermes", category: "sidebar")
                        .debug("The gateway menu's bar button wasn't found; its VoiceOver hint is missing")
                }
                #endif
                return
            }
            button.accessibilityHint = String(localized: "Switches gateways, or adds or pairs one.")
        }
    }
}

private extension UIViewController {
    /// The screen the navigation controller holds: the first ancestor, or self, whose parent it is.
    var navigationScreen: UIViewController? {
        var screen: UIViewController? = self
        while let current = screen, !(current.parent is UINavigationController) {
            screen = current.parent
        }
        return screen
    }
}

private extension UIView {
    func descendant(identified identifier: String) -> UIView? {
        if accessibilityIdentifier == identifier { return self }
        for subview in subviews {
            if let match = subview.descendant(identified: identifier) { return match }
        }
        return nil
    }
}
#endif

/// A gateway's avatar as an image, for menus (which only draw images and symbols). Drawn with
/// Core Graphics: rendering a SwiftUI view while SwiftUI builds the menu wedges the display.
private struct GatewayAvatarImage: View {
    let bot: BotConfiguration
    let scale: CGFloat

    var body: some View {
        GatewayAvatarRasterizer.image(for: BotAccent(rawValue: bot.accent) ?? .graphite, scale: scale)
    }
}

enum GatewayAvatarRasterizer {
    private static var cache: [String: Image] = [:]

    static func image(for accent: BotAccent, size: CGFloat = 22, scale: CGFloat) -> Image {
        let key = "\(accent.rawValue)-\(scale)"
        if let cached = cache[key] { return cached }
        let image = draw(accent, size: size, scale: scale)
        cache[key] = image
        return image
    }

    private static func paint(_ context: CGContext, accent: BotAccent, size: CGFloat, top: CGColor, bottom: CGColor, flipped: Bool) {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        context.addEllipse(in: rect)
        context.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1]) {
            let start = CGPoint(x: size / 2, y: flipped ? size : 0)
            let end = CGPoint(x: size / 2, y: flipped ? 0 : size)
            context.drawLinearGradient(gradient, start: start, end: end, options: [])
        }
        let wing = size * 0.56
        var transform = flipped
            ? CGAffineTransform(translationX: 0, y: size).scaledBy(x: 1, y: -1)
            : .identity
        if let path = HermesMarkPath.path(in: CGRect(x: (size - wing) / 2, y: (size - wing) / 2, width: wing, height: wing)).copy(using: &transform) {
            context.addPath(path)
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillPath()
    }

    private static func draw(_ accent: BotAccent, size: CGFloat, scale: CGFloat) -> Image {
        #if os(macOS)
        // Drawn now, into a bitmap: an NSImage drawing handler runs whenever and on whatever
        // thread the image is drawn (menus draw off main), and this one is main-actor code.
        let pixels = max(1, Int((size * max(scale, 2)).rounded()))
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return Image(systemName: "circle.fill") }
        context.scaleBy(x: CGFloat(pixels) / size, y: CGFloat(pixels) / size)
        paint(context, accent: accent, size: size,
              top: NSColor(accent.color).cgColor, bottom: NSColor(accent.deep).cgColor, flipped: true)
        guard let cgImage = context.makeImage() else { return Image(systemName: "circle.fill") }
        return Image(nsImage: NSImage(cgImage: cgImage, size: NSSize(width: size, height: size)))
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { context in
            paint(context.cgContext, accent: accent, size: size,
                  top: UIColor(accent.color).cgColor, bottom: UIColor(accent.deep).cgColor, flipped: false)
        }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal))
        #endif
    }
}

/// How the gateway (and in Bots mode, Bot Mode) is doing: a status dot and one line. Shown in the
/// compact iOS list at accessibility text sizes.
struct ConnectionStatusLabel: View {
    let workspace: BotWorkspace

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // The Mac's footer line is `.subheadline` (11 pt there, `.footnote` is 10), as the priority
    // notice above it (`docs/setup.md` §4.17); iPhone and iPad keep `.footnote`.
    #if os(macOS)
    private static let font = Font.subheadline
    /// How far the middle of the line sits above its baseline (0.355 em of SF at 11 pt), so the
    /// dot centres on the first line when the line wraps.
    @ScaledMetric(relativeTo: .subheadline) private var firstLineMiddle: CGFloat = 3.9
    #else
    private static let font = Font.footnote
    /// How far the middle of a footnote line sits above its baseline (0.355 em of SF at 13 pt), so
    /// the dot centres on the first line when the line wraps.
    @ScaledMetric(relativeTo: .footnote) private var firstLineMiddle: CGFloat = 4.6
    #endif

    var body: some View {
        let status = ConnectionStatus(workspace)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // The line wraps between words rather than stopping at "Connecte…", with the
                // larger dot beside its first line, not the middle of the block
                // (`docs/design-to-swiftui.md` §6). The guide may run off the main actor, so it
                // takes the offset as a value.
                let middle = firstLineMiddle
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    StatusDot(color: status.color, size: 11)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + middle }
                    Text(status.line)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    StatusDot(color: status.color)
                    Text(status.line)
                }
                .lineLimit(1)
            }
        }
        .font(Self.font)
        .foregroundStyle(Theme.secondaryText)
        .accessibilityElement(children: .combine)
    }
}

/// How the gateway (and in Bots mode, Bot Mode) is doing, said two ways from one mapping: the
/// sidebar's one line, and Settings' short word with a detail for the address line.
struct ConnectionStatus {
    let color: Color
    /// The sidebar's line.
    let line: String
    /// Settings' short word beside the dot.
    let title: String
    /// What Settings adds to the address line: the version, or why it's slow.
    let detail: String?

    init(_ workspace: BotWorkspace) {
        if workspace.bot.isAwaitingBackendMigration {
            self.init(
                color: Theme.warning,
                line: String(localized: "Update server address"),
                title: String(localized: "Update needed"),
                detail: String(localized: "Backend address needed")
            )
            return
        }
        if workspace.sidebarMode == .bots, let roster = workspace.roster {
            self.init(roster: roster, botName: workspace.bot.name, hasLegacyChats: workspace.hasLegacyAPIKey)
        } else {
            self.init(gateway: workspace)
        }
    }

    private init(color: Color, line: String, title: String, detail: String? = nil) {
        self.color = color
        self.line = line
        self.title = title
        self.detail = detail
    }

    private init(gateway workspace: BotWorkspace) {
        switch workspace.connection {
        case .online where workspace.isBusy:
            // Its Mac is overloaded: everything still works, only slowly.
            self.init(color: Theme.warning, line: String(localized: "Connected · busy, replies are slow"),
                      title: String(localized: "Busy"), detail: String(localized: "replies are slow"))
        case .online(let version):
            self.init(online: version)
        case .connecting where workspace.isBusy:
            self.init(color: Theme.warning, line: String(localized: "Waiting for a busy Mac…"),
                      title: String(localized: "Waiting…"), detail: String(localized: "its Mac is busy"))
        case .connecting, .idle:
            self.init(color: Theme.warning, line: String(localized: "Connecting…"), title: String(localized: "Connecting…"))
        case .failed(.server(401, "needs_sign_in", _)):
            self.init(color: Theme.warning, line: String(localized: "Sign-in needed"), title: String(localized: "Sign-in needed"))
        case .failed:
            self.init(color: Theme.danger, line: String(localized: "Offline"), title: String(localized: "Offline"))
        }
    }

    private init(roster: BotRoster, botName: String, hasLegacyChats: Bool) {
        switch roster.state {
        case .online where roster.isBusy:
            self.init(color: Theme.warning, line: String(localized: "\(botName) is busy · Bots are slow"),
                      title: String(localized: "Busy"), detail: String(localized: "Bots are slow"))
        case .online(let version):
            self.init(online: version)
        case .connecting, .idle:
            if roster.isBusy {
                self.init(color: Theme.warning, line: String(localized: "\(botName) is busy · Bots will catch up"),
                          title: String(localized: "Busy"), detail: String(localized: "Bots will catch up"))
            } else {
                let title = roster.hasLoaded ? String(localized: "Reconnecting…") : String(localized: "Connecting…")
                self.init(color: Theme.warning, line: title, title: title)
            }
        case .signInRequired:
            self.init(color: Theme.warning, line: String(localized: "Sign-in needed"), title: String(localized: "Sign-in needed"))
        case .failed:
            if hasLegacyChats {
                self.init(color: Theme.danger, line: String(localized: "Bots offline · chats still work"),
                          title: String(localized: "Bots offline"), detail: String(localized: "chats still work"))
            } else {
                self.init(color: Theme.danger, line: String(localized: "Offline"), title: String(localized: "Offline"))
            }
        }
    }

    private init(online version: String?) {
        self.init(color: Theme.success,
                  line: version.map { String(localized: "Connected · Hermes \($0)") } ?? String(localized: "Connected"),
                  title: String(localized: "Connected"),
                  detail: version.map { String(localized: "Hermes \($0)") })
    }
}

/// The search field at the top of the sidebar (iPad, Mac): slim paper-lifted rounded rectangle
/// (28 pt / r=8 on Mac, 36 pt / r=10 on iPad) with crisp blue focus border.
struct SearchField: View {
    @Binding var text: String
    var prompt = String(localized: "Search chats")
    /// Bumped to put the field in focus (⌥⌘F, Show All Results).
    var focusRequest = 0

    #if os(macOS)
    @Environment(\.appearsActive) private var appearsActive
    @State private var macFocused = false
    #else
    @FocusState private var focused: Bool
    #endif

    private var isEmphasized: Bool {
        #if os(macOS)
        (macFocused && appearsActive) || !text.isEmpty
        #else
        focused || !text.isEmpty
        #endif
    }

    private var cornerRadius: CGFloat {
        #if os(macOS)
        8
        #else
        10
        #endif
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(isEmphasized ? Theme.secondaryText : Theme.mutedMetaText)
            #if os(macOS)
            MacSearchField(
                text: $text,
                prompt: prompt,
                font: .systemFont(ofSize: 12.5),
                focusRequest: focusRequest,
                onFocusChange: { macFocused = $0 }
            )
            #else
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($focused)
                .onChange(of: focusRequest) { focused = true }
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            #endif
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            } else {
                #if os(macOS)
                if !(macFocused && appearsActive) {
                    Text(verbatim: "⌥⌘F")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.placeholderText)
                        .allowsHitTesting(false)
                }
                #endif
            }
        }
        #if os(macOS)
        .font(.system(size: 12.5))
        .padding(.horizontal, 8)
        .frame(height: 28)
        #else
        .font(.subheadline)
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        #endif
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isEmphasized ? Theme.searchFieldFillFocused : Theme.searchFieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    isEmphasized ? Theme.link.opacity(0.45) : Theme.hairline,
                    lineWidth: isEmphasized ? 1 : 0.5
                )
        )
        .animation(.easeOut(duration: 0.12), value: isEmphasized)
    }
}

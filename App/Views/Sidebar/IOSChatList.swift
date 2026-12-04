#if os(iOS)
import HermesKit
import SwiftUI

/// The Chat tab's first screen: the product name and the gateway beside it, then the inbox
/// regions from `BotWorkspace.inboxSections` — Pinned and Main, Working while something runs,
/// Settled (`docs/inbox.md` §2a). The same snapshot and paging as the split view's sidebar, so a
/// long history costs no more here than there.
struct IOSChatList: View {
    @Bindable var workspace: BotWorkspace

    /// Until the window is on screen the list shows one screenful, so it draws without laying out
    /// every kept chat first (`docs/inbox.md` §1).
    @State private var isFirstFrame = true
    /// The search page: the same `workspace.search` the sidebar searches with, over the list.
    @State private var showsSearch = false
    @State private var renaming: HermesSession?
    @State private var renameText = ""
    @State private var deleting: HermesSession?
    @State private var actionError: HermesError?
    /// The custom snooze being set: a date and time from the menu's "Custom…".
    @State private var customSnooze: SnoozeCustom?

    var body: some View {
        List {
            sessionSections
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .environment(\.defaultMinListRowHeight, 10)
        .environment(\.sidebarShowsSelection, false)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .overlay { stateView }
        .refreshable { await workspace.refreshSessions() }
        .onAppear { workspace.activity.listAppeared() }
        .onDisappear { workspace.activity.listDisappeared() }
        .task {
            isFirstFrame = false
        }
        .modifier(ArchivedToast(workspace: workspace, bottomPadding: 8) { actionError = $0 })
        .fullScreenCover(isPresented: $showsSearch) {
            IOSSearchPage(workspace: workspace)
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

    // MARK: Header

    /// "Hermes", the gateway's connection beside it, and the search button; under them the two
    /// filters, the profile and the sources (`mockup-v2.html`).
    private var header: some View {
        let status = ConnectionStatus(workspace)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("Hermes")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(workspace.bot.name)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(status.line)
                Spacer(minLength: 8)
                Button("Search", systemImage: "magnifyingglass") {
                    showsSearch = true
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.circle)
                .glassButton()
                .accessibilityIdentifier("chat.search")
            }
            HStack(spacing: 8) {
                ProfileScopeFilter(workspace: workspace)
                SourceScopeFilter(workspace: workspace)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .background(Theme.canvas)
    }

    // MARK: Sessions

    @ViewBuilder
    private var sessionSections: some View {
        let sections = workspace.inboxSections
        let top = sections.pinned + sections.main
        let listed = ChatListSnapshot.listed(top, firstFrame: isFirstFrame)
        let isWhole = listed.count == top.count
        let hasMarkAll = isWhole && workspace.inboxScope.unreadOnly && !top.isEmpty
        let hasWorking = isWhole && !sections.working.isEmpty
        let hasSnoozed = isWhole && snoozedRegionShown
        let hasSettled = isWhole && settledRegionShown
        let pinnedCount = min(listed.count, sections.pinned.count)
        let dividers = topDividers(of: Array(listed), pinnedCount: pinnedCount, hasMarkAll: hasMarkAll,
                                   hasWorking: hasWorking, hasSnoozed: hasSnoozed, hasSettled: hasSettled)
        ForEach(listed, id: \.stableID) { session in
            sessionRow(session)
                .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none)
        }
        if hasMarkAll {
            Button("Mark All as Read") {
                Task { await workspace.unread.markAllRead(workspace.unreadChatKeys) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.primaryText)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .modifier(SidebarRowInsets())
            .sidebarRowDivider(hasWorking || hasSnoozed || hasSettled ? .section : .none)
        }
        if hasWorking {
            InboxRegionHeader(title: String(localized: "Working"), count: sections.working.count, isExpanded: $workspace.workingExpanded)
                // Folded, the header itself ends the region; open, its last row does.
                .sidebarRowDivider(workspace.workingExpanded ? .none
                                   : (hasSnoozed || hasSettled ? .section : .none))
            if workspace.workingExpanded {
                let workingDividers = rowDividers(of: sections.working,
                                                  followedByAnotherRegion: hasSnoozed || hasSettled)
                ForEach(sections.working, id: \.stableID) { session in
                    sessionRow(session)
                        .sidebarRowDivider(workingDividers[session.stableID] ?? SidebarRowDivider.none)
                }
            }
        }
        if isWhole { snoozedRegion }
        if isWhole { settledRegion }
        // The next page loads from a row at the very end that draws nothing, as in the sidebar, so
        // no loading rows stand below Settled (`docs/inbox.md` §5 Paging).
        if isWhole, workspace.hasMoreSessions, !workspace.inboxScope.narrowsMain {
            Color.clear
                .frame(height: 1)
                .accessibilityHidden(true)
                .modifier(SidebarRowInsets())
                .task(id: workspace.nextSessionOffset) { await workspace.loadMoreSessions() }
        }
    }

    /// Where the line under a row goes (`docs/inbox.md` §10): every row has one, Pinned's last row
    /// and a region's last row get the stronger one where another region follows, and the list's
    /// last row has none.
    private func topDividers(of listed: [HermesSession], pinnedCount: Int,
                             hasMarkAll: Bool, hasWorking: Bool, hasSnoozed: Bool,
                             hasSettled: Bool) -> [String: SidebarRowDivider] {
        var plan = RowDividerPlan<String>()
        let pinned = listed.prefix(pinnedCount).map(\.stableID)
        let main = listed.dropFirst(pinned.count).map(\.stableID)
        // Pinned and Main are regions of their own, with no header between them.
        plan.add(pinned, boundary: main.isEmpty && hasMarkAll ? .line : .section)
        plan.add(main, boundary: hasMarkAll ? .line : .section)
        plan.isFollowedByContent = hasMarkAll || hasWorking || hasSnoozed || hasSettled
        return plan.dividers
    }

    /// Rows inside one region: a line between them, the stronger one on the last when another
    /// region follows, and none on the list's last row.
    private func rowDividers(of rows: [HermesSession], followedByAnotherRegion: Bool) -> [String: SidebarRowDivider] {
        var plan = RowDividerPlan<String>()
        plan.add(rows.map(\.stableID), boundary: .section)
        plan.isFollowedByContent = followedByAnotherRegion
        return plan.dividers
    }

    // MARK: Snoozed (`docs/inbox.md` §2a Snoozed)

    /// Snoozed: set-aside chats, the soonest back on top, between Working and Settled. Folded, it
    /// still counts them; a snoozed chat opened from search shows even then.
    @ViewBuilder
    private var snoozedRegion: some View {
        @Bindable var snoozed = workspace.snoozed
        if snoozedRegionShown {
            InboxRegionHeader(title: String(localized: "Snoozed"), count: snoozedCount,
                              isExpanded: $snoozed.isExpanded, showsActivity: snoozed.hasActivity)
                // Folded, the header itself ends the region; open, its last row does.
                .sidebarRowDivider(snoozed.isExpanded ? .none : (settledRegionShown ? .section : .none))
            let rows = snoozedShownRows
            let dividers = rowDividers(of: rows, followedByAnotherRegion: settledRegionShown)
            ForEach(rows, id: \.stableID) { session in
                snoozedRow(session)
                    .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none)
            }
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
    /// revealed from search, if one is.
    private var snoozedShownRows: [HermesSession] {
        var rows = workspace.snoozed.isExpanded ? workspace.inboxSections.snoozed : []
        if let revealed = workspace.snoozed.revealed, !rows.contains(where: { $0.stableID == revealed.stableID }) {
            rows.insert(revealed, at: 0)
        }
        return rows
    }

    /// A snoozed chat reads like a Main row, with its countdown at the line's end in place of the
    /// state; its menu can bring it back or change the countdown.
    @ViewBuilder
    private func snoozedRow(_ session: HermesSession) -> some View {
        SidebarRow(isSelected: false, height: InboxMetrics.botRowHeight) {
            workspace.pick(.session(session.stableID))
        } label: {
            IOSChatRow(session: session, workspace: workspace,
                       trailingText: SnoozedTimeText.short(for: session, workspace: workspace))
        }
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
        setSnooze(session, until: duration.until(from: .now), isChange: isChange)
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

    /// Whether the Settled region has a header to draw (`settledRegion`).
    private var settledRegionShown: Bool {
        guard let settled = workspace.settled else { return false }
        return (settled.isAvailable && settled.list.total != 0) || settled.revealed != nil
    }

    /// Settled's rows as the list shows them: open, its pages; folded, only a settled chat revealed
    /// from search, if one is. The revealed chat is first when its page doesn't hold it.
    private func settledRows(_ settled: SettledChats) -> [HermesSession] {
        var rows = settled.isExpanded ? settled.list.rows : []
        if let revealed = settled.revealed, !rows.contains(where: { $0.stableID == revealed.stableID }) {
            rows.insert(revealed, at: 0)
        }
        return rows
    }

    @ViewBuilder
    private var settledRegion: some View {
        @Bindable var settled = workspace.settled
        if settledRegionShown {
            InboxRegionHeader(title: String(localized: "Settled"), count: settled.list.total, isExpanded: $settled.isExpanded,
                              showsActivity: settled.hasActivity)
            let rows = settledRows(settled)
            let dividers = rowDividers(of: rows, followedByAnotherRegion: false)
            ForEach(rows, id: \.stableID) { session in
                settledRow(session)
                    .sidebarRowDivider(dividers[session.stableID] ?? SidebarRowDivider.none)
            }
            if settled.isExpanded {
                // A reload keeps the rows it has (`SettledChats.reload`): the skeleton is only for
                // a first page nothing sits behind, or it would flash the region on every refresh.
                if settled.isLoading && settled.list.rows.isEmpty {
                    SkeletonRows(count: 2)
                        .padding(.vertical, 4)
                        .modifier(SidebarRowInsets())
                } else if settled.list.hasMore {
                    SettledMoreRow(settled: settled)
                }
            }
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: HermesSession) -> some View {
        if workspace.waitingChat(forKey: session.stableID) != nil {
            row(session)
                .contextMenu {
                    Button("Delete…", systemImage: "trash", role: .destructive) { deleting = session }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = session }
                }
        } else {
            row(session)
                .contextMenu { contextMenu(for: session) }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button(isUnread(session) ? "Read" : "Unread",
                           systemImage: isUnread(session) ? "envelope.open" : "envelope.badge") {
                        toggleRead(session.stableID, isUnread: isUnread(session))
                    }
                    .tint(Theme.swipeAction)
                    Button(session.pinned ? "Unpin" : "Pin", systemImage: session.pinned ? "pin.slash" : "pin") {
                        togglePin(session)
                    }
                    .tint(Theme.swipeActionQuiet)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Settle", systemImage: "checkmark.circle") { archive(session) }
                        .tint(Theme.swipeAction)
                    Button(workspace.unread.isMuted(session.stableID) ? "Unmute" : "Mute",
                           systemImage: workspace.unread.isMuted(session.stableID) ? "bell" : "bell.slash") {
                        toggleMute(session.stableID, muted: workspace.unread.isMuted(session.stableID))
                    }
                    .tint(Theme.swipeActionQuiet)
                }
        }
    }

    private func row(_ session: HermesSession) -> some View {
        SidebarRow(isSelected: false, height: InboxMetrics.botRowHeight) {
            workspace.pick(.session(session.stableID))
        } label: {
            IOSChatRow(session: session, workspace: workspace)
        }
    }

    @ViewBuilder
    private func settledRow(_ session: HermesSession) -> some View {
        SettledRow(session: session, workspace: workspace)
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
    }

    // MARK: Row actions

    private func isUnread(_ session: HermesSession) -> Bool {
        workspace.unread.badge(for: session.stableID).isUnread
            || workspace.unread.readMark(for: session.stableID) == .markedUnread
    }

    private func toggleRead(_ key: String, isUnread: Bool) {
        if isUnread { workspace.unread.markRead(key) } else { workspace.unread.markUnread(key) }
    }

    private func togglePin(_ session: HermesSession) {
        Task { await run { try await workspace.setPinned(session, !session.pinned) } }
    }

    private func toggleMute(_ key: String, muted: Bool) {
        if muted { workspace.unread.unmute(key) } else { workspace.unread.mute(key, for: .untilTurnedOff) }
    }

    private func archive(_ session: HermesSession) {
        Task { await run { try await workspace.archive(session) } }
    }

    private func unsettle(_ session: HermesSession) {
        Task { await run { try await workspace.unarchive(session) } }
    }

    @ViewBuilder
    private func contextMenu(for session: HermesSession) -> some View {
        let key = session.stableID
        let unread = isUnread(session)
        Button(unread ? "Mark as Read" : "Mark as Unread", systemImage: unread ? "envelope.open" : "envelope.badge") {
            toggleRead(key, isUnread: unread)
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
        if workspace.roster?.isConnected == true {
            Button("Checkpoints…", systemImage: "clock.arrow.circlepath") {
                workspace.showCheckpoints(for: session)
            }
        }
        Button("Copy Session ID", systemImage: "number") { Pasteboard.copy(session.id) }
        Divider()
        // Snooze (`docs/inbox.md` §5 Snooze): greyed where the gateway's plugin can't take it.
        Menu("Snooze", systemImage: "moon.zzz") {
            SnoozeMenuContent(workspace: workspace, session: session,
                              onPick: { setSnooze(session, duration: $0, isChange: false) },
                              onCustom: { customSnooze = SnoozeCustom(session: session) })
        }
        .disabled(!workspace.snoozed.canWrite(session))
        Button("Settle", systemImage: "checkmark.circle") { archive(session) }
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = session }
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

    // MARK: States

    @ViewBuilder
    private var stateView: some View {
        if workspace.scopeHoldsNothing {
            if let profile = workspace.inboxScope.profile, workspace.listsEveryProfile, !hasChats(in: profile) {
                CaughtUpState(profile: profile)
            } else {
                CaughtUpState(sources: ())
            }
        } else if workspace.inboxScope.narrowsMain {
            if workspace.inboxSessions.isEmpty {
                CaughtUpState(scope: workspace.inboxScope)
            }
        } else if workspace.allSessions.isEmpty, !workspace.isLoadingSessions {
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

    /// Whether any chat in the list ran in the profile. Read only while the list holds nothing, so
    /// the walk never runs as rows draw.
    private func hasChats(in profile: String) -> Bool {
        let home = workspace.bot.profileName
        return workspace.allSessions.contains { ProfileRows.profileName(of: $0, home: home) == profile }
    }
}

/// Search over the chat list: the same field, chips and results as the split view's sidebar
/// (`docs/search.md`), on its own page behind the round button. A result opens its chat and the
/// page closes; Back returns to the list.
struct IOSSearchPage: View {
    @Bindable var workspace: BotWorkspace
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                SearchResultsSection(workspace: workspace)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .environment(\.defaultMinListRowHeight, 10)
            .overlay {
                // A query with no results says so; an empty field has nothing to report.
                if !workspace.searchText.isEmpty, workspace.search.isEmpty {
                    SearchEmptyState(search: workspace.search)
                }
            }
            .searchable(text: $workspace.searchText, prompt: String(localized: "Search chats"))
            .searchFocused($searchFocused)
            .onAppear { searchFocused = true }
            .onChange(of: workspace.searchText, initial: true) {
                if workspace.search.query != workspace.searchText { workspace.search.query = workspace.searchText }
            }
            // A result picked opens its screen behind this page; close it so it is what shows.
            .onChange(of: workspace.navigation.pushes) { dismiss() }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
#endif

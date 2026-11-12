import Foundation
import HermesKit

/// The filters over the chat list (`filterChip`, `docs/inbox.md` §5).
enum InboxFilter: String, CaseIterable {
    case all, unread, needsYou, running

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .unread: String(localized: "Unread")
        case .needsYou: String(localized: "Needs You")
        case .running: String(localized: "Running")
        }
    }
}

extension BotWorkspace {
    /// The chats in the list: pinned first, then by activity, newest first; no date sections
    /// (`docs/inbox.md` §2). Without a filter, chats in a project stay in the project (pinned
    /// ones show here too); a filter covers every chat.
    /// The scope (`docs/inbox.md` §5 Showing) comes first: the filters work within it.
    var inboxSessions: [HermesSession] {
        let projects = projects!
        let inScope = scopedSessions
        let shown = inboxFilter == .all
            ? inScope.filter { $0.pinned || !projects.isScoped($0) }
            : inScope.filter { matches(inboxFilter, key: $0.stableID) }
        let ordered = RowTime.ordered(shown, pinned: \.pinned) { self.rowTime($0) }
        // New chats whose first message waits for the gateway, under the pinned ones (`docs/chat.md` §4).
        guard inboxFilter == .all, !waitingChats.isEmpty else { return ordered }
        let waiting = WaitingChat.rows(waitingChats, listed: Set(sessions.map(\.stableID)))
        let pinned = ordered.prefix { $0.pinned }.count
        return Array(ordered[..<pinned]) + waiting + ordered[pinned...]
    }

    /// A chat's time on its row and in the order (`RowTime`, `docs/inbox.md` §2): its last line's
    /// message, standing at its activity only while a turn runs in it.
    /// A project chat's time, by the same rule.
    func rowTime(_ row: ProjectSessionRow) -> Date? {
        let key = row.stableID
        return RowTime.of(line: unread.lastLines[key], live: activity.line(for: key)?.isLive == true,
                          activity: row.lastActive, created: row.startedAt)
    }

    func rowTime(_ session: HermesSession) -> Date? {
        let key = session.stableID
        return RowTime.of(line: unread.lastLines[key], live: activity.line(for: key)?.isLive == true,
                          activity: session.lastActive, created: session.startedAt)
    }

    func matches(_ filter: InboxFilter, key: String) -> Bool {
        switch filter {
        case .all: true
        case .unread: unread.badge(for: key).isUnread
        case .needsYou: activity.line(for: key)?.needsYou == true
        case .running: activity.line(for: key).map { $0.isLive && !$0.needsYou } ?? false
        }
    }

    /// How many chats a filter would show, within the scope.
    func count(for filter: InboxFilter) -> Int {
        scopedSessions.reduce(0) { matches(filter, key: $1.stableID) ? $0 + 1 : $0 }
    }

    /// The chats' keys, for Mark All as Read: the ones the list shows.
    var unreadChatKeys: [String] {
        scopedSessions.map(\.stableID).filter { unread.badge(for: $0).isUnread }
    }

    // MARK: Scope (`docs/inbox.md` §5 Showing)

    /// The scope the list uses now: everything while the hidden line's Show is on.
    var activeScope: ChatScope {
        showsHiddenChats ? .everything : chatScope
    }

    /// What the scope weighs for a chat: Hermes' row and what this device sees of it.
    func scopeRow(_ session: HermesSession) -> ChatScope.Row {
        let key = session.stableID
        let line = activity.line(for: key)
        return ChatScope.Row(
            source: session.source,
            messageCount: session.messageCount,
            isPinned: session.pinned,
            isOpen: selection == .session(key),
            isWaiting: waitingChat(forKey: key) != nil,
            isLive: line?.isLive == true || isWorking(sessionKey: key),
            needsYou: line?.needsYou == true,
            hasMessagesHere: unread.lastLines[key] != nil || hasMessagesHere(sessionKey: key),
            isMuted: unread.isMuted(key)
        )
    }

    /// The chats the scope lets into the list, in Hermes' order.
    var scopedSessions: [HermesSession] {
        let scope = activeScope
        return sessions.filter { scope.shows(scopeRow($0)) }
    }

    /// Rows the list shows with no filter, for paging on (`ScopedPaging`).
    var shownChatCount: Int {
        let projects = projects!
        return scopedSessions.reduce(0) { $1.pinned || !projects.isScoped($1) ? $0 + 1 : $0 }
    }

    /// The chats the scope leaves out and why: the counts outside the list skip them
    /// (`BadgeScope`). Shown again (Show, or the menu), they count again.
    var outOfScopeChats: [(session: HermesSession, reason: ChatScope.Reason)] {
        let scope = activeScope
        return sessions.compactMap { session in scope.hidingReason(scopeRow(session)).map { (session, $0) } }
    }

    /// The groups and what the person's scope hides (whether or not Show is on): every chat loaded
    /// for the scope's menu, the chats the current filter covers for the hidden line.
    func scopeTally(forFilter filter: InboxFilter? = nil) -> ChatScope.Tally {
        let considered: [HermesSession]
        switch filter {
        case nil:
            considered = sessions
        case .all?:
            let projects = projects!
            considered = sessions.filter { $0.pinned || !projects.isScoped($0) }
        case let filter?:
            considered = sessions.filter { matches(filter, key: $0.stableID) }
        }
        return chatScope.tally(considered.map(scopeRow))
    }

    /// ⌥⌘↓ / ⌥⌘↑: the next or previous unread chat (or Bot) along the list.
    func selectAdjacentUnread(_ step: Int) {
        let order = sidebarOrder
        let unreadItems = order.filter { item in
            switch item {
            case .session(let key): unread.badge(for: key).isUnread
            case .bot(let name): unread.badge(for: UnreadStore.botKey(name)).isUnread
            case .group(let id): unread.badge(for: UnreadStore.groupKey(id)).isUnread
            default: false
            }
        }
        guard !unreadItems.isEmpty else { return }
        let current = selection.flatMap { order.firstIndex(of: $0) } ?? (step > 0 ? -1 : order.count)
        let next = step > 0
            ? unreadItems.first { order.firstIndex(of: $0)! > current } ?? unreadItems.first
            : unreadItems.last { order.firstIndex(of: $0)! < current } ?? unreadItems.last
        selection = next
    }

    /// The open chat's inbox key and whether it's unread, for ⇧⌘U.
    func toggleOpenChatRead() {
        guard let key = unread.openKey else { return }
        if unread.readMark(for: key) == .markedUnread || unread.badge(for: key).isUnread {
            unread.markRead(key)
        } else {
            unread.markUnread(key)
            // Marked unread: it reads as new next time; the chat stays open meanwhile.
        }
    }
}

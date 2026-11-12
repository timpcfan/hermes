import Foundation
import HermesKit

/// What `BotWorkspace.scopePartition` was built from.
struct ScopePartitionKey: Equatable {
    var revision: Int
    var scope: ChatScope
    /// Only while the scope hides muted chats.
    var mutes: MuteList?
}

/// What `BotWorkspace.scopeResult` was worked out from: the partition, Show, and the few keys
/// that bring a hidden row back.
struct ScopeKey: Equatable {
    var partition: ScopePartitionKey?
    var showsAll: Bool
    var open: String?
    var waiting: Set<String>
    var needsYou: Set<String>
    var live: Set<String>
}

struct ScopeResult {
    /// The rows the list shows, in Hermes' order.
    var shown: [HermesSession]
    /// The rows it leaves out now, by key: none while Show is on.
    var hidden: [String: ChatScope.Reason]
    var hiddenKeys: Set<String>
    /// What the person's scope hides, Show on or off, for the hidden line.
    var tallyHidden: [String: ChatScope.Reason]
}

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

    /// What the scope hides from Hermes' fields alone, built once per change of the list, the
    /// scope or (while they hide anything) the mutes. Reading it registers those, and only those.
    var scopePartition: ScopePartition {
        let list = sessions
        let scope = chatScope
        let mutes = scope.hidesMuted ? unread.mutes : nil
        let key = ScopePartitionKey(revision: sessionsRevision, scope: scope, mutes: mutes)
        if let cached = scopePartitionCache, cached.key == key { return cached.partition }
        let partition = ScopePartition(
            list.lazy.map { ScopePartition.Fact(key: $0.stableID, source: $0.source, messageCount: $0.messageCount, isPinned: $0.pinned) },
            scope: scope
        ) { mutes?.isMuted($0) ?? false }
        scopePartitionCache = (key, partition)
        return partition
    }

    /// The rows the scope shows and what it hides, with the open, waiting, running and
    /// needing-you chats brought back. Those come from small sets that change when a chat starts
    /// or stops, never from a look at every row, so a word streaming in a chat or a pick in the
    /// list doesn't make the list work this out again (`docs/inbox.md` §5 Showing).
    var scopeResult: ScopeResult {
        let partition = scopePartition
        let showsAll = showsHiddenChats
        let key = ScopeKey(
            partition: scopePartitionCache?.key, showsAll: showsAll,
            open: revealedChatKey, waiting: Set(waitingChats.map(\.rowKey)),
            needsYou: activity.needsYouKeys, live: activity.liveKeys
        )
        if let cached = scopeCache, cached.key == key { return cached.result }
        let exempt = partition.exempt(open: key.open, waiting: key.waiting, needsYou: key.needsYou, live: key.live)
        let hidden = partition.hidden(less: exempt)
        let result = if showsAll || hidden.isEmpty {
            ScopeResult(shown: sessions, hidden: [:], hiddenKeys: [], tallyHidden: hidden)
        } else {
            ScopeResult(shown: sessions.filter { hidden[$0.stableID] == nil }, hidden: hidden,
                        hiddenKeys: Set(hidden.keys), tallyHidden: hidden)
        }
        scopeCache = (key, result)
        return result
    }

    /// The chats the scope lets into the list, in Hermes' order.
    var scopedSessions: [HermesSession] { scopeResult.shown }

    /// Chats the list leaves out now, and why: the counts outside the list skip them (`BadgeScope`).
    /// Empty while Show is on.
    var outOfScope: [String: ChatScope.Reason] { scopeResult.hidden }

    /// Rows the list shows with no filter, for paging on (`ScopedPaging`).
    var shownChatCount: Int {
        let projects = projects!
        return scopedSessions.reduce(0) { $1.pinned || !projects.isScoped($1) ? $0 + 1 : $0 }
    }

    /// What the person's scope hides (Show on or off) among the chats a filter covers, for the
    /// hidden line: a look at the hidden rows only.
    func hiddenTally(forFilter filter: InboxFilter) -> ChatScope.Tally {
        let hidden = scopeResult.tallyHidden
        guard !hidden.isEmpty else { return ChatScope.Tally() }
        let projects = projects!
        let reasons = hidden.compactMap { key, reason -> ChatScope.Reason? in
            switch filter {
            case .all:
                guard let session = session(forKey: key), session.pinned || !projects.isScoped(session) else { return nil }
            default:
                guard matches(filter, key: key) else { return nil }
            }
            return reason
        }
        return ChatScope.Tally(hidden: reasons)
    }

    /// The groups present with their counts, and the empty and muted chats, for the scope's menu.
    var menuTally: ChatScope.Tally {
        let partition = scopePartition
        let mutes = unread.mutes
        let muted = mutes.ends.keys.reduce(0) { mutes.isMuted($1) && session(forKey: $1) != nil ? $0 + 1 : $0 }
        return ChatScope.Tally(hidden: [], byGroup: partition.byGroup, empty: partition.empty, muted: muted)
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

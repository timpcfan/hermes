import Foundation

/// Where a chat came from, in the groups the chat list's filter offers (`docs/inbox.md` §5
/// Showing). Hermes' `source` is an open set: anything it doesn't know is `other`, so a test
/// harness's sessions (`oneshot`, `speed-test`, `model-eval-…`) never pass for a person's chats.
public enum ChatSourceGroup: String, CaseIterable, Codable, Sendable {
    /// This app and Hermes Desktop (`desktop`, `hermes_app`) and the API server's own chats.
    case hermesApp
    /// The CLI and the TUI.
    case terminal
    case telegram
    case discord
    /// Every other messaging platform Hermes' gateway serves.
    case messaging
    /// An editor over ACP.
    case editor
    /// The dashboard and its browser.
    case dashboard
    /// A scheduled task's runs (`cron`): one session each, often with nothing in it (#111).
    case scheduled
    case other

    public init(source: String?) {
        guard let source = source?.lowercased(), !source.isEmpty else {
            self = .hermesApp
            return
        }
        switch source {
        case "api_server", "desktop", "hermes_app": self = .hermesApp
        case "cli", "tui": self = .terminal
        case "telegram": self = .telegram
        case "discord": self = .discord
        case "dashboard", "hermes_browser": self = .dashboard
        case "cron": self = .scheduled
        case "acp": self = .editor
        default: self = Self.messagingPlatforms.contains(source) ? .messaging : .other
        }
    }

    /// The gateway's other platforms (`gateway/platforms/`), as their sessions name them.
    static let messagingPlatforms: Set<String> = [
        "slack", "whatsapp", "signal", "email", "sms", "matrix", "mattermost", "teams", "line",
        "homeassistant", "dingtalk", "feishu", "wecom", "weixin", "qqbot", "bluebubbles", "imessage",
    ]

    /// The order the filter lists them in.
    public static func ordered(_ groups: some Sequence<ChatSourceGroup>) -> [ChatSourceGroup] {
        let present = Set(groups)
        return allCases.filter(present.contains)
    }
}

/// Which chats the list shows (`docs/inbox.md` §5 Showing): a scope on this device, per gateway,
/// that the status filters (Unread, Needs You, Running) and the counts outside the list work
/// within. It hides rows, never changes them: nothing is muted, archived or sent to Hermes.
public struct ChatScope: Codable, Equatable, Sendable {
    /// Groups left out of the list. Kept as what's hidden, so a group the app learns later shows.
    public var hiddenGroups: Set<ChatSourceGroup>
    /// Chats with no messages: a scheduled run that said nothing, a chat started and left.
    public var hidesEmpty: Bool
    public var hidesMuted: Bool

    public init(hiddenGroups: Set<ChatSourceGroup> = [], hidesEmpty: Bool = false, hidesMuted: Bool = false) {
        self.hiddenGroups = hiddenGroups
        self.hidesEmpty = hidesEmpty
        self.hidesMuted = hidesMuted
    }

    /// Scheduled runs and empty chats out of the way; everything else in.
    public static let standard = ChatScope(hiddenGroups: [.scheduled], hidesEmpty: true)

    /// Everything, for "Show" on the hidden line (until the person hides them again).
    public static let everything = ChatScope()

    public var isStandard: Bool { self == .standard }

    public func shows(_ group: ChatSourceGroup) -> Bool { !hiddenGroups.contains(group) }

    public mutating func set(_ group: ChatSourceGroup, shown: Bool) {
        if shown { hiddenGroups.remove(group) } else { hiddenGroups.insert(group) }
    }

    /// What the list knows about a row: the gateway's fields and what this device sees of it.
    public struct Row: Equatable, Sendable {
        public var source: String?
        /// Hermes' `message_count`; nil when its row didn't say, which is never taken for empty.
        public var messageCount: Int?
        public var isPinned = false
        /// On screen now: opened from the list, Tasks, a notification, a link or Quick Open.
        public var isOpen = false
        /// A new chat whose first message waits for the gateway (`docs/chat.md` §4).
        public var isWaiting = false
        /// A turn is running in it, or this device is sending.
        public var isLive = false
        /// Hermes waits on the person: an approval, a question, a key.
        public var needsYou = false
        public var isMuted = false

        public init(source: String?, messageCount: Int?, isPinned: Bool = false, isOpen: Bool = false,
                    isWaiting: Bool = false, isLive: Bool = false, needsYou: Bool = false, isMuted: Bool = false) {
            self.source = source
            self.messageCount = messageCount
            self.isPinned = isPinned
            self.isOpen = isOpen
            self.isWaiting = isWaiting
            self.isLive = isLive
            self.needsYou = needsYou
            self.isMuted = isMuted
        }

        public var group: ChatSourceGroup { ChatSourceGroup(source: source) }

        /// Nothing in it, as far as anyone can tell. A chat this device sends in counts its
        /// message before Hermes' row does (`BotWorkspace.adopt`).
        public var isEmpty: Bool {
            messageCount == 0 && !isLive && !isWaiting
        }
    }

    /// Why a row is out of the list. The first that applies, in this order, names it on the
    /// hidden line ("12 scheduled runs hidden").
    public enum Reason: Hashable, Sendable {
        case source(ChatSourceGroup)
        case empty
        case muted
    }

    /// Why the row is hidden, or nil when it shows. Pinned, open and waiting rows always show,
    /// and so does a row that needs the person: the list never hides what's being looked at or
    /// waited on.
    public func hidingReason(_ row: Row) -> Reason? {
        guard let reason = baseReason(group: row.group, messageCount: row.messageCount, isPinned: row.isPinned,
                                      isMuted: row.isMuted) else { return nil }
        return Self.isExempt(reason, isOpen: row.isOpen, isWaiting: row.isWaiting, isLive: row.isLive,
                             needsYou: row.needsYou) ? nil : reason
    }

    /// Why Hermes' own fields would hide a row, before what this device sees of it: most rows are
    /// settled here, and only the rest are looked at again (`ScopePartition`).
    public func baseReason(group: ChatSourceGroup, messageCount: Int?, isPinned: Bool, isMuted: Bool) -> Reason? {
        if isPinned { return nil }
        if hiddenGroups.contains(group) { return .source(group) }
        if hidesEmpty, messageCount == 0 { return .empty }
        if hidesMuted, isMuted { return .muted }
        return nil
    }

    /// A row that would hide shows anyway while it's open, waiting for the gateway or needing the
    /// person; one hidden as empty also while a turn runs in it.
    public static func isExempt(_ reason: Reason, isOpen: Bool, isWaiting: Bool, isLive: Bool, needsYou: Bool) -> Bool {
        isOpen || isWaiting || needsYou || (reason == .empty && isLive)
    }

    public func shows(_ row: Row) -> Bool { hidingReason(row) == nil }

    /// What the filter's menu and the hidden line say about a set of rows.
    public struct Tally: Equatable, Sendable {
        /// Rows by group, hidden or not: the menu lists the groups present, with their counts.
        public var byGroup: [ChatSourceGroup: Int] = [:]
        /// Hidden rows by reason.
        public var hidden: [Reason: Int] = [:]
        public var empty = 0
        public var muted = 0

        public init() {}

        public var hiddenCount: Int { hidden.values.reduce(0, +) }

        /// The one reason every hidden row shares, if they share one.
        public var soleReason: Reason? {
            hidden.count == 1 ? hidden.first?.key : nil
        }

        /// The groups present, in the filter's order.
        public var groups: [ChatSourceGroup] { ChatSourceGroup.ordered(byGroup.keys) }
    }

    public func tally(_ rows: some Sequence<Row>) -> Tally {
        var tally = Tally()
        for row in rows {
            tally.byGroup[row.group, default: 0] += 1
            if row.isEmpty { tally.empty += 1 }
            if row.isMuted { tally.muted += 1 }
            if let reason = hidingReason(row) { tally.hidden[reason, default: 0] += 1 }
        }
        return tally
    }
}

extension ChatScope {
    enum CodingKeys: String, CodingKey { case hiddenGroups, hidesEmpty, hidesMuted }

    /// Kept as raw names, and a name this version doesn't know is dropped rather than the whole
    /// scope (a newer version's group read by an older one).
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let names = (try? c.decodeIfPresent([String].self, forKey: .hiddenGroups)) ?? []
        hiddenGroups = Set(names.compactMap(ChatSourceGroup.init(rawValue:)))
        hidesEmpty = (try? c.decodeIfPresent(Bool.self, forKey: .hidesEmpty)) ?? Self.standard.hidesEmpty
        hidesMuted = (try? c.decodeIfPresent(Bool.self, forKey: .hidesMuted)) ?? Self.standard.hidesMuted
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(hiddenGroups.map(\.rawValue).sorted(), forKey: .hiddenGroups)
        try c.encode(hidesEmpty, forKey: .hidesEmpty)
        try c.encode(hidesMuted, forKey: .hidesMuted)
    }
}

/// The rows a scope hides, worked out once per change of the list rather than on every look
/// (`docs/inbox.md` §5 Showing). Built from Hermes' own fields alone (`ChatScope.baseReason`);
/// what this device sees of a chat (open, waiting, running, needing the person) only brings
/// back rows already hidden, so it's asked about those few keys, never every row.
public struct ScopePartition: Sendable {
    public struct Fact: Sendable {
        public var key: String
        public var source: String?
        public var messageCount: Int?
        public var isPinned: Bool

        public init(key: String, source: String?, messageCount: Int?, isPinned: Bool) {
            self.key = key
            self.source = source
            self.messageCount = messageCount
            self.isPinned = isPinned
        }
    }

    /// Rows Hermes' fields hide, by key, with why.
    public private(set) var hidden: [String: ChatScope.Reason] = [:]
    /// Every row by group, hidden or not, for the menu.
    public private(set) var byGroup: [ChatSourceGroup: Int] = [:]
    /// Rows with no messages, hidden or not.
    public private(set) var empty = 0

    public init() {}

    public init(_ facts: some Sequence<Fact>, scope: ChatScope, isMuted: (String) -> Bool) {
        // Mutes are only looked up when they hide anything.
        let readsMutes = scope.hidesMuted
        for fact in facts {
            let group = ChatSourceGroup(source: fact.source)
            byGroup[group, default: 0] += 1
            if fact.messageCount == 0 { empty += 1 }
            let muted = readsMutes && isMuted(fact.key)
            if let reason = scope.baseReason(group: group, messageCount: fact.messageCount, isPinned: fact.isPinned, isMuted: muted) {
                hidden[fact.key] = reason
            }
        }
    }

    /// The hidden rows that show anyway (`ChatScope.isExempt`), from the few keys that can bring
    /// one back: the open chat, chats waiting for the gateway, chats that need the person, chats
    /// with a turn running.
    public func exempt(open: String?, waiting: Set<String>, needsYou: Set<String>, live: Set<String>) -> Set<String> {
        guard !hidden.isEmpty else { return [] }
        var back: Set<String> = []
        if let open, hidden[open] != nil { back.insert(open) }
        for key in waiting where hidden[key] != nil { back.insert(key) }
        for key in needsYou where hidden[key] != nil { back.insert(key) }
        for key in live where hidden[key] == .empty { back.insert(key) }
        return back
    }

    /// What stays hidden once the exempt rows are back.
    public func hidden(less exempt: Set<String>) -> [String: ChatScope.Reason] {
        exempt.isEmpty ? hidden : hidden.filter { !exempt.contains($0.key) }
    }
}

extension ChatScope.Tally {
    /// The tally of what's hidden, from a partition's rows that stay hidden.
    public init(hidden: some Sequence<ChatScope.Reason>, byGroup: [ChatSourceGroup: Int] = [:], empty: Int = 0, muted: Int = 0) {
        self.init()
        self.byGroup = byGroup
        self.empty = empty
        self.muted = muted
        for reason in hidden { self.hidden[reason, default: 0] += 1 }
    }
}

/// Paging on through a list the scope thins (`docs/inbox.md` §5 Showing). Hermes sends the chats
/// 50 at a time, and the list asks for the next page when its end comes on screen. With most of a
/// page hidden (a gateway full of scheduled runs) the end stays on screen with only a few rows
/// above it, so the list fetches on by itself until it shows a screenful, a few pages at most:
/// then it waits for the person ("Show Older Chats") rather than walking the whole history.
public struct ScopedPaging: Equatable, Sendable {
    /// Rows that fill any screen the list is on (a tall Mac window holds about 35).
    public let screenful: Int
    /// Pages one fill fetches at most.
    public let pageLimit: Int
    public private(set) var pagesThisFill = 0
    /// The last fill stopped at its limit with less than a screenful shown and more on the
    /// gateway: the list's end offers the next pages instead of fetching them.
    public private(set) var waitsForPerson = false

    public init(screenful: Int = 40, pageLimit: Int = 6) {
        self.screenful = screenful
        self.pageLimit = pageLimit
    }

    /// The list's end came on screen, or the person asked for more.
    public mutating func begin() {
        pagesThisFill = 0
        waitsForPerson = false
    }

    public mutating func pageLoaded() {
        pagesThisFill += 1
    }

    /// Another page, without asking: Hermes has more, the list shows less than a screenful, and
    /// this fill hasn't reached its limit.
    public func continues(shown: Int, hasMore: Bool) -> Bool {
        hasMore && shown < screenful && pagesThisFill < pageLimit
    }

    public mutating func finish(shown: Int, hasMore: Bool) {
        waitsForPerson = hasMore && shown < screenful && pagesThisFill >= pageLimit
    }

    /// The scope changed or the list was read again: the end asks on its own again.
    public mutating func reset() {
        begin()
    }
}

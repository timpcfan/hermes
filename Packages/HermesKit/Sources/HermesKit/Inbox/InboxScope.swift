import Foundation

/// Where a chat came from, as the inbox's filter groups it (`docs/inbox.md` §5): by the gateway's
/// `source` for its session.
public enum InboxSourceGroup: String, CaseIterable, Codable, Sendable {
    /// Started here, in Hermes Desktop or by another API client.
    case thisApp
    case telegram
    case discord
    /// `hermes chat` and the TUI.
    case terminal
    /// An editor over ACP.
    case editor
    /// A scheduled task's run (`cron`).
    case scheduled
    /// Every other platform (Slack, WhatsApp, the Board's workers…).
    case other

    public init(source: String?) {
        let source = source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch source {
        case "", "api_server", "desktop", "hermes_app": self = .thisApp
        case "telegram": self = .telegram
        case "discord": self = .discord
        case "cli", "tui": self = .terminal
        case "acp": self = .editor
        case "cron": self = .scheduled
        default: self = .other
        }
    }
}

/// The inbox's filter (`docs/inbox.md` §5), kept per gateway on the device: which sources it
/// holds, whether empty chats hide, and the states that narrow Main (never Pinned, Working or
/// Settled). Decoding is lenient: a key it doesn't know, or one missing, takes its default, so a
/// stored filter survives the app adding a group.
public struct InboxScope: Codable, Equatable, Sendable {
    /// Source groups left out; scheduled runs by default, as they aren't chats.
    public var hiddenSources: Set<InboxSourceGroup>
    public var unreadOnly: Bool
    public var needsYouOnly: Bool
    /// Chats with no messages (a chat opened and never used) stay out.
    public var hidesEmpty: Bool
    /// The one profile listed while the list holds every profile's chats (`docs/inbox.md` §9); nil
    /// is All Profiles. It holds every region, Settled included.
    public var profile: String?

    public static let standard = InboxScope()

    public init(hiddenSources: Set<InboxSourceGroup> = [.scheduled], unreadOnly: Bool = false, needsYouOnly: Bool = false,
                hidesEmpty: Bool = true, profile: String? = nil) {
        self.hiddenSources = hiddenSources
        self.unreadOnly = unreadOnly
        self.needsYouOnly = needsYouOnly
        self.hidesEmpty = hidesEmpty
        self.profile = profile
    }

    /// The filter as it applies to a list of one profile's chats (Bot Mode not connected, or a
    /// Hermes without every profile's list): the profile choice waits, kept, for the next time.
    public var withoutProfile: InboxScope {
        var scope = self
        scope.profile = nil
        return scope
    }

    public var isStandard: Bool { self == .standard }

    /// Whether the funnel filter controls (sources, state narrowing, empty-chat hiding) match the
    /// standard default, ignoring `profile` (which is chosen in the profile rail, not the funnel).
    public var isFilterStandard: Bool {
        hiddenSources == InboxScope.standard.hiddenSources
            && !unreadOnly
            && !needsYouOnly
            && hidesEmpty
    }

    /// Resets sources, state filters and empty-chat hiding back to `.standard` while keeping the
    /// currently selected `profile`.
    public mutating func resetFiltersKeepingProfile() {
        let keptProfile = profile
        self = .standard
        profile = keptProfile
    }

    /// Unread or Needs You is on: Main holds only chats in one of those states.
    public var narrowsMain: Bool { unreadOnly || needsYouOnly }

    public func shows(_ group: InboxSourceGroup) -> Bool { !hiddenSources.contains(group) }

    public mutating func set(_ group: InboxSourceGroup, shown: Bool) {
        if shown { hiddenSources.remove(group) } else { hiddenSources.insert(group) }
    }

    /// Whether the inbox holds this chat. A pinned chat is kept even when empty, and so is one
    /// with a turn running here (`keep`): a new chat has no messages until its first is stored.
    /// `home` is the gateway's own profile, which rows without a profile belong to.
    public func holds(_ session: HermesSession, keep: Bool = false, home: String? = nil) -> Bool {
        guard shows(InboxSourceGroup(source: session.source)) else { return false }
        if let profile, ProfileRows.profileName(of: session, home: home) != profile { return false }
        if hidesEmpty, session.messageCount == 0, !session.pinned, !keep { return false }
        return true
    }

    /// Whether a Main row passes the state filters (either one, when both are on).
    public func narrowsIn(unread: Bool, needsYou: Bool) -> Bool {
        guard narrowsMain else { return true }
        return (unreadOnly && unread) || (needsYouOnly && needsYou)
    }

    /// What differs from the standard filter, in the menu's order, for the "Filtered:" line.
    public var changes: [Change] {
        var changes: [Change] = []
        for group in InboxSourceGroup.allCases where shows(group) != InboxScope.standard.shows(group) {
            changes.append(.source(group, shown: shows(group)))
        }
        if unreadOnly { changes.append(.unread) }
        if needsYouOnly { changes.append(.needsYou) }
        if !hidesEmpty { changes.append(.showsEmpty) }
        if let profile { changes.append(.profile(profile)) }
        return changes
    }

    /// What differs from the standard filter excluding `.profile`, for the funnel button and
    /// "Filtered:" line when profile selection lives in the rail.
    public var filterChanges: [Change] {
        changes.filter {
            if case .profile = $0 { return false }
            return true
        }
    }

    /// What the Sources filter changes (`docs/inbox.md` §10): source groups off the standard, and
    /// Unread or Needs You narrowing Main. Any of them turns its pill blue; the profile and empty
    /// chats are not its business.
    public var sourceChanges: [Change] {
        changes.filter { change in
            switch change {
            case .source, .unread, .needsYou: true
            case .showsEmpty, .profile: false
            }
        }
    }

    /// One part of the Sources filter's label (`docs/inbox.md` §10): Unread and Needs You while
    /// either narrows Main, then which sources it holds (`.except(.telegram)` -> "No Telegram",
    /// `.count(5)` -> "5 sources"), or `.all` ("All sources") when nothing else needs saying.
    public enum SourceLabelPart: Equatable, Sendable {
        case unread
        case needsYou
        case all
        case except(InboxSourceGroup)
        case count(Int)
    }

    /// What the Sources filter says, so the narrowed state shows in its words as well as its blue
    /// (`docs/inbox.md` §10). Named against the standard, which already leaves Scheduled out:
    /// hiding Telegram yields `.except(.telegram)`, not `.count(5)`.
    public var sourceLabelParts: [SourceLabelPart] {
        var parts: [SourceLabelPart] = []
        if unreadOnly { parts.append(.unread) }
        if needsYouOnly { parts.append(.needsYou) }
        let dropped = hiddenSources.subtracting(InboxScope.standard.hiddenSources)
        if dropped.isEmpty {
            if parts.isEmpty { parts.append(.all) }
        } else if dropped.count == 1, let only = dropped.first {
            parts.append(.except(only))
        } else {
            parts.append(.count(InboxSourceGroup.allCases.count - hiddenSources.count))
        }
        return parts
    }

    public enum Change: Equatable, Sendable {
        case source(InboxSourceGroup, shown: Bool)
        case unread
        case needsYou
        case showsEmpty
        case profile(String)
    }

    // MARK: Stored

    private enum Keys: String, CodingKey { case hiddenSources, unreadOnly, needsYouOnly, hidesEmpty, profile }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let names = (try? c.decodeIfPresent([String].self, forKey: .hiddenSources)) ?? nil
        hiddenSources = names.map { Set($0.compactMap(InboxSourceGroup.init(rawValue:))) } ?? InboxScope.standard.hiddenSources
        unreadOnly = (try? c.decodeIfPresent(Bool.self, forKey: .unreadOnly)) ?? false
        needsYouOnly = (try? c.decodeIfPresent(Bool.self, forKey: .needsYouOnly)) ?? false
        hidesEmpty = (try? c.decodeIfPresent(Bool.self, forKey: .hidesEmpty)) ?? true
        profile = (try? c.decodeIfPresent(String.self, forKey: .profile)) ?? nil
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(hiddenSources.map(\.rawValue).sorted(), forKey: .hiddenSources)
        try c.encode(unreadOnly, forKey: .unreadOnly)
        try c.encode(needsYouOnly, forKey: .needsYouOnly)
        try c.encode(hidesEmpty, forKey: .hidesEmpty)
        try c.encodeIfPresent(profile, forKey: .profile)
    }
}

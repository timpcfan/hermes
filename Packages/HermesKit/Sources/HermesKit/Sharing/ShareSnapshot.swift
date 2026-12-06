import Foundation

/// What the app tells its share extension about where a share can go (`docs/share.md` §3): the
/// gateways it has, each one's profiles and its most recent chats. The extension has no network
/// and no credentials, so this is all it can offer.
///
/// It holds no address, key, token or message text: a gateway is its id and the name the person
/// gave it; a chat is its id, its title and its profile. Anything in the App Group is readable by
/// every process in the group, so nothing secret goes in.
public struct ShareSnapshot: Codable, Equatable, Sendable {
    /// The format's version. An extension that reads a newer one shows nothing rather than a
    /// picker built from fields it doesn't understand.
    public static let currentVersion = 1
    /// How long a snapshot stays good for. The app writes one whenever its gateways, profiles or
    /// chats change, so one a week or more old means the app hasn't been opened for that long and
    /// what it says may be gone.
    public static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    public var version: Int
    public var writtenAt: Date
    /// The build of the app that wrote it (`CFBundleVersion`), for a bug report.
    public var appBuild: String?
    public var gateways: [Gateway]

    public init(version: Int = ShareSnapshot.currentVersion, writtenAt: Date, appBuild: String? = nil, gateways: [Gateway]) {
        self.version = version
        self.writtenAt = writtenAt
        self.appBuild = appBuild
        self.gateways = gateways
    }

    public struct Gateway: Codable, Equatable, Sendable {
        /// The app's id for the gateway (`BotConfiguration.id`).
        public var id: UUID
        /// The name the person gave it.
        public var name: String
        /// The profile its address serves, nil when it serves no other than the main one.
        public var homeProfile: String?
        /// The profile the last share went to on this gateway, nil for the gateway's own.
        public var lastShareProfile: String?
        /// Every profile Hermes lists for it, in the order the New Chat menu shows them (the most
        /// used last, nearest the thumb).
        public var profiles: [Profile]
        /// The most recent chats, newest first, up to `recentChatCount`.
        public var recentChats: [Chat]

        public init(id: UUID, name: String, homeProfile: String?, lastShareProfile: String? = nil, profiles: [Profile], recentChats: [Chat]) {
            self.id = id
            self.name = name
            self.homeProfile = homeProfile
            self.lastShareProfile = lastShareProfile
            self.profiles = profiles
            self.recentChats = recentChats
        }

        /// The profile a share starts on: the one the last share went to when it's still there,
        /// else the gateway's own.
        public var defaultProfile: String? {
            if let last = lastShareProfile, profiles.contains(where: { $0.name == last }) { return last }
            return homeProfile
        }
    }

    public struct Profile: Codable, Equatable, Sendable {
        public var name: String
        /// The gateway's own profile, marked "Default" in the picker.
        public var isHome: Bool

        public init(name: String, isHome: Bool) {
            self.name = name
            self.isHome = isHome
        }
    }

    public struct Chat: Codable, Equatable, Sendable {
        /// The chat's key in the app (`HermesSession.stableID`), or the Bot's profile name for a
        /// Bot Chat.
        public var id: String
        public var title: String
        /// The profile the chat runs in, nil for the gateway's own.
        public var profile: String?
        /// The Bot's own chat: picking it fixes the profile to that Bot's.
        public var isBotChat: Bool
        public var lastActive: Date?

        public init(id: String, title: String, profile: String?, isBotChat: Bool, lastActive: Date? = nil) {
            self.id = id
            self.title = title
            self.profile = profile
            self.isBotChat = isBotChat
            self.lastActive = lastActive
        }
    }

    /// How many recent chats a gateway's snapshot holds, its Bot Chats included.
    public static let recentChatCount = 5

    /// How many recent session chats a gateway's snapshot adds once its Bot Chats are in: what is
    /// left of `recentChatCount`, and never less than zero. A gateway can list more Bot Chats than
    /// the cap, and taking a prefix of a negative length traps, so the count is clamped here.
    public static func recentSessionCount(botChats: Int) -> Int {
        max(0, recentChatCount - botChats)
    }

    /// Whether this build's extension can read the snapshot.
    public var isReadable: Bool { version == Self.currentVersion }

    /// Whether the snapshot is still to be trusted at `now`. A snapshot from the future is as
    /// suspect as an old one (a clock that moved back), so it counts as stale too.
    public func isStale(at now: Date) -> Bool {
        let age = now.timeIntervalSince(writtenAt)
        return age < 0 || age >= Self.lifetime
    }

    /// What the picker offers at `now`: nothing once the snapshot is stale or unreadable, so the
    /// extension says the app needs opening rather than offering a gateway that may be gone.
    public func offeredGateways(at now: Date) -> [Gateway] {
        guard isReadable, !isStale(at: now) else { return [] }
        return gateways
    }

    public func gateway(_ id: UUID) -> Gateway? {
        gateways.first { $0.id == id }
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// Reads a snapshot, refusing one this build's extension can't read.
    public static func decode(_ data: Data) throws -> ShareSnapshot {
        let snapshot: ShareSnapshot
        do {
            snapshot = try JSONDecoder().decode(ShareSnapshot.self, from: data)
        } catch {
            throw ShareSnapshotStore.Failure.unreadable
        }
        guard snapshot.isReadable else { throw ShareSnapshotStore.Failure.unreadable }
        return snapshot
    }
}

/// Where the snapshot lives in the App Group's shared defaults, and the last profile a share went
/// to on each gateway (`docs/share.md` §3): that choice is the share's own, kept apart from the
/// profile New Chat starts in.
public enum ShareSnapshotStore {
    static let snapshotKey = "share.snapshot"
    static let lastProfileKey = "share.lastProfile."

    public enum Failure: Error, Equatable, Sendable {
        case unreadable
        case notFound
    }

    public static func write(_ snapshot: ShareSnapshot, to defaults: UserDefaults) throws {
        defaults.set(try snapshot.encoded(), forKey: snapshotKey)
    }

    /// The snapshot as the extension reads it, or nil when there is none or this build's extension
    /// can't read it.
    public static func read(from defaults: UserDefaults) -> ShareSnapshot? {
        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? ShareSnapshot.decode(data)
    }

    public static func lastShareProfile(for gateway: UUID, in defaults: UserDefaults) -> String? {
        defaults.string(forKey: lastProfileKey + gateway.uuidString)
    }

    public static func rememberLastShareProfile(_ profile: String?, for gateway: UUID, in defaults: UserDefaults) {
        let key = lastProfileKey + gateway.uuidString
        if let profile, !profile.isEmpty {
            defaults.set(profile, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

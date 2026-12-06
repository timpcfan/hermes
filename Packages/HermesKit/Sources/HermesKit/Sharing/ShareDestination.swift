import Foundation

/// Where a share goes once the app has it, checked against what the gateway says now
/// (`docs/share.md` §4). The extension chose from a snapshot that may be days old, so the app
/// checks every part of the choice against the live roster and says what it changed.
///
/// It never sends a share to a profile the person didn't choose: when a profile is gone or a chat
/// is no longer there, the share falls back to a new chat in the gateway's own profile and the
/// composer says so.
///
/// A share now always names a new chat. The `.session` and `.botChat` branches are for a share
/// saved by an earlier build, whose extension could pick an existing chat; nothing writes them any
/// more (`ShareManifest.Destination`).
public enum ShareDestination {
    /// What the app can see right now: a gateway's profiles, its chats and its Bots.
    public struct Live: Equatable, Sendable {
        public var gatewayName: String
        /// The profile the gateway's address serves, nil when it serves no other than the main one.
        public var homeProfile: String?
        /// Every profile Hermes lists, empty while the roster hasn't answered.
        public var profiles: [String]
        /// The gateway's chats by their key in the app (`HermesSession.stableID`), with the profile
        /// each runs in. A chat that isn't in here is archived, deleted or not loaded.
        public var chats: [String: String?]
        /// The Bots, by profile name, whose Bot Chat can be opened.
        public var botChats: Set<String>

        public init(gatewayName: String, homeProfile: String?, profiles: [String], chats: [String: String?], botChats: Set<String>) {
            self.gatewayName = gatewayName
            self.homeProfile = homeProfile
            self.profiles = profiles
            self.chats = chats
            self.botChats = botChats
        }

        /// The name a profile is shown under: its own, or the gateway's own when it names none.
        public var homeName: String { ProfileRows.profileName(homeProfile, home: homeProfile) }

        /// Whether `profile` is the gateway's own.
        public func isHome(_ profile: String?) -> Bool {
            ProfileRows.isHome(profile, home: homeProfile)
        }
    }

    /// Where the share ends up. A share from an earlier build can name a chat or a Bot Chat; the
    /// extension itself only ever asks for a new chat.
    public enum Placement: Equatable, Sendable {
        case newChat(profile: String?)
        case chat(key: String, profile: String?)
        case botChat(profile: String)
    }

    /// Why the share isn't going where the extension was told it would. The composer shows the
    /// reason, so the person knows what changed before they send.
    public enum Change: Equatable, Sendable {
        /// The gateway was removed from the app.
        case gatewayGone
        /// The profile was deleted or renamed: the share goes to the gateway's own profile.
        case profileGone(name: String, fallback: String)
        /// The chat was archived, deleted or isn't there any more: a new chat instead.
        case chatGone(title: String, fallback: String)
        /// The Bot isn't there any more: a new chat in the gateway's own profile.
        case botGone(name: String, fallback: String)
        /// The profile isn't known until the roster answers, so the share waits.
        case profileUnknown(name: String)
    }

    public struct Outcome: Equatable, Sendable {
        public var placement: Placement
        /// What changed, in the order it was found. Empty when the share goes exactly where the
        /// extension was told.
        public var changes: [Change]

        public init(placement: Placement, changes: [Change] = []) {
            self.placement = placement
            self.changes = changes
        }

        /// Whether the share goes where the extension was told it would.
        public var isAsChosen: Bool { changes.isEmpty }
    }

    /// Checks the extension's choice against the live gateway.
    ///
    /// A chat that is still there decides the profile by itself: the Profile row in the extension
    /// is only where a new chat starts, so whatever it said, a share going into a chat is going
    /// into that chat's profile and nothing has changed.
    ///
    /// - Parameter profilesKnown: whether `live.profiles` is the roster's own list. While it isn't,
    ///   a profile that isn't the gateway's own can't be confirmed, so the share waits for the
    ///   roster instead of being sent somewhere else.
    /// - Parameter chatTitle: the title of a chat the live gateway no longer has, for the line that
    ///   says so. The snapshot's title isn't passed in: a chat that's gone may have been renamed.
    ///   Only a share from an earlier build can name a chat, so this is seldom asked.
    public static func resolve(
        _ manifest: ShareManifest,
        live: Live?,
        profilesKnown: Bool = true,
        chatTitle: (String) -> String? = { _ in nil }
    ) -> Outcome {
        guard let live else { return Outcome(placement: .newChat(profile: nil), changes: [.gatewayGone]) }
        let home = live.homeProfile

        switch manifest.destination {
        case .botChat(let bot):
            // A Bot Chat is that Bot's own, whatever the Profile row said.
            guard !live.botChats.contains(bot) else { return Outcome(placement: .botChat(profile: bot)) }
            return Outcome(placement: .newChat(profile: home), changes: [.botGone(name: bot, fallback: live.homeName)])
        case .session(let key):
            if let profile = live.chats[key] { return Outcome(placement: .chat(key: key, profile: profile)) }
            var changes: [Change] = []
            let profile = newChatProfile(manifest.profile, live: live, profilesKnown: profilesKnown, changes: &changes)
            let name = ProfileRows.profileName(profile, home: home)
            changes.append(.chatGone(title: chatTitle(key) ?? key, fallback: name))
            return Outcome(placement: .newChat(profile: profile), changes: changes)
        case .newChat:
            var changes: [Change] = []
            let profile = newChatProfile(manifest.profile, live: live, profilesKnown: profilesKnown, changes: &changes)
            return Outcome(placement: .newChat(profile: profile), changes: changes)
        }
    }

    /// The profile a new chat starts in: the one the extension was told, once the live gateway is
    /// known to have it, else the gateway's own. What changed is recorded in `changes`.
    private static func newChatProfile(
        _ chosen: String?,
        live: Live,
        profilesKnown: Bool,
        changes: inout [Change]
    ) -> String? {
        if live.isHome(chosen) { return live.homeProfile }
        if let chosen, live.profiles.contains(chosen) { return chosen }
        guard profilesKnown else {
            changes.append(.profileUnknown(name: chosen ?? live.homeName))
            return chosen
        }
        changes.append(.profileGone(name: chosen ?? live.homeName, fallback: live.homeName))
        return live.homeProfile
    }

    /// The line above the composer for a share that isn't going where the extension was told.
    /// Empty when nothing changed.
    public static func notice(for changes: [Change]) -> String {
        changes.compactMap { change in
            switch change {
            case .gatewayGone:
                String(localized: "That gateway isn't in Hermes any more.")
            case .profileGone(let name, let fallback):
                String(localized: "Profile “\(name)” isn't on that gateway any more, so this goes to “\(fallback)”.")
            case .chatGone(let title, let fallback):
                String(localized: "“\(title)” isn't in your chats any more, so this starts a new chat in “\(fallback)”.")
            case .botGone(let name, let fallback):
                String(localized: "Bot “\(name)” isn't on that gateway any more, so this starts a new chat in “\(fallback)”.")
            case .profileUnknown(let name):
                String(localized: "Checking that “\(name)” is still on that gateway…")
            }
        }
        .joined(separator: "\n")
    }

    /// The line above the composer for a share that goes where it was told: what it is and where
    /// it's going (`docs/share.md` §5). It goes once the message is sent. `waiting` is how many
    /// more shares are still in the inbox behind this one.
    public static func summary(files: Int, profileName: String, isExistingChat: Bool, waiting: Int = 0) -> String {
        let files = files == 1
            ? String(localized: "1 file")
            : String(localized: "\(files) files")
        let place = isExistingChat ? String(localized: "an existing chat") : profileName
        let line = String(localized: "From a share · \(files) · \(place)")
        guard waiting > 0 else { return line }
        return line + String(localized: " · \(waiting) more shares waiting to be sent")
    }
}

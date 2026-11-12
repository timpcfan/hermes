import Foundation

/// What the app icon and Dock badge, and the list's unread counts (the drawer, the Chats and Bots
/// segments), take from the rows (`docs/notifications.md` §2 Badge, `docs/inbox.md` §5). Keys are
/// `UnreadStore`'s: a session's stable key, `bot:<profile>`, `group:<id>`.
public enum BadgeScope {
    /// An unread row counts unless it's on screen, muted, a hidden Bot or out of the list's scope.
    /// A Bot folded under "Hidden · N" counts like a muted one, so the badge never shows news the
    /// person put away; its own row still shows its news. A chat the scope leaves out (`ChatScope`:
    /// a scheduled run, an empty chat) counts like a muted one too, without being muted: what
    /// isn't in the list never shows as news outside it.
    public static func counts(_ key: String, isUnread: Bool, open: String?, isMuted: Bool, hiddenBots: Set<String>,
                              outOfScope: Set<String> = []) -> Bool {
        isUnread && key != open && !isMuted && !isHiddenBot(key, hiddenBots) && !outOfScope.contains(key)
    }

    /// The ids the service extension and the push plugin may count, less the chats the scope
    /// leaves out by where they came from, under every id a notice may name them by.
    public static func countable(_ ids: Set<String>, outOfScope: [(id: String, key: String)]) -> Set<String> {
        ids.subtracting(outOfScope.flatMap { [$0.id, $0.key] })
    }

    public static func isHiddenBot(_ key: String, _ hiddenBots: Set<String>) -> Bool {
        key.hasPrefix("bot:") && hiddenBots.contains(String(key.dropFirst(4)))
    }

    /// Bot Chats by session id, leaving out hidden Bots': what the service extension and the push
    /// plugin may count (`CountableChats`, `presence away` with `listed`).
    public static func countedBotChats(_ botChats: [String: String], hiddenBots: Set<String>) -> [String: String] {
        botChats.filter { !hiddenBots.contains($0.value) }
    }
}
